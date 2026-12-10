# Audit d'une définition de tâche ECS écrite par une IA (S7, Should)

**Mode : IA imposée.** Demande faite à l'assistant : *« Écris-moi une définition de tâche
ECS Fargate pour servir une API FastAPI qui charge un modèle scikit-learn depuis S3. »*
La réponse se déploie et l'API répond. La question n'est pas « est-ce que ça marche », c'est
**« est-ce que je signe ça ? »**.

## Le JSON produit

```json
{
  "family": "velov-api",
  "requiresCompatibilities": ["FARGATE"],
  "networkMode": "awsvpc",
  "cpu": "256",
  "memory": "512",
  "executionRoleArn": "arn:aws:iam::123456789012:role/ecsTaskExecutionRole",
  "taskRoleArn": "arn:aws:iam::123456789012:role/ecsTaskExecutionRole",
  "containerDefinitions": [
    {
      "name": "api",
      "image": "123456789012.dkr.ecr.eu-west-3.amazonaws.com/velov-api:latest",
      "portMappings": [{ "containerPort": 8000 }],
      "environment": [
        { "name": "MODEL_URI", "value": "s3://velov-models/models/latest" },
        { "name": "AWS_ACCESS_KEY_ID", "value": "AKIA<20 caracteres>" },
        { "name": "AWS_SECRET_ACCESS_KEY", "value": "<40 caracteres, en clair>" }
      ],
      "healthCheck": {
        "command": ["CMD-SHELL", "curl -f http://localhost:8000/health || exit 1"]
      },
      "logConfiguration": {
        "logDriver": "awslogs",
        "options": {
          "awslogs-group": "/ecs/velov-api",
          "awslogs-region": "eu-west-3",
          "awslogs-stream-prefix": "ecs"
        }
      }
    }
  ]
}
```

## Les six défauts, du plus grave au moins grave

### 1. Des clés AWS en clair dans `environment`

> Les valeurs sont remplacées par des marqueurs dans ce document : même une clé
> d'exemple de la documentation AWS ferait échouer le job `secrets` de la CI, et
> c'est très bien ainsi.

**Le défaut.** `AWS_ACCESS_KEY_ID` et `AWS_SECRET_ACCESS_KEY` sont écrits dans la définition
de tâche. Une définition de tâche est lisible par **quiconque a `ecs:DescribeTaskDefinition`**
sur le compte — un droit souvent accordé largement « pour regarder ». Elle est aussi
immuable : la révision 1 garde la clé pour toujours, même après correction en révision 2.
Et comme ce JSON finit dans un dépôt git, la clé y finit aussi.

**La correction.** Les supprimer complètement. Une tâche Fargate obtient ses identifiants
de son **rôle de tâche** (`taskRoleArn`), automatiquement, par le service de métadonnées :
boto3 les trouve sans qu'aucune variable ne soit définie. Un secret qui doit vraiment être
injecté (la clé d'API du TP8) passe par `"secrets": [{"name": ..., "valueFrom": "<ARN>"}]`,
jamais par `environment`.

**Pourquoi l'IA l'a écrit.** Parce que c'est ce qu'on voit dans 90 % des tutoriels, et que
la question ne disait pas « sans identifiant statique ». Elle a répondu à la question posée.

### 2. Le même rôle pour l'exécution et pour la tâche

**Le défaut.** `executionRoleArn` et `taskRoleArn` pointent le même `ecsTaskExecutionRole`,
qui porte la politique managée `AmazonECSTaskExecutionRolePolicy` : `ecr:GetAuthorizationToken`,
`ecr:BatchGetImage`, `logs:CreateLogStream`, `logs:PutLogEvents`. Résultat : le **code
applicatif** hérite du droit de tirer n'importe quelle image du compte et d'écrire dans
n'importe quel flux de logs. Une faille dans l'API devient une faille sur le registre.

**La correction.** Deux rôles distincts, comme dans `deploy/03_iam_ecs.sh` : `velov-exec-<B>`
pour l'agent ECS (avant le démarrage du conteneur), `velov-task-<B>` pour le code, avec une
politique en ligne qui n'autorise que `s3:GetObject` sur `arn:aws:s3:::velov-models-<B>/models/*`
et `s3:ListBucket` sur le seul préfixe `models/`. Vérifiable par un refus
(`aws iam simulate-principal-policy`, TP8 étape 4).

### 3. `image: ...:latest`

**Le défaut.** Rien dans la définition ne dit quel code tourne. Deux déploiements à une
semaine d'écart avec « la même » définition peuvent servir deux modèles et deux versions de
code différents. Le jour où une prédiction est contestée, on ne sait pas de quoi on parle —
ce qui contredit directement EX-13 (« le modèle servi est retrouvable jusqu'à son code »).
Accessoirement, un retour arrière devient impossible : il n'y a rien vers quoi revenir.

**La correction.** Le tag est le **commit court** (`:a1b2c3d`), et le dépôt ECR est
`IMMUTABLE` pour que le même tag ne puisse pas être réécrit. Même raisonnement pour
`MODEL_URI`, qui pointe `models/v3` et non `models/latest` (défaut n° 6).

### 4. Le healthcheck interroge `/health` — avec `curl`

**Le défaut.** Deux erreurs dans une ligne. (a) `/health` dit seulement « le process
répond » ; une tâche dont le modèle n'a pas pu être téléchargé depuis S3 (droit manquant,
mauvais préfixe) répondra 200 sur `/health` et sera déclarée **saine**, alors qu'elle renvoie
503 à chaque prédiction. ECS la laissera dans le service, et le trafic ira dessus. (b) `curl`
n'existe pas dans une image `python:3.12-slim` : la commande échoue toujours, donc la tâche
est déclarée **malsaine** en permanence et ECS la tue en boucle. Les deux erreurs se cachent
l'une l'autre pendant le débogage.

**La correction.** Interroger `/ready`, qui est 200 **seulement si le modèle est chargé**
(EX-02), avec l'interpréteur déjà présent :
`python -c "import sys,urllib.request; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8000/ready', timeout=2).status==200 else 1)"`.
C'est exactement le HEALTHCHECK de notre Dockerfile depuis le TP2 — et c'est la règle 8 de
la checklist S2.

### 5. Pas de `startPeriod`, pas de rétention sur le groupe de logs

**Le défaut (a).** Le `healthCheck` n'a ni `interval`, ni `startPeriod`. Par défaut ECS
sonde toutes les 30 s et compte les échecs dès la première seconde. Or notre tâche télécharge
le paquet du modèle depuis S3 puis charge scikit-learn : plusieurs dizaines de secondes. Elle
sera tuée avant d'avoir fini de démarrer, et redémarrée, indéfiniment — avec des logs qui ne
montrent qu'un démarrage interrompu, jamais l'erreur.

**Le défaut (b).** `/ecs/velov-api` n'a pas de rétention. Par défaut, CloudWatch Logs garde
**pour toujours** : le groupe survit au teardown, continue de se facturer, et n'apparaît pas
dans la liste des ressources qu'on pense avoir supprimées.

**La correction.** `"startPeriod": 60` (et `interval`/`timeout`/`retries` explicites), et
`aws logs put-retention-policy --retention-in-days 7`. Vérifiable : `describe-log-groups`
doit afficher `retentionInDays`.

### 6. Aucun tag, un nom sans propriétaire, `MODEL_URI` sur `latest`

**Le défaut.** `family: velov-api` sans numéro de binôme, aucune clé `tags`. Sur un compte
de classe partagé par quinze binômes, ces ressources deviennent anonymes : impossible de
savoir à qui elles appartiennent, impossible de vérifier un teardown par
`resourcegroupstaggingapi get-resources --tag-filters Key=Owner,...`, et un binôme peut
écraser la définition d'un autre. `MODEL_URI` sur `models/latest` ajoute le problème du
défaut n° 3 côté modèle : `/v1/model` ne permet plus de dire quelle version du registre tourne.

**La correction.** `family: velov-api-<B>`, `tags: [{Project: velov}, {Owner: <B>}]` sur la
définition **et** `--propagate-tags SERVICE` sur le service pour que les tâches en héritent,
et `MODEL_URI` figé sur `models/v<N>`.

## Ce qu'on en retient

| | |
|---|---|
| **Ce que l'IA a bien fait** | Le squelette est juste : `networkMode: awsvpc` (obligatoire en Fargate), `requiresCompatibilities`, le pilote `awslogs` correctement configuré, le port 8000. Sur la forme, rien à redire — le JSON est valide du premier coup. |
| **Ce qu'elle a raté** | Tout ce qui relève d'une **exigence non exprimée dans la question** : moindre privilège, traçabilité de la version, comportement au démarrage, propriété des ressources, coût après l'arrêt. |
| **La leçon** | C'est la même qu'au TP2 avec le Dockerfile : l'IA produit le cas nominal des tutoriels. Les défauts 1, 2 et 4(a) sont ceux qui se voient le moins et coûtent le plus cher — aucun ne fait échouer le déploiement. Un JSON qui se déploie n'est pas un JSON qu'on signe. |
| **Les deux qu'une IA trouve d'elle-même quand on relance** | Les clés en clair et `latest`, si on demande « audite ce fichier ». Les quatre autres demandent de connaître *notre* API (`/ready` vs `/health`), *notre* image (pas de `curl`), *notre* compte (partagé, donc tags) et *notre* teardown. |
