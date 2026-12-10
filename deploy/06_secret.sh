#!/usr/bin/env bash
# Étape 3 (S8) : la clé d'API dans Secrets Manager, injectée dans la tâche au démarrage.
#
# Ce que ce script NE FAIT PAS : écrire la clé quelque part. Elle est générée par openssl,
# envoyée directement à Secrets Manager, et n'apparaît ni dans l'historique du shell (la
# valeur est une substitution de commande, pas un argument littéral tapé), ni dans un
# fichier, ni dans la définition de tâche — qui ne porte qu'un ARN.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=/dev/null
. deploy/env.sh

NAME="velov/$B/api-key"

if aws secretsmanager describe-secret --secret-id "$NAME" >/dev/null 2>&1; then
  echo "Secret déjà présent : $NAME (utiliser deploy/08_rotate.sh pour le changer)"
else
  aws secretsmanager create-secret --name "$NAME" --tags $TAGS \
      --description "Cle d'API de l'API velov du binome $B" \
      --secret-string "$(openssl rand -hex 32)" >/dev/null
  echo "Secret créé : $NAME"
fi

SECRET_ARN=$(aws secretsmanager describe-secret --secret-id "$NAME" --query ARN --output text)
export SECRET_ARN
grep -q '^export SECRET_ARN=' deploy/env.sh && sed -i.bak '/^export SECRET_ARN=/d' deploy/env.sh
echo "export SECRET_ARN=$SECRET_ARN" >> deploy/env.sh
rm -f deploy/env.sh.bak
echo "SECRET_ARN ajouté à deploy/env.sh (l'ARN, pas la valeur)"

# Seul le rôle d'EXÉCUTION lit ce secret, et seulement celui-là : c'est l'agent ECS qui
# résout "valueFrom" avant de démarrer le conteneur. Le rôle de TÂCHE n'en a pas besoin,
# et ne doit pas l'avoir : si le code était compromis, il ne pourrait pas relire la clé.
python3 scripts/render.py deploy/ecs/secret-policy.json > /tmp/sp.json
aws iam put-role-policy --role-name "velov-exec-$B" \
    --policy-name lire-cle-api --policy-document file:///tmp/sp.json
echo "Politique lire-cle-api posée sur velov-exec-$B"

# La définition de tâche et le service sont reconstruits par les scripts du TP7, qui
# sont idempotents : une seule description de la définition de tâche, pas deux à tenir à jour.
deploy/03_iam_ecs.sh
deploy/04_service.sh

echo
echo "--- Vérifications (étape 3) ---"
echo "1. Aucune API_KEY en clair dans la révision :"
aws ecs describe-task-definition --task-definition "velov-api-$B" \
    --query 'taskDefinition.containerDefinitions[0].{environment:environment,secrets:secrets}'
IP=$(./scripts/task_ip.sh)
PAYLOAD='{"station_id":3,"timestamp":"2026-10-06T08:00:00+02:00","capacity":20,"bikes_available":12,"temperature":14.5,"is_raining":false}'
echo "2. Sans clé (attendu 401) :"
curl -s -o /dev/null -w '   %{http_code}\n' -X POST "http://$IP:8000/v1/predict" \
     -H 'Content-Type: application/json' -d "$PAYLOAD"
echo "3. Avec la clé (attendu 200) :"
KEY=$(aws secretsmanager get-secret-value --secret-id "$NAME" --query SecretString --output text)
curl -s -o /dev/null -w '   %{http_code}\n' -X POST "http://$IP:8000/v1/predict" \
     -H 'Content-Type: application/json' -H "X-API-Key: $KEY" -d "$PAYLOAD"
unset KEY
