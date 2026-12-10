# ADR-0003 : Où faire tourner l'API en production

- Statut : accepté
- Date : 2026-12-10
- Auteurs : équipe velov (KARA, LEBRETON, TITAOU)
- Remplace : rien. Complète l'ADR-0002 (batch horaire) côté serving.

## Contexte

Jusqu'au TP6, l'API tournait sur une VM, derrière un proxy HTTPS, en Docker Compose. Ça
marche, mais trois choses nous gênent :

1. la VM est une machine que *nous* administrons : système à mettre à jour, disque à
   surveiller, et une panne matérielle arrête le service ;
2. le modèle est **dans l'image**. Changer de modèle oblige à reconstruire et redéployer
   l'image, alors que le code n'a pas bougé ;
3. rien ne nous dit ce que le service coûterait si le trafic était multiplié par cent.

Le besoin réel, lui, est modeste : une API HTTP sans état, qui charge un modèle au
démarrage et répond en quelques millisecondes, à un trafic faible et irrégulier
(≈ 1 req/s en démo, pics ouvrables). Le projet doit rester **démontable en une commande**
à la fin du TP8 : tout ce qui n'est pas supprimable facilement est un mauvais choix ici.

## Options envisagées

| Option | Démarrage à froid | Modèle de coût | Ce qu'elle impose | Teardown |
|---|---|---|---|---|
| **A. Fargate (ECS), 1 tâche 0,5 vCPU / 1 Go** | tâche déjà chaude | temps réservé : ≈ 0,033 $/h, ≈ 24 $/mois en continu | une définition de tâche, deux rôles, un groupe de sécurité | `desired-count 0` puis suppression ; vérifiable par tags |
| **B. Lambda + API Gateway** | 3 à 8 s au premier appel (scikit-learn + 0,7 Mo de modèle), puis chaud | requêtes : ~0 $ à faible trafic | image Lambda ou couche, modèle en /tmp, limite 15 min, 250 Mo décompressé | simple |
| **C. Batch : prédictions pré-calculées sur S3, servies en statique** | sans objet | quasi nul (quelques centimes) | un ordonnanceur, et **plus d'API** | très simple |
| **D. EC2 (la VM, mais chez AWS)** | — | ≈ 7 $/mois (t3.small) + disque, facturé en continu | tout ce qu'on voulait arrêter d'administrer | manuel, facile à oublier |
| **E. App Runner / ECS sur EC2** | — | intermédiaire | une couche de plus à expliquer | moyen |

## Décision

**Option A — ECS Fargate, une tâche 0,5 vCPU / 1 Go, image sur ECR, modèle lu sur S3 au
démarrage.**

Trois raisons, dans l'ordre :

1. **C'est la même image qu'en local et sur la VM.** Aucune réécriture du code de serving,
   aucun paquet spécifique au fournisseur : `uvicorn velov.api.main:app` tourne de la même
   façon dans les trois endroits. Si AWS devient indésirable, l'image part ailleurs telle
   quelle. C'est le critère qui a éliminé B, qui aurait imposé un `handler` Lambda, donc
   deux chemins de code à maintenir et à tester.
2. **La latence est prévisible.** Le modèle est chargé une fois au démarrage, pas à la
   première requête. Un démarrage à froid Lambda de plusieurs secondes sur un endpoint de
   prédiction serait visible pour l'utilisateur et rendrait le SLO de S5 incomparable
   d'un déploiement à l'autre.
3. **Le découplage image / modèle est acquis au passage.** `MODEL_URI` pointe un préfixe S3
   (`velov.api.model_source`) : promouvoir un nouveau champion = déposer un paquet et
   redéployer la tâche, sans reconstruire l'image. Le rôle de tâche ne peut lire que ce
   préfixe.

**Rejets explicites :**

- **B (Lambda)** : le démarrage à froid et le second chemin de code coûtent plus cher que
  les ~8 $/mois que Fargate facture au niveau démo. Reste le bon choix si le trafic devient
  *rare et sporadique* (quelques dizaines d'appels par jour) : à ce régime, Fargate paie du
  temps mort et Lambda ne paie rien.
- **C (batch pré-calculé)** : techniquement le moins cher, et honnêtement défendable pour
  20 stations — mais ce n'est plus une API de prédiction. On ne pourrait plus répondre à une
  requête avec une météo ou un remplissage qui n'était pas prévu à l'avance. Garder en tête
  pour un cache des cas les plus fréquents.
- **D (EC2)** : réintroduit exactement le travail d'administration qu'on voulait sortir du
  projet, et se facture 24 h/24 qu'on s'en serve ou non.

## Conséquences

**Bonnes.** Plus de système à maintenir ; une tâche qui meurt est remplacée par ECS ;
`desired-count 0` suffit à ramener la facture à quelques centimes (`docs/couts.md`, § 5) ;
le déploiement entier est quatre scripts relisibles (`deploy/01` à `deploy/04`).

**Mauvaises, assumées.**

- **Une seule tâche, une seule zone de disponibilité** : pendant un redéploiement ou la
  perte de la zone, le service est indisponible. Acceptable pour un TP, pas pour un vrai
  service — la suite serait un ALB devant deux tâches sur deux zones.
- **Pas de HTTPS.** La tâche expose `8000/tcp` en clair, protégée seulement par un groupe
  de sécurité ouvert à l'adresse du poste (`/32`). C'est strictement moins bon que la VM du
  TP6, qui avait un proxy TLS. En production il faudrait un ALB avec un certificat ACM ;
  ici, le coût de l'ALB (≈ 18 $/mois, deux fois la tâche) ne se justifie pas. **Conséquence
  directe : la clé d'API du TP8 circule en clair sur ce chemin** — elle est donc traitée
  comme une clé de TP, jetable, et le TP8 le dit dans son propre ADR.
- **L'adresse IP publique change à chaque redéploiement**, d'où `scripts/task_ip.sh` plutôt
  qu'une adresse notée quelque part.
- **Le coût ne suit pas le trafic.** Entre 1 et 30 req/s, la facture est identique : on paie
  du temps réservé. C'est bien tant que le service tourne aux heures utiles ; c'est une perte
  sèche s'il tourne la nuit pour rien.

## Ce qui ferait changer cette décision

- Le trafic devient **rare et sporadique** (< ~50 000 prédictions/mois, pas de contrainte de
  latence au premier appel) → repasser sur **B (Lambda)**, le temps mort de Fargate n'étant
  plus payable.
- Le trafic devient **soutenu et prévisible 24 h/24** (> ~10 tâches en permanence) → comparer
  Fargate à ECS sur EC2 réservé ; au-delà d'une dizaine de tâches, l'écart de prix par vCPU
  devient le poste principal.
- Une **disponibilité** est exigée par contrat → ALB + ≥ 2 tâches sur ≥ 2 zones, ce qui ajoute
  le coût de l'ALB et rend l'ADR caduc sur le point « une seule tâche ».
- Le modèle grossit au point que le **téléchargement au démarrage** devienne long (> ~30 s) →
  revenir à un modèle embarqué dans l'image, ou monter un volume EFS, et réexaminer le
  découplage image / modèle.
- Le cours, l'école ou le client impose **un autre fournisseur** → l'image et `MODEL_URI`
  sont portables ; ce qui ne l'est pas, ce sont les quatre scripts `deploy/` et les rôles IAM.
