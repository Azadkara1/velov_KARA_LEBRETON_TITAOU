#!/usr/bin/env python3
"""Exporte le paquet du champion pour le dépôt sur S3 (S7, étape 2).

À lancer SUR LA VM, là où MLFLOW_TRACKING_URI pointe le serveur MLflow du binôme.

Trois choses dans le dossier de sortie, et pas une de plus :
  - `model.joblib` + `metadata.json` : le paquet que l'API sait charger (empreinte vérifiée) ;
  - `mlflow-model/` : le modèle tel que le registre le stocke, dont le fichier `MLmodel`.
    Il n'est pas lu par l'API ; il est là pour qu'on puisse, six mois plus tard, retrouver
    la signature et l'environnement depuis le seul contenu du bucket.

Et une addition au `metadata.json` : le numéro de version du registre et l'alias. Sans lui,
`/v1/model` affiche « 0.1.0 » (la version du code du modèle) et on ne peut pas répondre à
« est-ce bien la version 3 du registre qui tourne ? » (EX-13).

Usage :
    python scripts/export_champion.py --out export/champion
"""

from __future__ import annotations

import argparse
import json
from datetime import UTC, datetime
from pathlib import Path


def main() -> None:
    parser = argparse.ArgumentParser(description="Exporte le champion du registre vers un dossier.")
    parser.add_argument("--out", type=Path, default=Path("export/champion"))
    parser.add_argument("--version", help="une version précise du registre plutôt que le champion")
    args = parser.parse_args()

    import mlflow
    from mlflow import MlflowClient

    from velov.registry import CHAMPION_ALIAS, deliver
    from velov.tracking import REGISTERED_MODEL, require_tracking_uri
    from velov.train import METADATA_FILENAME

    require_tracking_uri()
    client = MlflowClient()
    mv = (
        client.get_model_version(REGISTERED_MODEL, args.version)
        if args.version
        else client.get_model_version_by_alias(REGISTERED_MODEL, CHAMPION_ALIAS)
    )

    # 1. le paquet servi par l'API (vérifie l'empreinte SHA-256 au passage)
    deliver(args.out, args.version)

    # 2. le modèle du registre, pour le fichier MLmodel
    mlflow.artifacts.download_artifacts(
        artifact_uri=f"models:/{REGISTERED_MODEL}/{mv.version}",
        dst_path=str(args.out / "mlflow-model"),
    )

    # 3. la provenance, dans le metadata.json que /v1/model renvoie
    metadata_path = args.out / METADATA_FILENAME
    metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
    metadata["registry"] = {
        "model": REGISTERED_MODEL,
        "version": str(mv.version),
        "alias": CHAMPION_ALIAS if not args.version else None,
        "run_id": mv.run_id,
        "exported_at": datetime.now(UTC).isoformat(timespec="seconds"),
    }
    metadata_path.write_text(json.dumps(metadata, indent=2, ensure_ascii=False), encoding="utf-8")

    print(f"Export prêt : {args.out} (registre version {mv.version}, run {mv.run_id[:8]})")
    print(f"Déposer avec : deploy/02_s3_model.sh {args.out}")


if __name__ == "__main__":
    main()
