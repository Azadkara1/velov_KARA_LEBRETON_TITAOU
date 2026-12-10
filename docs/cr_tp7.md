# Compte rendu — TP7 : l'API du projet sur AWS

- **Binôme / trinôme** : KARA, LEBRETON, TITAOU
- **Branche et tag** : `tp7` (sur le fork `Azadkara1/velov_KARA_LEBRETON_TITAOU`)
- **Départ** : branche `tp6` (dernier état du TP6)
- **Mode** : IA déclarée — déclaration complète en fin de README
- **Date** : 10/12/2026

---

## 1. En une phrase

La même image qu'en local et sur la VM tourne maintenant sur ECS Fargate, avec le paquet du
champion **lu sur S3 au démarrage** au lieu d'être embarqué dans l'image, deux rôles IAM
séparés, un service joignable depuis la seule adresse du poste — et un chiffrage écrit de ce
que tout cela coûte.

## 2. Ce qui a été fait, étape par étape

### Étape 0 — avant la première ressource

`deploy/env.sh.example` (copié en `deploy/env.sh`, **ignoré par git**) porte la région, le
numéro de binôme, le compte déduit de `sts get-caller-identity` et les tags. Aucun
identifiant de compte n'est écrit en dur dans le dépôt.

`deploy/00_check.sh` vérifie, **sans rien créer** : CLI v2 présente, identité IAM et non
`root`, `env.sh` bien ignoré par git, et rappelle le budget à créer dans la console.

### Étape 1 — l'image sur ECR

`deploy/01_ecr.sh` : dépôt `velov-api-$B` en `IMAGE_TAG_MUTABILITY=IMMUTABLE` avec scan à la
poussée, `docker buildx build --platform linux/amd64`, tag = **commit court**, et `IMG`
ajouté à `env.sh`. Le script prévient si l'arbre de travail est sale (l'image ne
correspondrait alors pas au commit). Pas de `latest` : le dépôt immuable le refuserait, et
surtout `latest` ne dit pas quel code tourne.

### Étape 2 — le champion sur S3

C'est ici que le TP a demandé une vraie modification du code, et pas seulement des commandes.

- `src/velov/api/model_source.py` (nouveau) : `MODEL_URI` accepte `s3://bucket/prefixe`, un
  chemin local, ou rien du tout (`MODEL_DIR`, comportement S1–S6 **inchangé**). Le
  téléchargement se fait **au démarrage**, pas à chaque requête : une seconde par requête
  serait rédhibitoire, et un modèle qui changerait sous les pieds de l'API rendrait deux
  prédictions voisines incomparables.
- Le téléchargement est **dans le `try` du lifespan** : un droit manquant ou un préfixe vide
  donne `/ready` 503 avec la cause dans les logs (EX-02, EX-07), pas une tâche qui boucle.
- Une clé S3 qui sortirait du dossier de destination (`../`) est refusée.
- `scripts/export_champion.py` exporte le paquet servi par l'API **et** le modèle du registre
  (fichier `MLmodel`), et inscrit la **version du registre** dans `metadata.json` : sans
  cela, `/v1/model` affiche « 0.1.0 » (la version du code du modèle) et on ne peut pas
  répondre à « est-ce bien la version 3 du registre qui tourne ? » (EX-13).
- `boto3` ajouté aux dépendances de **serving**.

### Étape 3 — deux rôles et un service

`deploy/ecs/trust.json`, `task-policy.json`, `taskdef.json` (gabarits), puis
`deploy/03_iam_ecs.sh` et `deploy/04_service.sh`.

- **Deux rôles, pas un.** `velov-exec-$B` sert à l'agent ECS *avant* le démarrage du
  conteneur (tirer l'image, écrire les logs) ; `velov-task-$B` sert au code *dans* le
  conteneur et ne peut lire que `models/*` de notre bucket. Les confondre donnerait au code
  applicatif le droit de tirer n'importe quelle image du compte.
- Rétention **explicite** de 7 jours sur `/velov/$B` : par défaut CloudWatch garde « pour
  toujours » et le groupe survit au teardown en continuant de se facturer.
- Groupe de sécurité ouvert à `curl checkip.amazonaws.com`/32, et à rien d'autre.
- `03_iam_ecs.sh` finit par une **relecture imprimée** de la définition de tâche rendue (cpu,
  mémoire, les deux ARN de rôle, l'image, `MODEL_URI`, le pilote de logs), avec une assertion
  qui échoue si `API_KEY` se trouvait dans `environment` — le rôle B relit sans ouvrir le JSON.
- `scripts/task_ip.sh` retrouve l'adresse (tâche → interface réseau → IP), qui change à
  chaque redéploiement.

### Étape 4 — mesurer, chiffrer, décider

- `deploy/05_measure.sh` : même `locustfile` qu'en S5, lancé **depuis le poste**, avec
  échauffement, et extraction des chiffres du CSV.
- `docs/couts.md` : structure de la facture, les trois niveaux de trafic avec **chaque
  hypothèse nommée** (H1 à H5), et ce qui reste facturé après `desired-count 0`.
- `docs/adr/0003-deploiement-cloud.md` : Fargate retenu, Lambda, batch pré-calculé et EC2
  écartés avec leurs raisons, limites assumées, et ce qui ferait changer d'avis.

### En plus (Should)

`docs/audit_tp7.md` : audit d'une définition de tâche écrite par une IA, six défauts avec
correction et raison — clés AWS en clair, rôle unique, `:latest`, healthcheck sur `/health`
avec `curl` (absent de l'image slim), `startPeriod` et rétention manquants, aucun tag.

### Une décision d'outillage à signaler

Le sujet utilise `envsubst`. Nous l'avons remplacé par `scripts/render.py`, pour deux
raisons : `envsubst` n'est pas installé partout (ni sur macOS sans gettext, ni sur Git Bash),
et surtout **il remplace une variable manquante par une chaîne vide**. Une politique IAM
rendue en `arn:aws:s3:::velov-models-/models/*` serait acceptée par AWS et ne protégerait
rien. `render.py` échoue avec un message, et valide le JSON au passage.

## 3. Ce qui a été vérifié, et comment

| Vérification | Résultat | Où |
|---|---|---|
| `ruff check` et `ruff format --check` | propres | job `lint` de la CI |
| Suite de tests | **43 tests au vert**, dont 10 nouveaux sur `model_source` | job `test` |
| L'image se construit **et** sait prédire | `/ready` répond 200 sur l'image construite | job `image` |
| Aucun secret dans l'historique | gitleaks sur `fetch-depth: 0` | job `gitleaks` |
| API démarrée avec `MODEL_URI` sur un paquet local | `/ready` 200, `/v1/model` correct, une prédiction à 13,01 vélos | exécuté localement |
| Les trois gabarits JSON se rendent et sont valides | OK | `scripts/render.py` |
| Syntaxe de tous les scripts shell | OK | `bash -n` |

**CI au vert sur le commit du tag `tp7`** : run `48532026549`, 2 min 43 s,
`https://github.com/Azadkara1/velov_KARA_LEBRETON_TITAOU/actions/runs/48532026549`.

## 4. Ce qui reste à faire en séance

Rien de tout cela ne peut être exécuté hors du compte AWS. Les scripts sont écrits pour être
lancés dans l'ordre, et chacun imprime ses propres vérifications.

```bash
cp deploy/env.sh.example deploy/env.sh      # y mettre AWS_REGION et B
. deploy/env.sh
deploy/00_check.sh && deploy/01_ecr.sh && deploy/02_s3_model.sh
deploy/03_iam_ecs.sh && deploy/04_service.sh
deploy/05_measure.sh
```

Puis **reporter les chiffres mesurés** dans `docs/couts.md`, § 4 — les quatre cases
`<mesuré en séance>`. Elles ont été laissées vides **volontairement** : un p95 recopié d'une
slide ne vaut rien, et c'est ce que dit le protocole de mesure de S5.

À reconfirmer aussi : les **tarifs unitaires** du § 1 de `docs/couts.md`, dans le Pricing
Calculator. Ils sont donnés comme ordre de grandeur et l'en-tête du document le dit ; le
raisonnement (« entre 1 et 30 req/s la facture ne bouge pas ») ne dépend pas du tarif exact,
mais les montants, si.

**Avant de quitter la salle** — le service passe à zéro sans être supprimé, il resservira au TP8 :

```bash
aws ecs update-service --cluster velov-$B --service api --desired-count 0
aws ecs describe-services --cluster velov-$B --services api --query 'services[0].runningCount'
```

## 5. Exigences couvertes

| | Preuve |
|---|---|
| EX-13 | la version du registre est écrite dans `metadata.json` par `export_champion.py`, et ressort dans `/v1/model` |
| EX-19 | groupe de sécurité ouvert au seul `/32` du poste ; l'absence de TLS est assumée et écrite dans l'ADR-0003 |
| EX-20 | journaux `/velov/$B`, rétention 7 jours explicite |
| **EX-22** | `docs/couts.md` + `docs/adr/0003-deploiement-cloud.md` |

Rappels tenus : EX-02 et EX-07 (un modèle introuvable sur S3 donne 503 + la cause en log),
EX-06 (aucun secret dans le dépôt ni l'image).

## 6. Ce qu'on retient

- **Le coût ne suit pas le trafic, il suit le temps réservé.** Entre une tâche à 1 req/s et
  une tâche à 30 req/s, la facture est identique. Ce qui coûte, c'est de laisser tourner —
  et l'adresse IPv4 publique se facture même sans aucune requête (3,65 $/mois à elle seule).
  C'est le chiffre qui justifie la consigne de fin de séance.
- **Le découplage image / modèle était le vrai apport du TP**, plus que Fargate lui-même.
  Une image, plusieurs modèles : promouvoir un champion ne demande plus de reconstruire quoi
  que ce soit.
- **Deux rôles au lieu d'un** est la décision la moins visible et la plus structurante. Elle
  est invisible tant que tout va bien, et c'est elle qui limite les dégâts si l'API est
  compromise. Le TP8 la rend démontrable (par un refus) au lieu de la laisser déclarative.
