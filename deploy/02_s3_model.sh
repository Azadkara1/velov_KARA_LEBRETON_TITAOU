#!/usr/bin/env bash
# Étape 2 (S7) : le paquet du champion sur S3, puis test en local AVANT le cloud.
#
# Le paquet vient du registre MLflow de la VM (alias champion), pas d'un fichier traîné
# à la main : c'est ce qui rend la version servie retrouvable (EX-13).
#
# Préalable, SUR LA VM (MLFLOW_TRACKING_URI pointant son serveur) :
#     python -m velov.registry deliver --out export/champion
#     python scripts/export_champion.py --out export/champion   # ajoute MLmodel + la version du registre
# puis, DEPUIS LE POSTE :
#     scp -r <vm>:~/velov-mlops/export/champion export/
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=/dev/null
. deploy/env.sh

BUCKET="velov-models-$B"
SRC=${1:-export/champion}

[ -f "$SRC/metadata.json" ] || { echo "ÉCHEC : $SRC/metadata.json introuvable (export du champion non récupéré)" >&2; exit 1; }

# us-east-1 est le seul cas où LocationConstraint doit être omis (particularité de l'API S3).
if ! aws s3api head-bucket --bucket "$BUCKET" >/dev/null 2>&1; then
  if [ "$AWS_REGION" = "us-east-1" ]; then
    aws s3api create-bucket --bucket "$BUCKET" >/dev/null
  else
    aws s3api create-bucket --bucket "$BUCKET" \
        --create-bucket-configuration "LocationConstraint=$AWS_REGION" >/dev/null
  fi
fi
aws s3api put-bucket-tagging --bucket "$BUCKET" \
    --tagging "TagSet=[{Key=Project,Value=velov},{Key=Owner,Value=$B}]"
echo "Bucket : s3://$BUCKET (région $AWS_REGION)"

aws s3 sync "$SRC" "s3://$BUCKET/models/$MODEL_VERSION/" --delete
aws s3 ls "s3://$BUCKET/models/$MODEL_VERSION/" --recursive

echo
echo "--- Test en local, avec la même image et le même URI que la tâche Fargate ---"
echo "MODEL_URI=s3://$BUCKET/models/$MODEL_VERSION uvicorn velov.api.main:app --port 8000"
echo "curl -s localhost:8000/ready && curl -s localhost:8000/v1/model"
