#!/usr/bin/env bash
# Étape 3 (S7), 1/2 : deux rôles, un groupe de journaux, une définition de tâche.
#
# DEUX rôles, et pas un seul, parce qu'ils servent à deux moments différents :
#   - rôle d'EXÉCUTION (velov-exec-$B) : utilisé par l'agent ECS AVANT que le conteneur
#     démarre, pour tirer l'image d'ECR et écrire dans CloudWatch Logs ;
#   - rôle de TÂCHE (velov-task-$B) : utilisé par le code DANS le conteneur, ici boto3
#     qui lit le paquet du modèle. Il n'a le droit de lire QUE models/* de notre bucket.
# Confondre les deux donnerait au code applicatif le droit de tirer n'importe quelle image.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=/dev/null
. deploy/env.sh
: "${IMG:?IMG non défini : lancer deploy/01_ecr.sh en premier}"
# S8 : la définition de tâche référence maintenant l'ARN du secret (jamais sa valeur).
: "${SECRET_ARN:?SECRET_ARN non défini : lancer deploy/06_secret.sh en premier (S8)}"

create_role() {  # $1 = nom du rôle
  aws iam get-role --role-name "$1" >/dev/null 2>&1 || \
    aws iam create-role --role-name "$1" --tags $TAGS \
        --assume-role-policy-document file://deploy/ecs/trust.json >/dev/null
  echo "Rôle : $1"
}

create_role "velov-exec-$B"
aws iam attach-role-policy --role-name "velov-exec-$B" \
    --policy-arn arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy

create_role "velov-task-$B"
python3 scripts/render.py deploy/ecs/task-policy.json > /tmp/tp.json
aws iam put-role-policy --role-name "velov-task-$B" \
    --policy-name lire-modele --policy-document file:///tmp/tp.json

# Journaux : une rétention EXPLICITE. Par défaut un groupe de logs garde tout « pour
# toujours » et continue de se facturer longtemps après le teardown.
aws logs create-log-group --log-group-name "/velov/$B" 2>/dev/null || true
aws logs tag-log-group --log-group-name "/velov/$B" \
    --tags "Project=velov,Owner=$B" 2>/dev/null || true
aws logs put-retention-policy --log-group-name "/velov/$B" --retention-in-days 7
echo "Journaux : /velov/$B (rétention 7 jours)"

python3 scripts/render.py deploy/ecs/taskdef.json > /tmp/td.json
REVISION=$(aws ecs register-task-definition --cli-input-json file:///tmp/td.json \
    --query 'taskDefinition.revision' --output text)
echo "Définition de tâche : velov-api-$B:$REVISION"

echo
echo "--- À relire dans /tmp/td.json (relecture par le rôle B) ---"
python3 - <<'PY'
import json
d = json.load(open("/tmp/td.json", encoding="utf-8"))
c = d["containerDefinitions"][0]
print(f"  cpu / memory      : {d['cpu']} / {d['memory']}  (attendu 512 / 1024)")
print(f"  rôle d'exécution  : {d['executionRoleArn'].rsplit('/', 1)[-1]}")
print(f"  rôle de tâche     : {d['taskRoleArn'].rsplit('/', 1)[-1]}")
print(f"  image             : {c['image']}")
print(f"  MODEL_URI         : {[e['value'] for e in c['environment'] if e['name'] == 'MODEL_URI'][0]}")
print(f"  pilote de logs    : {c['logConfiguration']['logDriver']} -> {c['logConfiguration']['options']['awslogs-group']}")
secrets = [s["name"] for s in c.get("secrets", [])]
print(f"  secrets injectés  : {secrets or 'aucun (normal au TP7)'}")
env_names = [e["name"] for e in c["environment"]]
assert "API_KEY" not in env_names, "API_KEY en clair dans environment : interdit (TP8, étape 3)"
PY
