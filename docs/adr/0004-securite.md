# ADR-0004 : Comment on authentifie les appels à l'API, et où vit la clé

- Statut : accepté
- Date : 2026-12-10
- Auteurs : équipe velov (KARA, LEBRETON, TITAOU)
- Complète : ADR-0003 (Fargate, pas de HTTPS devant la tâche)

## Contexte

À la fin du TP7, n'importe qui joignant le port 8000 de la tâche pouvait prédire. Le groupe
de sécurité limitait l'accès à l'adresse IP du poste — c'est un **filtre réseau**, pas une
authentification : une adresse publique se partage entre tous les postes d'un réseau, change
quand on change de Wi-Fi, et ne dit jamais *qui* appelle.

Ce qu'il faut décider : **comment l'API reconnaît un appelant légitime**, et **où vit le
secret qui le prouve**. Deux décisions distinctes, souvent confondues.

Contraintes réelles du projet :

- les appelants sont des **applications**, pas des personnes : il n'y a pas d'utilisateur
  final à qui demander un mot de passe, et aucune donnée personnelle en jeu ;
- il y en a **un petit nombre connu d'avance** (l'application de démonstration, Locust, le
  rejeu de S6) ;
- le service tourne en **HTTP simple** derrière le groupe de sécurité (ADR-0003) : pas d'ALB,
  pas de certificat ;
- le TP dure deux séances et finit par un teardown : tout ce qui demande une infrastructure
  permanente (annuaire d'identités, autorité de certification) est hors budget.

## Décision 1 — Clé d'API dans un en-tête `X-API-Key`

| Option | Ce qu'elle apporte | Ce qu'elle coûte |
|---|---|---|
| **Clé d'API partagée (retenue)** | 15 lignes, testable, aucun service tiers, suffisante contre l'appelant non autorisé | Une seule clé pour tous : la révoquer coupe tout le monde ; ne survit pas à une écoute du réseau |
| OAuth2 / OIDC (Cognito, Keycloak) | Identité par appelant, jetons courts, révocation ciblée, rotation automatique | Un fournisseur d'identité à déployer et à payer ; aucun utilisateur final à authentifier ici |
| mTLS (certificat client) | Très fort, résiste à l'écoute, identité par appelant | Une autorité de certification à gérer, des certificats à distribuer et à renouveler ; sans ALB, c'est à uvicorn de les valider |
| JWT signé | Pas d'état côté serveur, charge utile utile | Il faut quand même une clé de signature et son stockage : on déplace le problème sans le résoudre |

**Clé d'API.** La seule menace qu'on cherche à écarter est l'appelant non autorisé qui tombe
sur l'adresse de la tâche. Une clé de 32 octets dans un en-tête la couvre. OAuth2 et mTLS
répondent à des questions que ce projet ne pose pas (qui est l'utilisateur ? comment révoquer
un appelant sans couper les autres ?), au prix d'une infrastructure permanente.

Trois choix d'implémentation méritent d'être écrits (`src/velov/api/security.py`) :

1. **`secrets.compare_digest`, pas `==`.** Une comparaison de chaînes s'arrête au premier
   caractère différent ; le temps de réponse laisse alors deviner la clé caractère par
   caractère. Un test de non-régression le vérifie (`test_comparaison_en_temps_constant`).
2. **`/health` et `/ready` restent libres.** Ce sont les sondes de l'orchestrateur
   (HEALTHCHECK Docker, `healthCheck` ECS, Prometheus). Les protéger obligerait à donner la
   clé à l'infrastructure, et une sonde qui échoue en 401 ferait tuer la tâche en boucle :
   une panne causée par la sécurité elle-même.
3. **`API_KEY` absente = 500, pas 200.** `os.environ["API_KEY"]` lève. Une API qui démarre
   sans clé et laisse passer tout le monde est pire qu'une API qui refuse de servir.

## Décision 2 — La valeur dans AWS Secrets Manager

| Option | Pourquoi pas |
|---|---|
| En dur dans le code ou l'image | Lisible par `docker history`, et ineffaçable d'une couche antérieure (c'est exactement le défaut n° 1 de l'audit Dockerfile du TP2) |
| Dans `environment` de la définition de tâche | Lisible par quiconque a `ecs:DescribeTaskDefinition`, et une révision est **immuable** : la clé y reste pour toujours |
| Variable d'environnement posée à la main | Ne survit pas au redéploiement ; personne ne sait plus quelle valeur tourne |
| **SSM Parameter Store (SecureString)** | Gratuit en standard, et sait faire la même injection. Vrai concurrent — voir ci-dessous |
| **Secrets Manager (retenu)** | 0,40 $/mois/secret, mais rotation intégrée et politique de ressource par secret |

**Secrets Manager**, pour deux raisons et pas pour son prix :

1. **La rotation est un objet de première classe.** L'entrée « clé divulguée » du runbook
   doit pouvoir être exécutée sous pression. Avec Secrets Manager, changer la valeur est une
   commande, et la tâche la relit au redéploiement suivant. Parameter Store ferait la même
   chose en standard, mais la rotation y est à écrire soi-même.
2. **Une politique de ressource par secret.** On peut dire « seul `velov-exec-<B>` lit ce
   secret » des deux côtés (politique du rôle *et* politique du secret), ce qui rend le
   moindre privilège vérifiable.

Honnêtement : **à 0,40 $/mois contre 0 $, Parameter Store serait défendable pour ce projet.**
La différence tient à la rotation, qui est au programme du TP, et au fait que `valueFrom`
accepte les deux de la même façon — changer d'avis coûterait une ligne dans `taskdef.json`.

**Qui lit le secret.** Le rôle d'**exécution** (`velov-exec-<B>`), pas le rôle de **tâche**.
C'est l'agent ECS qui résout `valueFrom` *avant* de démarrer le conteneur. Si le code
applicatif était compromis, il ne pourrait pas relire la clé dans Secrets Manager : il n'aurait
que la valeur déjà présente dans son propre environnement.

## Ce qu'on sait que ça ne protège pas

- **La clé circule en clair.** Pas de TLS devant la tâche (ADR-0003) : quiconque observe le
  réseau entre le poste et AWS lit la clé. C'est la limite principale, et elle est **assumée
  pour un TP** : la clé est jetable et le compte est supprimé à la fin de la séance. Pour un
  vrai service, il faut un ALB avec un certificat ACM **avant** de parler de clé d'API.
- **Une seule clé pour tous les appelants.** Impossible de savoir lequel a fuité, ni de
  couper l'un sans couper les autres.
- **Pas de limite de débit.** Une clé volée permet autant d'appels qu'on veut, jusqu'à saturer
  la tâche. Un seuil par clé (429) est listé en Stretch du TP8.
- **Aucune journalisation des appels refusés.** On ne verrait pas une tentative d'attaque par
  essais successifs. À ajouter avec les métriques de S6.

## Ce qui ferait changer d'avis

| Changement | Décision à revoir |
|---|---|
| Des **utilisateurs finaux**, ou un client mobile dans lequel la clé serait embarquée (donc extractible) | → OAuth2/OIDC : la clé partagée n'est plus tenable |
| Plus de **trois ou quatre appelants**, ou le besoin de révoquer l'un sans couper les autres | → une clé par appelant, puis un fournisseur d'identité |
| Un **ALB avec certificat** devant la tâche | → la clé d'API devient acceptable hors TP ; mTLS devient possible à coût raisonnable |
| Des **données personnelles** dans les requêtes (trajets d'abonnés) | → chiffrement en transit obligatoire, journalisation des accès, et relecture de `docs/model_card.md` |
| **Plus de dix secrets** à gérer | → recomparer Secrets Manager et Parameter Store : 4 $/mois contre 0 $ change le raisonnement |
