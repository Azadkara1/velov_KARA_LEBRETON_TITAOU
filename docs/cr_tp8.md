# Compte rendu — TP8 : sécuriser le déploiement, puis tout éteindre

- **Binôme / trinôme** : KARA, LEBRETON, TITAOU
- **Branche et tag** : `tp8` (sur le fork `Azadkara1/velov_KARA_LEBRETON_TITAOU`)
- **Départ** : tag `tp7`
- **Mode** : IA déclarée — déclaration complète en fin de README
- **Date** : 10/12/2026

---

## 1. En une phrase

L'API ne répond plus qu'aux appelants qui présentent une clé, cette clé ne vit nulle part
dans le dépôt ni dans l'image — elle est injectée dans la tâche depuis Secrets Manager —
chaque permission accordée se démontre **par un refus**, et tout le compte se supprime par un
script dont l'ordre et les pièges sont documentés.

## 2. Ce qui a été fait, étape par étape

### Étape 1 — aucun secret dans le dépôt ni l'image

Le job gitleaks existait déjà depuis le TP4 ; il est renommé **`secrets`** (le nom du sujet)
et gagne une seconde vérification. Gitleaks cherche des **motifs** dans le contenu des
fichiers ; il ne dit rien du **fichier entier** commité par accident. Le job refuse donc
maintenant qu'un `.env`, un `*.pem`, un `*.key`, un `id_rsa` ou un `deploy/env.sh` soit suivi
par git, et exige la présence de `.env.example`.

Ajouté aussi (Should) : un job **`audit-dependances`** qui passe `pip-audit` sur
`requirements.txt` — les dépendances de *serving*, celles qui partent en production, pas
celles de développement. Il est en `continue-on-error` : une CVE publiée un matin ne doit pas
bloquer un rendu, mais elle doit être **vue**.

### Étape 2 — l'API refuse les inconnus

`src/velov/api/security.py` : une dépendance FastAPI sur **`/v1/predict` seulement**.

Les trois décisions qui comptent, et pourquoi :

1. **`/health` et `/ready` restent libres.** Ce sont les sondes du `HEALTHCHECK` Docker, du
   `healthCheck` ECS et de Prometheus. Les protéger ferait recevoir 401 à l'orchestrateur,
   qui déclarerait la tâche malsaine, la tuerait, en démarrerait une autre, elle aussi
   malsaine : **une panne totale causée par la sécurité elle-même**. C'est exactement le
   défaut n° 5 de notre audit d'IA.
2. **`secrets.compare_digest`, pas `==`.** Une comparaison de chaînes s'arrête au premier
   caractère différent ; le temps de réponse laisse deviner la clé caractère par caractère.
   L'objection passe pour théorique — elle l'est beaucoup moins ici, où **rien ne limite le
   débit**. Un test lit le source de la fonction et refuse `== expected`, pour que le défaut
   ne revienne pas à la faveur d'une « simplification ».
3. **`os.environ["API_KEY"]` qui lève, pas de valeur par défaut.** Une API qui démarrerait
   sans clé et servirait tout le monde est pire qu'une API qui refuse de servir.

Même code et même message (401, « clé absente ou invalide ») pour clé absente et clé fausse :
les distinguer dirait à l'appelant qu'il a trouvé le bon nom d'en-tête.

Côté appelants : `compose.yaml` fait échouer le démarrage si `API_KEY` manque (`${API_KEY:?}`),
et le `locustfile` **refuse de démarrer** sans `VELOV_API_KEY` — sinon Locust mesurerait un
service qui renvoie 100 % de 401, avec un p95 superbe et parfaitement faux.

### Étape 3 — la clé dans Secrets Manager

`deploy/06_secret.sh` + `deploy/ecs/secret-policy.json`.

- La valeur est générée par `openssl rand -hex 32` et envoyée **directement** à Secrets
  Manager : elle n'apparaît dans aucun fichier, et pas davantage comme argument littéral
  dans l'historique du shell.
- La définition de tâche ne porte **qu'un ARN** (`"secrets": [{"name": "API_KEY",
  "valueFrom": "<arn>"}]`). Une révision ECS est **immuable** : une clé écrite dans
  `environment` y resterait pour toujours, lisible par quiconque a `ecs:DescribeTaskDefinition`.
- C'est le **rôle d'exécution** qui lit le secret, pas le rôle de tâche : l'agent ECS résout
  `valueFrom` *avant* de démarrer le conteneur. Si le code était compromis, il ne pourrait
  pas relire la clé dans Secrets Manager.
- Le script se termine en vérifiant lui-même les trois points du sujet : pas d'`API_KEY` dans
  `environment`, 401 sans clé, 200 avec.

### Étape 4 — prouver le rôle, verrouiller le bucket

`deploy/07_harden.sh`. « La politique a l'air bonne » ne prouve rien :
`aws iam simulate-principal-policy` évalue la demande comme IAM le ferait vraiment.

- `s3:GetObject` → `allowed`, `s3:PutObject` → `implicitDeny`, `s3:DeleteObject` →
  `implicitDeny`, et `implicitDeny` aussi hors du préfixe `models/`.
- Bucket : accès public bloqué aux quatre niveaux, **versioning** activé, chiffrement SSE-S3
  par défaut, et une politique de bucket qui **refuse** tout ce qui n'est pas en TLS.
- Contrepartie assumée du versioning, et elle a une conséquence directe sur le teardown :
  voir plus bas.

### Étape 5 — écrire ce qu'on a décidé

- **`docs/adr/0004-securite.md`** : deux décisions distinctes, souvent confondues — *comment*
  on authentifie (clé d'API plutôt qu'OAuth2 ou mTLS) et *où vit le secret* (Secrets Manager
  plutôt que Parameter Store). On y écrit aussi que **Parameter Store serait défendable** à
  0 $ contre 0,40 $/mois, et ce qu'on **ne protège pas** : clé en clair sur le réseau (pas de
  TLS, ADR-0003), une seule clé pour tous, pas de limite de débit, pas de journal des refus.
- **`docs/runbook.md`**, incident « clé divulguée » : rotation **d'abord**, enquête ensuite ;
  le cas différent d'une clé AWS compromise (désactiver dans IAM avant tout) ; et le rappel
  qu'une clé passée par git reste dans l'historique — la rotation est la seule réponse.
- **`docs/model_card.md`**, sections Données et Limites : aucune donnée personnelle traitée,
  et un tableau de ce qui changerait **ligne par ligne** si les trajets des abonnés entraient
  dans le pipeline (base légale, conservation, journaux, TLS obligatoire, mémorisation du
  modèle, sous-traitance). L'absence de données personnelles n'est pas un hasard du sujet :
  c'est elle qui permet au reste de l'architecture d'être aussi simple.
- **`docs/exigences.md`** : EX-23, EX-24, EX-25, chacune avec sa preuve.

### En plus (Should)

`docs/audit_tp8.md` : six défauts d'une sécurisation écrite par une IA — clé par défaut en
dur, `!=` au lieu de `compare_digest`, la clé invalide renvoyée dans le message d'erreur, 403
au lieu de 401 avec `Header(...)` qui donne un 422 sur le cas « sans clé », la dépendance
posée sur **toute** l'application, et l'information gratuite donnée par deux réponses
différentes.

### Teardown

`scripts/teardown.sh` enchaîne les sept étapes dans l'ordre, chacune avec son piège traité :

| | Le piège |
|---|---|
| 1. Service | `delete-service` échoue si les tâches tournent encore → `desired-count 0` **puis** `wait services-stable` |
| 2. Cluster | refusé tant qu'un service existe. Les définitions de tâche sont aussi désenregistrées : elles ne coûtent rien mais portent nos tags, donc la vérification finale ne serait pas vide |
| 3. ECR | sans `--force`, refusé s'il reste des images |
| 4. S3 | **le versioning a été activé à l'étape 4** : `aws s3 rb --force` crée des marqueurs de suppression et laisse les versions ; `delete-bucket` échoue ensuite sur `BucketNotEmpty`. D'où `scripts/purge_bucket.py`, qui supprime versions **et** marqueurs |
| 5. Secret | sans `--force-delete-without-recovery` : 7 jours de rétention, facturés, et invisibles d'un `list-secrets` par défaut |
| 6. Journaux, groupe de sécurité | le groupe reste pris quelques minutes après l'arrêt de la tâche, le temps que son interface réseau disparaisse → le script **réessaie** 20 fois au lieu d'abandonner |
| 7. Rôles IAM | un rôle qui porte encore des politiques ne se supprime pas : détacher les managées **et** supprimer les inline |

`scripts/verify_teardown.sh` fait la vérification **par les tags, pas de mémoire**, et
rattrape trois faux « vide » : l'API de tags est **régionale** (d'où `--region`), **IAM est
global** (aucune liste régionale ne montre les rôles), et un secret en attente de suppression
existe encore (d'où `--include-planned-deletion`).

L'alerte de budget n'est **pas** supprimée : elle ne coûte rien et c'est elle qui préviendra
si quelque chose a été oublié malgré tout.

## 3. Ce qui a été vérifié, et comment

| Vérification | Résultat |
|---|---|
| `ruff check` / `ruff format --check` | propres |
| Suite de tests | **53 au vert**, dont 10 nouveaux sur la sécurité |
| Sans clé → 401, mauvaise clé → 401, bonne clé → 200 | testé en pytest **et** rejoué par la CI sur l'image réelle |
| `/health` et `/ready` répondent sans clé | testé |
| `API_KEY` absente → 500, jamais 200 | testé |
| En-tête insensible à la casse (`x-api-key`, `X-Api-Key`) | testé |
| `compare_digest` toujours utilisé | test de non-régression sur le source |
| La clé n'est dans aucune couche de l'image | `docker history` grepé dans le job `image` de la CI |
| Aucun fichier de secret suivi par git | job `secrets` |
| Gabarits JSON (`secret-policy`, `bucket-policy`, `taskdef` avec `secrets`) | rendus et validés |
| Syntaxe de tous les scripts shell | `bash -n` |

Le point le plus intéressant : **la CI vérifie les 401/200 sur l'image construite**, pas
seulement en test unitaire. Un test pytest peut passer alors que l'image refuse de démarrer
— c'est déjà arrivé sur ce projet au TP4 (pandera absent de `requirements.txt`).

Sortie réelle du job `image` :

```
sans clé : 401 | mauvaise clé : 401 | bonne clé : 200
OK : 401 / 401 / 200, et rien dans les couches de l'image
```

**Un défaut trouvé en relisant le journal de cette CI, et corrigé.** La clé jetable générée
par le job apparaissait en clair dans le journal public de l'exécution (groupe
« Environment » de l'étape suivante), parce qu'une valeur écrite dans `GITHUB_ENV` y est
affichée. Elle est sans valeur — elle meurt avec le job — mais c'est exactement l'erreur que
ce TP enseigne, dans le fichier qui est censé la détecter. Corrigé par `::add-mask::` posé
**avant** l'écriture dans `GITHUB_ENV`. Il a fallu lire le journal pour le voir : écrire le
workflow ne suffisait pas.

## 4. Ce qui reste à faire en séance

```bash
. deploy/env.sh
deploy/06_secret.sh    # secret, politique du rôle d'exécution, redéploiement, 401 puis 200
deploy/07_harden.sh    # simulate-principal-policy + verrouillage du bucket
```

**Coller les sorties dans `docs/teardown.md` AVANT de supprimer quoi que ce soit** : les
preuves des étapes 3 et 4 disparaissent avec les ressources. Le bordereau est prêt, aucune
case n'a été pré-remplie.

Puis, et seulement à la fin :

```bash
./scripts/teardown.sh
./scripts/verify_teardown.sh            # + --region <autre> si une autre région a servi
```

Enfin la capture de la console **Tag Editor** filtrée sur `Project = velov` et
`Owner = <binôme>`, toutes régions, dans `docs/teardown.png`, commitée avec le tag `tp8`.

À faire aussi si le temps le permet (Should) : **chronométrer la rotation de la clé**
(`put-secret-value` → premier 401 sur l'ancienne), attendue autour de 2 à 4 minutes, et
reporter la valeur réelle dans le runbook. L'emplacement est prévu.

## 5. Exigences couvertes

| | Preuve |
|---|---|
| **EX-23** | `security.py` + `tests/test_security.py` + les trois cas rejoués par la CI sur l'image |
| **EX-24** | job `secrets` (gitleaks + fichiers suivis), `docker history` sans trace de la clé, définition de tâche réduite à un ARN |
| **EX-25** | `simulate-principal-policy` (`allowed, implicitDeny, implicitDeny`), bucket verrouillé, `verify_teardown.sh` et la capture |

## 6. Ce qu'on retient

- **Une protection qui ne se vérifie pas n'existe pas.** La différence entre « la politique a
  l'air bonne » et `simulate-principal-policy` est toute la valeur de l'étape 4. Même chose
  pour le teardown : une liste vide filtrée par tags vaut mieux que « je crois avoir tout
  supprimé », et c'est pourquoi les tags sont posés **à la création** de chaque ressource.
- **La sécurité peut être la cause de la panne.** Mettre la dépendance sur toute
  l'application protège `/ready`, donc fait tuer la tâche par ECS en boucle. Ce défaut ne se
  voit pas en local, où personne n'appelle `/ready` : il n'apparaît qu'en production.
- **Les trois audits d'IA du semestre disent la même chose.** Dockerfile (S2), définition de
  tâche (S7), sécurisation (S8) : à chaque fois le squelette est juste et les marges sont
  ratées. Ce qui manque n'est jamais dans le code, c'est dans le déploiement — quelles routes
  sont des sondes, quelle image n'a pas `curl`, quel compte est partagé, ce qui est encore
  facturé après l'arrêt. L'IA répond à la question posée ; la valeur est dans ce qu'on pense
  à mettre dans la question.
- **Le TP finit sur un compte vide, et c'est le livrable.** Ce qui reste est dans git :
  les scripts, les ADR, le runbook, les preuves. C'est précisément ce que doit produire un
  travail d'industrialisation — pas des ressources en marche.
