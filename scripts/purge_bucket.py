#!/usr/bin/env python3
"""Vide un bucket S3 versionné, marqueurs de suppression compris (S8, teardown étape 4).

Pourquoi un script et pas `aws s3 rb --force` : avec le versioning activé (étape 4 du TP8),
`rb --force` supprime les objets *courants* en créant des marqueurs de suppression. Le
bucket contient alors plus d'objets qu'avant, `delete-bucket` échoue avec
`BucketNotEmpty`, et on cherche longtemps pourquoi.

Usage :
    python3 scripts/purge_bucket.py velov-models-b07
"""

from __future__ import annotations

import sys

import boto3


def purge(bucket: str) -> int:
    client = boto3.client("s3")
    supprimes = 0
    for page in client.get_paginator("list_object_versions").paginate(Bucket=bucket):
        lot = [
            {"Key": o["Key"], "VersionId": o["VersionId"]}
            for cle in ("Versions", "DeleteMarkers")
            for o in page.get(cle, [])
        ]
        for debut in range(0, len(lot), 1000):  # l'API en accepte 1 000 par appel
            tranche = lot[debut : debut + 1000]
            client.delete_objects(Bucket=bucket, Delete={"Objects": tranche, "Quiet": True})
            supprimes += len(tranche)
    return supprimes


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("usage : python3 scripts/purge_bucket.py <bucket>")
    bucket = sys.argv[1]
    print(f"{purge(bucket)} version(s) et marqueur(s) supprimés de {bucket}")


if __name__ == "__main__":
    main()
