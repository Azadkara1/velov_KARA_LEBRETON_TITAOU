#!/usr/bin/env bash
# Adresse IP publique de la tâche qui tourne (S7). Deux sauts : la tâche ne porte pas
# d'IP, c'est son interface réseau (ENI) qui en a une, et elle change à chaque
# redéploiement — d'où ce script plutôt qu'une valeur notée quelque part.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=/dev/null
. deploy/env.sh

TASK=$(aws ecs list-tasks --cluster "velov-$B" --service-name api --desired-status RUNNING \
       --query 'taskArns[0]' --output text)
[ "$TASK" != "None" ] || { echo "Aucune tâche en cours sur velov-$B (desired-count à 0 ?)" >&2; exit 1; }

ENI=$(aws ecs describe-tasks --cluster "velov-$B" --tasks "$TASK" \
      --query "tasks[0].attachments[0].details[?name=='networkInterfaceId'].value" --output text)
aws ec2 describe-network-interfaces --network-interface-ids "$ENI" \
    --query 'NetworkInterfaces[0].Association.PublicIp' --output text
