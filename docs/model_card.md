# Model card : velov-availability

> Template à compléter par le binôme. Mettez-la à jour à chaque nouvelle version du modèle.
> Inspirée de Mitchell et al., "Model Cards for Model Reporting" (2019).

## 1. Identité
- Nom / version :
- Date d'entraînement :
- Responsables (binôme) :
- Emplacement de l'artefact (fichier, registre, image) :

## 2. Usage prévu
- Ce que le modèle prédit :
- Utilisateurs et décisions alimentées :
- Usages hors périmètre (ce qu'il ne faut PAS faire avec ce modèle) :

## 3. Données

- **Source, période couverte, volume.** Données **simulées** par `velov.data` (S1), au pas
  horaire, pour 20 stations : environ 480 lignes par jour. Elles imitent la forme des données
  de l'open data Vélo'v (mêmes colonnes, mêmes bornes) sans en être. Depuis S3, le modèle
  peut aussi être entraîné sur la table `gold.gold_hourly_features`, alimentée par l'ingestion
  bronze puis par dbt, et validée par un contrat Pandera avant tout entraînement (EX-12).
- **Découpage entraînement / test.** **Temporel**, pas aléatoire : on entraîne sur le passé
  et on teste sur les 14 derniers jours (`velov.train.temporal_split`). Un découpage aléatoire
  mettrait dans l'entraînement des heures postérieures à celles du test et donnerait une
  performance optimiste impossible à retrouver en production.
- **Limites connues.** Les données simulées n'ont ni travaux, ni grève, ni manifestation, ni
  panne de station — c'est-à-dire précisément les situations où une prédiction de
  disponibilité serait la plus utile. Une station jamais vue à l'entraînement est acceptée
  par l'API (l'encodage one-hot l'ignore) : la prédiction est alors une moyenne, sans que
  rien ne le signale à l'appelant.

### Données personnelles : aucune, et pourquoi c'est une propriété à défendre

Ce que le système reçoit et stocke (`station_id`, `timestamp`, `capacity`,
`bikes_available`, `temperature`, `is_raining`) décrit **l'état d'une station**, jamais une
personne. Il n'y a ni identifiant d'abonné, ni trajet, ni adresse, ni moyen de paiement.
Conséquences concrètes, aujourd'hui :

- la table `predictions` (EX-08) peut être conservée sans durée limite ;
- les journaux (`/velov/<binôme>`, S7) peuvent contenir le corps des requêtes sans risque ;
- aucune base légale, information des personnes, ni analyse d'impact n'est requise.

**Ce qui changerait si les trajets des abonnés entraient dans le pipeline** — hypothèse
réaliste : on voudrait prédire la demande à partir des départs et arrivées réels.

| | Aujourd'hui | Avec les trajets d'abonnés |
|---|---|---|
| Nature des données | état d'une station | **données personnelles**, et un couple (départ, arrivée, heure) est ré-identifiant même sans nom : le trajet domicile-travail répété désigne une personne |
| Base légale | sans objet | intérêt légitime ou contrat, à documenter avant la première collecte |
| Conservation | illimitée | durée limitée et justifiée, purge automatique à écrire |
| Journaux | corps des requêtes journalisable | interdit : il faudrait journaliser des identifiants techniques, pas les trajets |
| Transit | HTTP simple accepté pour le TP (ADR-0003) | **TLS obligatoire de bout en bout**, donc ALB + certificat avant toute mise en service |
| Stockage | S3 et PostgreSQL sans chiffrement spécifique | chiffrement au repos, accès tracé, droits par rôle |
| Modèle | aucun risque de mémorisation | un modèle entraîné sur des trajets peut en restituer : agrégation minimale (maille station × heure), seuil de petits effectifs |
| Sous-traitance | sans objet | AWS devient sous-traitant : contrat, localisation des données (région UE), registre des traitements |

Autrement dit, l'absence de données personnelles n'est pas un hasard du sujet : c'est ce qui
permet au reste de l'architecture d'être aussi simple. Y toucher ne change pas une ligne de
code, ça change le projet.

## 4. Performance
| Métrique | Modèle | Baseline (persistance) | Seuil d'acceptation |
|---|---|---|---|
| MAE (vélos) | | | |

- Performance par segment (heure de pointe, week-end, station) :

## 5. Contrat d'entrée / sortie
- Champs d'entrée, types, bornes :
- Sortie et unité :
- Comportement sur entrée inconnue (nouvelle station...) :

## 6. Risques et limites

- **Dérive attendue.** Saisonnalité (vélo et pluie), travaux et fermetures de stations,
  nouvelles stations absentes de l'entraînement, changement de capacité. Surveillée depuis S6
  par le rejeu Evidently et les règles Prometheus (EX-21).
- **Données personnelles : non.** Aucune donnée personnelle n'est traitée — voir la section 3,
  qui détaille ce que le système reçoit et ce qui changerait si les trajets des abonnés
  entraient dans le pipeline.
- **Usage détourné à écarter.** Le modèle prédit une disponibilité agrégée par station. Il ne
  doit pas servir à inférer la fréquentation d'un lieu à des fins de surveillance, ni à
  décider d'une tarification individuelle.
- **Sécurité de l'accès (S8).** L'API exige une clé (`X-API-Key`) sur les routes métier.
  Limites assumées et écrites dans `docs/adr/0004-securite.md` : une clé partagée par tous
  les appelants, pas de TLS devant la tâche Fargate, pas de limite de débit.

## 7. Exploitation
- Latence cible :
- Fréquence de réentraînement prévue :
- Lien vers le runbook :
