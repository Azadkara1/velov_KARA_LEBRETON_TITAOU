#!/usr/bin/env bash
# Vérifier le teardown PAR LES TAGS, pas de mémoire (S8, étape 6).
#
# Deux listes doivent être vides. La première interroge l'API de tags, qui voit toutes les
# ressources taguées de la région ; la seconde rattrape IAM, qui est GLOBAL et n'apparaît
# donc dans aucune région — c'est l'oubli classique.
#
# Usage :
#     . deploy/env.sh && ./scripts/verify_teardown.sh [--region eu-north-1 ...]
set -uo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=/dev/null
. deploy/env.sh
: "${B:?}" "${AWS_REGION:?}"

REGIONS=("$AWS_REGION")
while [ $# -gt 0 ]; do
  case "$1" in
    --region) REGIONS+=("$2"); shift 2 ;;
    *) echo "option inconnue : $1" >&2; exit 2 ;;
  esac
done

RESTE=0
for region in "${REGIONS[@]}"; do
  echo "--- Ressources taguées Project=velov / Owner=$B dans $region ---"
  ARNS=$(aws resourcegroupstaggingapi get-resources --region "$region" \
         --tag-filters Key=Project,Values=velov Key=Owner,Values="$B" \
         --query 'ResourceTagMappingList[].ResourceARN' --output json)
  echo "$ARNS"
  [ "$(echo "$ARNS" | tr -d '[][:space:]')" = "" ] || RESTE=1
done

echo "--- Rôles IAM velov-* (service global, hors région) ---"
ROLES=$(aws iam list-roles --query "Roles[?starts_with(RoleName, 'velov-')].RoleName" --output json)
echo "$ROLES"
[ "$(echo "$ROLES" | tr -d '[][:space:]')" = "" ] || RESTE=1

echo "--- Secrets velov/$B (un secret en attente de suppression compte encore) ---"
SECRETS=$(aws secretsmanager list-secrets --include-planned-deletion \
          --filters "Key=name,Values=velov/$B" --query 'SecretList[].Name' --output json 2>/dev/null)
echo "$SECRETS"
[ "$(echo "$SECRETS" | tr -d '[][:space:]')" = "" ] || RESTE=1

echo
if [ "$RESTE" = 0 ]; then
  echo "OK : rien ne reste. Faire la capture de la console Tag Editor -> docs/teardown.png"
else
  echo "IL RESTE DES RESSOURCES (voir ci-dessus). Le teardown n'est pas terminé." >&2
fi
exit "$RESTE"
