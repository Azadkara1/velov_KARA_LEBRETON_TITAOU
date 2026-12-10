# Audit d'une sécurisation d'API écrite par une IA (S8, Should)

**Mode : IA imposée.** Demande faite à l'assistant : *« Sécurise mon API FastAPI avec une
clé d'API. »* Le code fonctionne : sans clé on reçoit 401, avec la bonne clé on reçoit 200.
Six défauts quand même, et aucun ne se voit en testant les deux cas évidents.

## Le code produit

```python
# security.py
import os
from fastapi import HTTPException, Header

API_KEY = os.getenv("API_KEY", "dev-secret-key")


def verify_api_key(x_api_key: str = Header(...)):
    if x_api_key != API_KEY:
        raise HTTPException(status_code=403, detail=f"Invalid API key: {x_api_key}")
    return x_api_key


# main.py
app = FastAPI(dependencies=[Depends(verify_api_key)])
```

## Les six défauts, du plus grave au moins grave

### 1. Une clé par défaut en dur

**Le défaut.** `os.getenv("API_KEY", "dev-secret-key")`. Si la variable n'est pas définie —
un `--env-file` oublié, une faute de frappe dans la définition de tâche, un conteneur lancé
à la main pour « juste vérifier un truc » — l'API démarre **sans erreur** et accepte
`dev-secret-key`. Cette valeur est dans le code, donc sur GitHub, donc connue. Et c'est
précisément dans ces moments-là (lancement à la va-vite, débogage) qu'on expose un port.

Le pire : **rien ne le signale**. Les logs disent « Application startup complete », `/ready`
répond 200, et les tests passent — ils définissent `API_KEY`.

**La correction.** `os.environ["API_KEY"]`, qui lève `KeyError` : l'API démarre, mais toute
prédiction répond 500. Une API qui refuse de servir est un incident visible ; une API qui
sert tout le monde avec une clé publique est une fuite silencieuse. Testé :
`test_api_sans_cle_configuree_ne_laisse_pas_passer`.

### 2. `!=` au lieu de `secrets.compare_digest`

**Le défaut.** La comparaison de deux chaînes en Python s'arrête au premier caractère
différent. Le temps de réponse dépend donc du nombre de caractères corrects au début de la
clé. Avec assez de requêtes et de la patience, on devine la clé **caractère par caractère**,
sans jamais avoir à l'essayer en entier.

C'est l'objection qu'on entend qualifier de théorique. Elle l'est beaucoup moins ici
qu'ailleurs : notre API n'a **aucune limite de débit** (ADR-0004, limites assumées), donc
rien n'empêche les dizaines de milliers de mesures nécessaires.

**La correction.** `secrets.compare_digest(x_api_key, expected)`, qui compare en temps
constant. Un test de non-régression lit le source de la fonction et refuse `== expected` :
le défaut pourrait revenir à la faveur d'une « simplification », et aucun test de
comportement ne le verrait.

### 3. La clé invalide est renvoyée dans le message d'erreur

**Le défaut.** `detail=f"Invalid API key: {x_api_key}"`. La valeur reçue repart dans la
réponse — et part donc dans les journaux du client, dans les traces d'erreur, dans les
captures d'écran de tickets. Si un appelant légitime se trompe de *champ* et envoie, disons,
un jeton d'un autre service, ce jeton est maintenant écrit dans trois endroits de plus.

**La correction.** Un message fixe : `"clé absente ou invalide"`. Ne jamais renvoyer à
l'appelant ce qu'il a envoyé quand il s'agit d'un secret.

### 4. 403 au lieu de 401, et `Header(...)` obligatoire

**Le défaut.** Deux nuances qui changent le comportement observable. (a) **403** signifie
« je sais qui tu es, tu n'as pas le droit » ; **401** signifie « je ne sais pas qui tu es ».
Ici, c'est 401 — et un client correct sait qu'un 401 veut dire « présente une clé », alors
qu'un 403 veut dire « inutile de réessayer ». (b) `Header(...)` rend l'en-tête **obligatoire
au sens de la validation Pydantic** : un appel sans en-tête ne reçoit pas 401 mais **422
Unprocessable Entity**, avec un corps détaillant la structure attendue. Le cas « sans clé »
du sujet échoue donc, alors que le code « marche ».

**La correction.** `Header(default=None)` puis le test explicite, et
`status.HTTP_401_UNAUTHORIZED` avec un en-tête `WWW-Authenticate`.

### 5. La dépendance est posée sur **toute** l'application

**Le défaut.** `FastAPI(dependencies=[Depends(verify_api_key)])` protège **toutes** les
routes, `/health` et `/ready` comprises. Conséquence immédiate, et c'est une panne, pas une
gêne : le `HEALTHCHECK` de l'image et le `healthCheck` ECS appellent `/ready` **sans clé**.
Ils reçoivent 401, la tâche est déclarée malsaine, ECS la tue, en redémarre une, qui est
déclarée malsaine… Le service ne démarre plus du tout, et la cause est la sécurité elle-même.
Même effet sur Prometheus en S6, qui perd toute visibilité.

C'est le défaut le plus intéressant de la liste : il ne s'agit ni de cryptographie ni de
secret, mais de **savoir quelles routes servent à qui**. Aucune IA ne peut le deviner sans
connaître notre déploiement.

**La correction.** La dépendance route par route, sur les seules routes métier :
`@app.post("/v1/predict", dependencies=[Depends(require_key)])`. Testé par
`test_sondes_sans_cle`.

### 6. Aucune distinction entre « clé absente » et « clé fausse »… dans le mauvais sens

**Le défaut.** Celui-ci est plus subtil que les autres, parce qu'il ressemble à une qualité.
Avec `Header(...)`, les deux cas donnent des réponses **différentes** : 422 avec le détail du
champ manquant quand l'en-tête est absent, 403 avec la valeur quand il est faux. Un appelant
hostile apprend ainsi (a) le nom exact de l'en-tête attendu, et (b) qu'il a trouvé le bon
champ. C'est de l'information gratuite.

**La correction.** Même code et même message dans les deux cas, vérifié par un test qui
compare les deux réponses entières (`test_mauvaise_cle_ne_revele_rien`).

## Ce qu'on en retient

| | |
|---|---|
| **Ce que l'IA a bien fait** | L'architecture est la bonne : une dépendance FastAPI, un en-tête dédié, la clé lue dans l'environnement et non dans le code. Le squelette est juste. |
| **Ce qu'elle a raté** | Les **marges**. Que se passe-t-il quand la variable manque, quand la clé est presque juste, quand c'est la sonde qui appelle ? Le cas nominal est traité ; aucun cas limite ne l'est. |
| **Le défaut le plus coûteux** | Le n° 1 : il ne casse rien, ne se voit dans aucun test, et transforme un oubli de configuration en API ouverte. |
| **Le défaut le plus spectaculaire** | Le n° 5 : il casse tout, immédiatement et en production seulement — en local, sans orchestrateur, personne n'appelle `/ready`. |
| **La leçon, commune au TP2 et au TP7** | Une IA répond à la question posée. « Sécurise mon API » ne dit pas quelles routes sont des sondes, qu'il n'y a pas de limite de débit, ni que le message d'erreur finira dans les journaux d'un tiers. **Ces informations-là ne sont pas dans le code : elles sont dans le déploiement.** C'est précisément ce que les trois audits (Dockerfile, définition de tâche, sécurisation) ont en commun. |
