#!/usr/bin/env bash
# Étape 4 (S8) : prouver le rôle de tâche par un REFUS, puis verrouiller le bucket.
#
# « La politique a l'air bonne » ne prouve rien. simulate-principal-policy évalue la
# demande comme IAM le ferait vraiment, politique de rôle ET politique de bucket comprises.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=/dev/null
. deploy/env.sh

BUCKET="velov-models-$B"
TASK_ROLE_ARN=$(aws iam get-role --role-name "velov-task-$B" --query Role.Arn --output text)

echo "--- Ce que le rôle de tâche a le droit de faire sur $BUCKET/models/ ---"
for a in s3:GetObject s3:PutObject s3:DeleteObject; do
  DECISION=$(aws iam simulate-principal-policy --policy-source-arn "$TASK_ROLE_ARN" \
      --action-names "$a" --resource-arns "arn:aws:s3:::$BUCKET/models/x" \
      --query 'EvaluationResults[0].EvalDecision' --output text)
  printf '  %-18s %s\n' "$a" "$DECISION"
done
echo "  (attendu : allowed, implicitDeny, implicitDeny)"

echo
echo "--- Et sur le reste du bucket, hors du préfixe models/ ---"
aws iam simulate-principal-policy --policy-source-arn "$TASK_ROLE_ARN" \
    --action-names s3:GetObject --resource-arns "arn:aws:s3:::$BUCKET/secrets/x" \
    --query 'EvaluationResults[0].EvalDecision' --output text

echo
echo "--- Verrouillage du bucket ---"
aws s3api put-public-access-block --bucket "$BUCKET" \
    --public-access-block-configuration \
    BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
echo "  accès public : bloqué aux quatre niveaux"

# Versioning : un `aws s3 sync --delete` malheureux ne détruit plus le champion servi.
# Contrepartie assumée : le teardown devra supprimer les VERSIONS, pas seulement les objets.
aws s3api put-bucket-versioning --bucket "$BUCKET" --versioning-configuration Status=Enabled
echo "  versioning   : activé"

aws s3api put-bucket-encryption --bucket "$BUCKET" --server-side-encryption-configuration \
    '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"},"BucketKeyEnabled":true}]}'
echo "  chiffrement  : SSE-S3 par défaut"

python3 scripts/render.py deploy/s3/bucket-policy.json > /tmp/bp.json
aws s3api put-bucket-policy --bucket "$BUCKET" --policy file:///tmp/bp.json
echo "  politique    : tout refus hors TLS, lecture réservée au compte"

echo
echo "--- Vérification : une requête en HTTP simple doit être refusée ---"
aws s3 ls "s3://$BUCKET/models/" --no-verify-ssl --endpoint-url "http://s3.$AWS_REGION.amazonaws.com" 2>&1 \
  | tail -2 || true
echo "  (attendu : AccessDenied — si la commande liste des objets, la politique n'est pas active)"
