# Exigences du système velov-availability

Ce document est le contrat du projet fil rouge, de S1 à S9. Chaque session ajoute des briques ;
ces exigences, elles, ne changent pas. Elles servent de grille à chaque rendu de TP et à la soutenance.

Une exigence est **vérifiable** : pour chacune, il existe une commande, un test ou une revue
qui dit oui ou non.

| ID | Exigence | Comment on la vérifie | Vérifiable dès |
|---|---|---|---|
| EX-01 | Une entrée invalide renvoie une erreur 4xx, jamais un 500 | Tests de contrat : bornes, champ inconnu, champ manquant, timestamp sans fuseau → 422 | S1 |
| EX-02 | `/ready` reflète la capacité réelle à prédire | `/ready` répond 503 si le modèle est absent ou son empreinte invalide ; le HEALTHCHECK de l'image interroge `/ready` | S1, S2 |
| EX-03 | Chaque prédiction indique la version du modèle qui l'a produite | Champ `model_version` dans chaque réponse | S1 |
| EX-04 | Le service démarre depuis un clone propre en suivant la procédure documentée | Un autre binôme suit le README sans aide : en Python (S1), avec `docker compose up` (S2) | S1, S2 |
| EX-05 | Le modèle justifie sa complexité face à la baseline de persistance | MAE du modèle inférieure à celle de la persistance sur le test temporel, lue dans `metadata.json` ; seuil automatisé en CI en S4 | S1, S4 |
| EX-06 | Aucun secret dans le dépôt ni dans l'image | `.env` absent de git ; rien dans `docker history` ni `docker inspect` ; scan automatisé à partir de S4 | S2 |
| EX-07 | Les erreurs importantes sont observables dans les logs | Modèle non chargé, base indisponible : la cause est lisible dans les logs (terminal uvicorn en S1, `docker compose logs` en S2) | S1, S2 |
| EX-08 | Chaque prédiction est traçable | Entrées, sortie, version du modèle et horodatage UTC journalisés en base | S2 |
| EX-09 | Un autre binôme peut exploiter le service avec le README et le runbook | Revue croisée : démarrer, vérifier la santé, arrêter, diagnostiquer `/ready` en 503 | S2, S9 |
| EX-10 | Rejouer le pipeline sur une même période ne change pas la table gold | Ingestion deux fois : 0 ligne nouvelle ; `dbt build` rejoué : même empreinte MD5 de `gold.gold_hourly_features` (README, section Pipeline) | S3 |
| EX-11 | Aucune feature n'utilise une information postérieure à l'instant de prédiction | Revue de `gold_hourly_features.sql` : seule la cible regarde H+1 (`lead`), et seulement si l'heure suivante existe ; features dérivées calculées par `velov.features` | S3 |
| EX-12 | Une table gold qui viole le contrat n'est jamais publiée | `contract: enforced` dbt (build refusé) + tests dbt (un test en échec bloque l'aval) + contrat Pandera vérifié par `train.py --source gold` ; `tests/test_contract.py` | S3 |
| EX-13 | Le modèle servi est retrouvable jusqu'à son code et ses données | `GET /v1/model` donne la version du registre et le run ; le run porte le commit, l'empreinte des données, les paramètres et les métriques | S4 |
| EX-14 | Un modèle n'est promu que s'il bat le champion et la persistance sur la même fenêtre récente | Sortie de `velov.promote` ; tag `promotion` sur la version promue ; alias `previous-champion` pour le retour arrière | S4 |
| EX-15 | Aucun changement n'arrive sur `main` sans CI au vert | Workflow `ci` : lint, tests (dont EX-05), scan de secrets, build et `/ready` de l'image ; protection de branche sur `main` | S4 |
| EX-16 | L'API a un SLO de latence écrit, vérifié par un test de charge | SLO et capacité mesurée dans le runbook ; tableau des paliers Locust et courbe de saturation dans le README, avec machine et protocole | S5 |
| EX-17 | Une optimisation du modèle n'est servie qu'avec son triplet mesuré | Écart de prédiction ou précision, taille et latence avant et après, dans un ADR | S5 |
| EX-18 | Le remplacement du modèle suit une stratégie et des critères de retour arrière écrits d'avance | Section du runbook : stratégie, signaux, seuils, commande de retour arrière | S5 |
| EX-19 | L'API n'est jamais exposée en clair hors de la machine qui la sert | Sur la VM : seul le proxy écoute vers l'extérieur, en HTTPS (S6) ; dans le cloud : groupe de sécurité ouvert à la seule adresse du poste, limite assumée dans l'ADR-0003 | S6, S7 |
| EX-20 | L'état du service est lisible sans ouvrir un terminal sur la machine | Tableau Grafana : trafic, erreurs, latence, saturation (S6) ; dans le cloud : journaux `/velov/<binôme>` avec rétention explicite | S6, S7 |
| EX-21 | Une dérive des données ou des prédictions déclenche une alerte, pas une découverte tardive | Règles Prometheus (S6) et rapport de rejeu Evidently | S6 |
| EX-22 | Le service tourne dans le cloud avec un coût estimé, mesuré et décidé par écrit | `docs/couts.md` : tarifs, hypothèses nommées, trois niveaux de trafic, mesure Locust du service réel face à la VM ; `docs/adr/0003-deploiement-cloud.md` : Fargate retenu, Lambda et batch écartés, ce qui ferait changer d'avis | S7 |
| EX-23 | Aucun appelant non authentifié n'obtient de prédiction | `X-API-Key` exigée sur `/v1/predict` (`src/velov/api/security.py`) ; `tests/test_security.py` couvre sans clé / mauvaise clé / bonne clé, et le job `image` de la CI rejoue les trois cas sur l'image réelle ; `/health` et `/ready` restent libres pour les sondes | S8 |
| EX-24 | Aucun secret ne vit dans le dépôt, dans l'image ni dans une définition de tâche | Job `secrets` de la CI : gitleaks sur tout l'historique + refus d'un fichier de secret suivi par git ; `docker history` sans trace de la clé (vérifié en CI) ; la définition de tâche ne porte qu'un ARN (`"secrets"`), jamais de valeur dans `environment` | S8 |
| EX-25 | Chaque permission accordée est prouvée par un refus, et le compte est rendu vide | `aws iam simulate-principal-policy` sur le rôle de tâche : `allowed, implicitDeny, implicitDeny` (`deploy/07_harden.sh`, sorties dans `docs/teardown.md`) ; bucket sans accès public, chiffré, refusant le non-TLS ; `scripts/verify_teardown.sh` : deux listes vides par région et capture `docs/teardown.png` | S8 |

## Conventions associées

- **Horodatage** : les instants sont échangés et stockés en UTC, avec fuseau explicite (ISO 8601).
  Les features calendaires sont calculées en heure locale (Europe/Paris).
- **Versions** : une image est identifiée par la version du modèle et le SHA court du commit, jamais par `latest`.
- **Mesures de performance** : un chiffre de latence ou de débit ne compte pour EX-16 et EX-17 qu'avec son protocole
  (machine, cœurs, versions, commit, paliers, durée, échauffement). Le test de charge part d'une autre machine que l'API.

## Suivi

Chaque rendu indique, dans son README, les exigences couvertes et la preuve associée (test, commande, capture).
Les sessions suivantes ajoutent des moyens de vérification (CI, monitoring, scan), pas de nouvelles exigences
sans qu'elles soient inscrites ici.
