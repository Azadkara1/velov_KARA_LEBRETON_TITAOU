"""Authentification de l'API (S8, étape 2).

Jusqu'au TP7, n'importe qui joignant le port 8000 pouvait prédire. Le groupe de sécurité
limitait l'accès à une adresse IP ; ce n'est pas une authentification : une IP se partage,
se réutilise, et ne dit pas QUI appelle.

Le contrat :
  - les routes **métier** exigent l'en-tête `X-API-Key` ;
  - `/health` et `/ready` restent libres : ce sont les sondes de l'orchestrateur
    (HEALTHCHECK Docker, healthCheck ECS, Prometheus). Les protéger reviendrait à donner
    la clé à l'infrastructure, et une sonde qui échoue en 401 ferait tuer la tâche en boucle.

Trois détails qui comptent :

1. `os.environ["API_KEY"]` lève KeyError, donc 500, si la variable manque. C'est VOULU :
   une API qui démarrerait sans clé et laisserait passer tout le monde est pire qu'une API
   qui refuse de servir. L'erreur est bruyante et immédiate, pas silencieuse.
2. `secrets.compare_digest` et non `==` : la comparaison de deux chaînes s'arrête au premier
   caractère différent, et le temps de réponse laisse alors deviner la clé caractère par
   caractère. `compare_digest` compare en temps constant.
3. Le même message et le même code (401) pour « clé absente » et « clé fausse » : distinguer
   les deux dirait à l'appelant s'il a trouvé un nom d'en-tête valide.
"""

from __future__ import annotations

import os
import secrets

from fastapi import Header, HTTPException, status

HEADER = "X-API-Key"


def require_key(x_api_key: str | None = Header(default=None, alias=HEADER)) -> None:
    """Dépendance FastAPI : laisse passer si l'en-tête porte la bonne clé, 401 sinon."""
    expected = os.environ["API_KEY"]  # KeyError (500) si absente : voulu, voir le module
    if x_api_key is None or not secrets.compare_digest(x_api_key, expected):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="clé absente ou invalide",
            headers={"WWW-Authenticate": HEADER},
        )
