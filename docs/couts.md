# Coût du déploiement cloud (S7)

> **Statut des chiffres de ce document — à lire avant de s'en servir.**
>
> - Les **tarifs unitaires** du tableau 1 sont les tarifs à la demande d'AWS pour
>   **eu-west-3 (Paris)**, ordre de grandeur connu au 10/12/2026. Ils n'ont **pas** été
>   relevés en ligne au moment de la rédaction : la machine qui a servi à écrire ce
>   document n'a pas accès à aws.amazon.com. **Chaque ligne est à reconfirmer dans le
>   Pricing Calculator** avant d'être citée ailleurs ; les tarifs AWS changent sans préavis
>   et varient d'une région à l'autre (un compte ouvert sur eu-north-1 n'a pas les tarifs
>   de Paris). Le raisonnement, lui, ne dépend pas du tarif exact : c'est la structure de
>   la facture qui porte la conclusion.
> - Les **volumes et hypothèses** viennent du projet (S3, S5) ou sont déclarés ci-dessous,
>   une par une.
> - Les lignes marquées `<mesuré en séance>` attendent le chiffre réellement relevé sur
>   votre tâche. Elles ne sont pas remplies par une estimation : un p95 recopié d'une
>   slide ne vaut rien (S5, protocole de mesure).

## 1. Ce qu'on paie, et ce qu'on ne paie pas

| Poste | Facturé sur | Tarif eu-west-3 (à reconfirmer) |
|---|---|---|
| Fargate vCPU | seconde de vCPU réservée, pas utilisée | 0,04656 $ / vCPU-heure |
| Fargate mémoire | seconde de Go réservé | 0,00511 $ / Go-heure |
| Adresse IPv4 publique | heure, dès qu'une IP publique est attachée | 0,005 $ / heure |
| ECR stockage | Go-mois d'images stockées | 0,10 $ / Go-mois |
| S3 Standard stockage | Go-mois | 0,024 $ / Go-mois |
| S3 requêtes GET | 1 000 requêtes | 0,0004 $ |
| CloudWatch Logs ingestion | Go ingéré | 0,57 $ / Go |
| CloudWatch Logs stockage | Go-mois archivé | 0,0324 $ / Go-mois |
| Secrets Manager (S8) | secret-mois + 10 000 appels API | 0,40 $ + 0,05 $ |
| Transfert sortant | Go sortant vers Internet, 100 Go/mois offerts | 0,09 $ / Go au-delà |
| **Rôles IAM, groupes de sécurité, définitions de tâche, cluster ECS vide, budget** | — | **0 $** |

Le dernier point est celui qui surprend : un cluster ECS **sans tâche** ne coûte rien, et
c'est exactement pourquoi la consigne de fin de TP7 est « à zéro, pas supprimé ». Ce qui
coûte, c'est la tâche qui tourne — et l'IPv4 publique, qui se facture **même quand la tâche
ne reçoit aucune requête**.

## 2. La configuration déployée

Une tâche Fargate `cpu 512` / `memory 1024`, soit **0,5 vCPU et 1 Go**, image `linux/amd64`,
une adresse IPv4 publique, journaux dans `/velov/<binôme>` avec rétention 7 jours.

Coût horaire de la tâche, tant qu'elle tourne :

```
vCPU     0,5 × 0,04656 = 0,02328 $/h
mémoire  1,0 × 0,00511 = 0,00511 $/h
IPv4                     0,005   $/h
                        ---------
                         0,03339 $/h   ≈ 0,031 €/h au taux 1 $ = 0,93 €
```

- **une séance de 4 h** : 0,13 $ ;
- **une journée pleine (24 h)** : 0,80 $ ;
- **un mois oublié en marche (730 h)** : **24,4 $**, dont 3,65 $ pour la seule IPv4.

C'est le chiffre qui justifie la consigne : oublier `desired-count 0` coûte plus cher que
tout le reste du TP réuni.

## 3. Trois niveaux de trafic

**Hypothèses communes, à discuter plutôt qu'à croire :**

- H1 — une prédiction = une requête `POST /v1/predict`, réponse ~180 octets, requête ~200 octets ;
- H2 — le service tourne **8 h par jour** aux niveaux « démo » et « pilote » (heures ouvrées),
  **24 h/24** au niveau « production » ;
- H3 — le modèle est lu **une fois par démarrage de tâche** sur S3 (≈ 0,7 Mo), pas par requête :
  c'est un choix d'architecture (`velov.api.model_source`), pas une optimisation tardive ;
- H4 — une ligne de log par requête, ≈ 250 octets ;
- H5 — la capacité d'**une** tâche est celle mesurée en S5 sur un cœur, soit ~30 req/s au
  SLO (README, courbe de saturation w1) ; au-delà, on ajoute des tâches, et le coût est
  proportionnel au nombre de tâches, pas au trafic.

| | Démo (TP) | Pilote (une ligne de bus) | Production (Lyon entier) |
|---|---|---|---|
| Prédictions / jour | 5 000 | 500 000 | 10 000 000 |
| Pointe | ~1 req/s | ~30 req/s | ~300 req/s |
| Tâches nécessaires (H5) | 1 | 1 | 10 |
| Heures de tâche / mois (H2) | 240 | 240 | 7 300 |
| **Fargate + IPv4** | 8,0 $ | 8,0 $ | 243,8 $ |
| S3 stockage + GET | 0,02 $ | 0,02 $ | 0,03 $ |
| ECR (une image ~0,5 Go) | 0,05 $ | 0,05 $ | 0,05 $ |
| CloudWatch Logs (H4) | 0,02 $ | 2,1 $ | 42,8 $ |
| Transfert sortant (H1) | < 0,01 $ | 0 $ (2,7 Go) | 0 $ (54 Go, sous les 100 Go offerts) |
| **Total mensuel estimé** | **≈ 8,1 $** | **≈ 10,2 $** | **≈ 287 $** |

Lecture : **entre « démo » et « pilote », le coût ne bouge presque pas.** On paie du temps
réservé, pas des requêtes servies — une tâche à 1 req/s et une tâche à 30 req/s coûtent la
même chose. Le prix ne suit le trafic qu'au moment où il faut une tâche de plus. Pour la
même raison, descendre à `cpu 256` au niveau démo économiserait 0,012 $/h (≈ 2,8 $/mois),
soit un tiers de la facture démo.

En production, le poste qui grossit le plus vite n'est pas le calcul mais **les journaux** :
42,8 $/mois pour une ligne par prédiction. C'est le premier endroit où regarder (échantillonner
les logs d'accès, garder tous les logs d'erreur) si la facture dérive.

## 4. La mesure, face à la VM

Même `loadtest/locustfile.py` qu'en S5, lancé **depuis le poste**, 10 usagers, montée 2/s, 2 min.

```bash
. deploy/env.sh
export IP=$(./scripts/task_ip.sh)
deploy/05_measure.sh          # écrit results/cloud_stats.csv
```

| | VM (S5, 1 worker / 1 cœur) | Fargate 0,5 vCPU / 1 Go |
|---|---|---|
| p50 | voir README, courbe w1 | `<mesuré en séance>` |
| p95 | voir README, courbe w1 | `<mesuré en séance>` |
| Débit soutenu | ~30 req/s au SLO | `<mesuré en séance>` |
| Échecs | 0 | `<mesuré en séance>` |

Deux précautions avant de comparer ces deux colonnes :

1. **la latence réseau n'est pas la même.** La VM est jointe par le réseau de la salle, la
   tâche Fargate par Internet : quelques millisecondes de plus par requête, qui s'ajoutent
   au p95 sans rien dire du service. L'en-tête `X-Process-Time-Ms` (S5) donne le temps passé
   *dans* l'API : c'est lui qu'il faut comparer, pas seulement le p95 client ;
2. **0,5 vCPU n'est pas « un demi-cœur » en permanence** : Fargate alloue une part de temps
   CPU. Un worker uvicorn sur 0,5 vCPU plafonnera plus bas que le même worker sur un cœur
   dédié. Une différence de débit n'est donc pas une régression du code.

## 5. Ce qui reste facturé après `desired-count 0`

| Ressource | Coût mensuel |
|---|---|
| Image sur ECR (~0,5 Go) | 0,05 $ |
| Paquet du modèle sur S3 (~0,7 Mo) | < 0,01 $ |
| Journaux déjà écrits (rétention 7 jours) | < 0,05 $ |
| Cluster, service à 0, rôles, définitions de tâche, groupe de sécurité | 0 $ |
| **Total** | **≈ 0,10 $/mois** |

Soit quelques centimes jusqu'au TP8, contre 24 $/mois si la tâche restait en marche. Le
teardown complet (TP8) ramène ce total à zéro et se vérifie par les tags, pas de mémoire.

## 6. Sources

- *AWS Fargate Pricing*, *Amazon ECR / S3 / CloudWatch / Secrets Manager Pricing*,
  *VPC pricing — Public IPv4 address* : pages publiques AWS, région Europe (Paris).
  **À rouvrir et à comparer ligne à ligne** avec le tableau 1 ; le cas échéant, corriger
  le tableau et refaire les trois totaux (le calcul est explicite, il se refait en deux minutes).
- *AWS Pricing Calculator* : y ressaisir la configuration du § 2 (ECS Fargate, 1 tâche,
  0,5 vCPU, 1 Go, nombre d'heures du § 3) et coller le total obtenu à côté du nôtre.
- Mesures S5 du projet : `README.md`, section « Performance (S5) », et `results/w1*`.
