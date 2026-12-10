#!/usr/bin/env python3
"""Rend un gabarit `${VARIABLE}` avec l'environnement courant (deploy/ecs/*.json, deploy/s3/*.json).

Équivalent de `envsubst` du polycopié, avec deux différences voulues :
  - une variable manquante fait ÉCHOUER le rendu, au lieu d'écrire une chaîne vide. Une
    politique IAM rendue avec `arn:aws:s3:::velov-models-/models/*` serait acceptée par AWS
    et ne protégerait rien ; on préfère un message d'erreur ;
  - `envsubst` n'est pas installé partout (ni sur macOS sans gettext, ni sur Git Bash) ;
    python3 l'est, puisqu'il faut déjà le projet.

Usage :
    python3 scripts/render.py deploy/ecs/taskdef.json > /tmp/td.json
"""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path
from string import Template

REQUIRED_HINT = "Variable absente : avez-vous fait `. deploy/env.sh` dans CE terminal ?"


def render(path: Path, env: dict[str, str]) -> str:
    try:
        return Template(path.read_text(encoding="utf-8")).substitute(env)
    except KeyError as missing:
        raise SystemExit(f"{path} : {REQUIRED_HINT}\n  manquante : {missing.args[0]}") from missing


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("usage : python3 scripts/render.py <gabarit.json>")
    path = Path(sys.argv[1])
    rendered = render(path, dict(os.environ))
    if path.suffix == ".json":
        json.loads(rendered)  # un JSON invalide doit échouer ici, pas dans l'API AWS
    sys.stdout.write(rendered)


if __name__ == "__main__":
    main()
