#!/usr/bin/env bash
# Teardown complet du déploiement AWS (S8, étape 6). À LIRE AVANT DE LANCER.
#
# L'ORDRE N'EST PAS ARBITRAIRE. Chaque étape échoue si la précédente n'est pas faite :
#   1. service      desired-count 0, ATTENDRE l'arrêt des tâches, puis delete-service
#   2. cluster      refusé tant qu'un service y existe
#   3. ECR          --force, sinon refusé s'il reste des images
#   4. S3           supprimer les VERSIONS (le versioning a été activé à l'étape 4 du TP8 :
#                   `rb --force` laisse les versions et le bucket reste non supprimable)
#   5. secret       --force-delete-without-recovery, sinon 7 jours de rétention minimum
#   6. logs, SG     le groupe de sécurité reste pris tant qu'une interface réseau l'utilise
#                   (quelques minutes après l'arrêt de la tâche) : d'où la boucle d'attente
#   7. rôles IAM    un rôle qui porte encore des politiques ne se supprime pas
#
# Ce qui N'EST PAS supprimé, volontairement : l'alerte de budget. Elle ne coûte rien et
# c'est elle qui préviendra si quelque chose a été oublié.
#
# Usage :
#     . deploy/env.sh && ./scripts/teardown.sh            # demande confirmation
#     . deploy/env.sh && ./scripts/teardown.sh --oui      # sans confirmation
set -uo pipefail   # pas de -e : une ressource déjà absente ne doit pas arrêter le teardown
cd "$(dirname "$0")/.."
# shellcheck source=/dev/null
. deploy/env.sh
: "${B:?}" "${AWS_REGION:?}"

CLUSTER="velov-$B"
BUCKET="velov-models-$B"
REPO="velov-api-$B"
SECRET="velov/$B/api-key"
LOGS="/velov/$B"

if [ "${1:-}" != "--oui" ]; then
  echo "Ce script supprime DÉFINITIVEMENT, dans $AWS_REGION :"
  echo "  service + cluster $CLUSTER, dépôt ECR $REPO (images comprises),"
  echo "  bucket $BUCKET (toutes versions), secret $SECRET, journaux $LOGS,"
  echo "  groupe de sécurité velov-api-$B, rôles velov-exec-$B et velov-task-$B."
  printf 'Taper le numéro de binôme (%s) pour confirmer : ' "$B"
  read -r reponse
  [ "$reponse" = "$B" ] || { echo "Annulé."; exit 1; }
fi

etape() { echo; echo "=== $* ==="; }

etape "1/7 Service ECS"
aws ecs update-service --cluster "$CLUSTER" --service api --desired-count 0 >/dev/null 2>&1 \
  && echo "desired-count 0 ; attente de l'arrêt des tâches..." \
  && aws ecs wait services-stable --cluster "$CLUSTER" --services api
aws ecs delete-service --cluster "$CLUSTER" --service api --force >/dev/null 2>&1 \
  && echo "service supprimé" || echo "service déjà absent"

etape "2/7 Cluster ECS"
aws ecs delete-cluster --cluster "$CLUSTER" >/dev/null 2>&1 \
  && echo "cluster supprimé" || echo "cluster déjà absent"
# Les définitions de tâche ne se suppriment pas, elles se désenregistrent. Elles ne coûtent
# rien, mais elles portent nos tags : sans cette boucle, la vérification finale ne sera pas vide.
for arn in $(aws ecs list-task-definitions --family-prefix "velov-api-$B" --query 'taskDefinitionArns[]' --output text 2>/dev/null); do
  aws ecs deregister-task-definition --task-definition "$arn" >/dev/null 2>&1
  aws ecs delete-task-definitions --task-definitions "$arn" >/dev/null 2>&1
done
echo "définitions de tâche désenregistrées"

etape "3/7 Dépôt ECR"
aws ecr delete-repository --repository-name "$REPO" --force >/dev/null 2>&1 \
  && echo "dépôt supprimé (images comprises)" || echo "dépôt déjà absent"

etape "4/7 Bucket S3 (versions comprises)"
if aws s3api head-bucket --bucket "$BUCKET" >/dev/null 2>&1; then
  python3 scripts/purge_bucket.py "$BUCKET"
  aws s3api delete-bucket --bucket "$BUCKET" && echo "bucket supprimé"
else
  echo "bucket déjà absent"
fi

etape "5/7 Secret"
aws secretsmanager delete-secret --secret-id "$SECRET" --force-delete-without-recovery >/dev/null 2>&1 \
  && echo "secret supprimé sans rétention" || echo "secret déjà absent"

etape "6/7 Journaux et groupe de sécurité"
aws logs delete-log-group --log-group-name "$LOGS" >/dev/null 2>&1 \
  && echo "groupe de journaux supprimé" || echo "journaux déjà absents"
SG=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=velov-api-$B" \
     --query 'SecurityGroups[0].GroupId' --output text 2>/dev/null)
if [ -n "$SG" ] && [ "$SG" != "None" ]; then
  # L'interface réseau de la tâche met quelques minutes à disparaître ; tant qu'elle
  # existe, DependencyViolation. On réessaie plutôt que d'abandonner.
  for i in $(seq 1 20); do
    if aws ec2 delete-security-group --group-id "$SG" >/dev/null 2>&1; then
      echo "groupe de sécurité $SG supprimé"; break
    fi
    [ "$i" = 20 ] && { echo "ÉCHEC : $SG encore utilisé par une interface réseau. Réessayer dans 5 min." >&2; break; }
    printf '  interface réseau encore attachée, nouvel essai (%s/20)\r' "$i"; sleep 20
  done
else
  echo "groupe de sécurité déjà absent"
fi

etape "7/7 Rôles IAM"
for role in "velov-exec-$B" "velov-task-$B"; do
  aws iam get-role --role-name "$role" >/dev/null 2>&1 || { echo "$role déjà absent"; continue; }
  for p in $(aws iam list-attached-role-policies --role-name "$role" --query 'AttachedPolicies[].PolicyArn' --output text); do
    aws iam detach-role-policy --role-name "$role" --policy-arn "$p"
  done
  for p in $(aws iam list-role-policies --role-name "$role" --query 'PolicyNames[]' --output text); do
    aws iam delete-role-policy --role-name "$role" --policy-name "$p"
  done
  aws iam delete-role --role-name "$role" && echo "$role supprimé"
done

echo
echo "=== Vérification ==="
./scripts/verify_teardown.sh
