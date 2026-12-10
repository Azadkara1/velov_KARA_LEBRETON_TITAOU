#!/usr/bin/env bash
# Étape 1 (S7) : dépôt ECR immuable, image construite en linux/amd64, taguée par le commit.
# Idempotent : relancer le script ne casse rien (le dépôt n'est créé que s'il manque).
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=/dev/null
. deploy/env.sh

REPO_NAME="velov-api-$B"
REGISTRY="$ACCOUNT.dkr.ecr.$AWS_REGION.amazonaws.com"

aws ecr describe-repositories --repository-names "$REPO_NAME" >/dev/null 2>&1 || \
  aws ecr create-repository --repository-name "$REPO_NAME" \
      --image-tag-mutability IMMUTABLE \
      --image-scanning-configuration scanOnPush=true \
      --tags $TAGS >/dev/null
echo "Dépôt ECR : $REGISTRY/$REPO_NAME (IMMUTABLE)"

aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY"

# Un tag d'image = un commit. Pas de `latest` : un dépôt IMMUTABLE refuserait la
# deuxième poussée, et surtout « latest » ne dit pas QUEL code tourne.
COMMIT=$(git rev-parse --short HEAD)
if [ -n "$(git status --porcelain)" ]; then
  echo "ATTENTION : arbre de travail modifié, l'image ne correspondra pas exactement au commit $COMMIT" >&2
fi
IMG="$REGISTRY/$REPO_NAME:$COMMIT"

# --platform linux/amd64 : les postes Apple Silicon construisent en arm64 par défaut, et
# Fargate X86_64 refuserait l'image avec « image Manifest does not contain descriptor ».
docker buildx build --platform linux/amd64 -t "$IMG" --push .

echo "export IMG=$IMG" >> deploy/env.sh
echo "IMG = $IMG (ajouté à deploy/env.sh)"

echo
echo "--- Vérifications ---"
aws ecr describe-images --repository-name "$REPO_NAME" \
    --query 'imageDetails[].imageTags' --output text
docker buildx imagetools inspect "$IMG" | grep -i platform
