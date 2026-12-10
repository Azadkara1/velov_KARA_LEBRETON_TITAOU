# Preuve du teardown (S8, étape 6)

Ce fichier est la **trace** de la suppression, à remplir **pendant** la séance, en collant
les sorties réelles. Les emplacements `<coller ici>` ne doivent pas rester : une case vide
vaut « pas fait ».

- Binôme (`$B`) : `<b__>`
- Région(s) utilisée(s) : `<eu-west-3>` — *vérifier aussi toute autre région où une
  ressource a été créée par erreur ; l'API de tags est régionale.*
- Date et heure (UTC) :
- Fait par :

## 0. Avant de supprimer : les preuves du TP8 qui disparaîtront avec les ressources

> Ces sorties ne sont plus obtenables après le teardown. Les coller **avant** de lancer
> `scripts/teardown.sh`.

### a. La définition de tâche ne contient aucune valeur de secret (étape 3)

```
$ aws ecs describe-task-definition --task-definition velov-api-$B \
      --query 'taskDefinition.containerDefinitions[0].{environment:environment,secrets:secrets}'
<coller ici — "environment" sans API_KEY, "secrets" avec un ARN>
```

### b. 401 sans clé, 200 avec, sur l'IP de la tâche (étape 2 et 3)

```
$ deploy/06_secret.sh      # ses trois dernières lignes
<coller ici — attendu : 401 puis 200>
```

### c. Le rôle de tâche prouvé par un refus (étape 4)

```
$ deploy/07_harden.sh
  s3:GetObject       <coller : allowed>
  s3:PutObject       <coller : implicitDeny>
  s3:DeleteObject    <coller : implicitDeny>
hors du préfixe models/ : <coller : implicitDeny>
```

### d. Le bucket refuse une requête hors TLS (étape 4)

```
<coller ici — attendu : AccessDenied>
```

### e. Rotation de la clé, chronométrée (Should)

- Heure du `put-secret-value` :
- Heure du premier 401 sur l'ancienne clé :
- **Durée réelle :** `<à reporter aussi dans docs/runbook.md, section « clé divulguée »>`

## 1. Le teardown

```
$ . deploy/env.sh && ./scripts/teardown.sh
<coller ici la sortie complète, les sept étapes>
```

Si une étape a échoué et a été reprise à la main, l'écrire ici avec la raison — c'est
l'information la plus utile du document :

| Étape | Ce qui a échoué | Pourquoi | Ce qui a été fait |
|---|---|---|---|
| | | | |

## 2. La vérification, par les tags

```
$ ./scripts/verify_teardown.sh
--- Ressources taguées Project=velov / Owner=$B dans <région> ---
[]
--- Rôles IAM velov-* (service global, hors région) ---
[]
--- Secrets velov/$B ---
[]
OK : rien ne reste.
```

> **Attention aux faux « vide ».**
> - `resourcegroupstaggingapi` est **régional** : une ressource créée dans une autre région
>   n'apparaît pas. Relancer avec `--region` pour chaque région utilisée.
> - **IAM est global** : les rôles n'apparaissent dans aucune liste régionale, d'où leur
>   vérification séparée.
> - Un **secret supprimé avec rétention** (sans `--force-delete-without-recovery`) existe
>   encore et se facture pendant 7 jours, tout en étant invisible d'un `list-secrets` par
>   défaut : d'où `--include-planned-deletion`.
> - Une ressource **sans tag** ne sera jamais vue par cette commande. C'est pourquoi chaque
>   script de `deploy/` pose les tags à la création, et pas après.

## 3. La capture

`docs/teardown.png` : console **Resource Groups & Tag Editor**, filtrée sur
`Project = velov` et `Owner = <binôme>`, **toutes régions**, montrant zéro ressource.
L'horodatage de la console doit être lisible sur la capture.

- [ ] Capture prise et commitée sous `docs/teardown.png`
- [ ] Vue par l'enseignant avant de quitter la salle

## 4. Ce qui reste volontairement

| Ressource | Pourquoi on la garde | Coût |
|---|---|---|
| L'alerte de budget | C'est elle qui préviendra si quelque chose a été oublié malgré tout. Elle reste jusqu'à fin janvier. | 0 $ |
| Le dépôt git et ses tags | C'est le rendu. | 0 $ |

Crédit restant affiché par le module de facturation, en fin de TP8 : `<à relever>`
(à comparer avec le relevé de l'étape 0 du TP7).
