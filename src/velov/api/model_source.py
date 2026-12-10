"""Où l'API va chercher le paquet du modèle (S7, étape 2).

Jusqu'au TP6, le paquet (`model.joblib` + `metadata.json`) était copié dans l'image au build.
Sur AWS, on veut l'inverse : **une image, plusieurs modèles**. L'image ne contient plus de
modèle, la tâche Fargate reçoit `MODEL_URI` et lit le paquet sur S3 au démarrage.

Trois cas, dans cet ordre :
    MODEL_URI=s3://bucket/prefixe   -> téléchargé dans un dossier temporaire au démarrage
    MODEL_URI=/chemin/local         -> lu tel quel (utile pour tester la même image en local)
    MODEL_URI absent                -> MODEL_DIR (comportement S1 à S6, inchangé)

Pourquoi au démarrage et pas à chaque requête : le téléchargement est lent (centaines de ms),
et un modèle qui changerait sous les pieds de l'API rendrait deux prédictions voisines
incomparables. Changer de modèle = redéployer la tâche, ce qui est tracé.

Le rôle IAM de la tâche n'autorise que la lecture de ce préfixe : aucune clé AWS n'est
embarquée ni passée en variable d'environnement (voir deploy/ecs/task-policy.json).
"""

from __future__ import annotations

import logging
import os
import tempfile
from pathlib import Path
from urllib.parse import urlparse

logger = logging.getLogger("velov.api.model_source")

# Les dossiers temporaires sont gardés vivants pour toute la durée du process : si l'objet
# TemporaryDirectory était ramassé par le GC, le dossier serait effacé sous le modèle chargé.
_KEEP_ALIVE: list[tempfile.TemporaryDirectory] = []


def parse_s3_uri(uri: str) -> tuple[str, str]:
    """`s3://bucket/models/v3` -> `("bucket", "models/v3")`."""
    parsed = urlparse(uri)
    if parsed.scheme != "s3" or not parsed.netloc:
        raise ValueError(f"URI S3 invalide : {uri!r} (attendu s3://bucket/prefixe)")
    return parsed.netloc, parsed.path.strip("/")


def download_s3_prefix(uri: str, dest: Path) -> Path:
    """Télécharge tous les objets sous le préfixe dans `dest`, en conservant l'arborescence."""
    import boto3  # import local : seules les tâches cloud en ont besoin

    bucket, prefix = parse_s3_uri(uri)
    client = boto3.client("s3")
    dest = dest.resolve()
    downloaded = 0
    for page in client.get_paginator("list_objects_v2").paginate(Bucket=bucket, Prefix=prefix):
        for obj in page.get("Contents", []):
            key = obj["Key"]
            if key.endswith("/"):  # marqueur de "dossier" créé par la console
                continue
            relative = key[len(prefix) :].lstrip("/")
            target = (dest / relative).resolve()
            # Une clé contenant « .. » écrirait hors du dossier temporaire : on refuse.
            if not target.is_relative_to(dest):
                raise ValueError(f"Clé S3 refusée (sortie du dossier de destination) : {key!r}")
            target.parent.mkdir(parents=True, exist_ok=True)
            client.download_file(bucket, key, str(target))
            downloaded += 1
    if downloaded == 0:
        raise FileNotFoundError(f"Aucun objet sous {uri} : préfixe vide ou droits insuffisants")
    logger.info("Paquet du modèle téléchargé depuis %s (%d objets)", uri, downloaded)
    return dest


def resolve_model_dir() -> Path:
    """Retourne le dossier local contenant `metadata.json` et le fichier du modèle."""
    uri = os.getenv("MODEL_URI")
    if not uri:
        return Path(os.getenv("MODEL_DIR", "models"))
    if not uri.startswith("s3://"):
        return Path(uri)
    tmp = tempfile.TemporaryDirectory(prefix="velov-model-")
    _KEEP_ALIVE.append(tmp)
    return download_s3_prefix(uri, Path(tmp.name))
