#!/usr/bin/env bash
# Étape 3 (S7), 2/2 : cluster, groupe de sécurité ouvert à la SEULE adresse du poste,
# service Fargate à une tâche.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=/dev/null
. deploy/env.sh

aws ecs describe-clusters --clusters "velov-$B" --query 'clusters[0].status' --output text 2>/dev/null | grep -q ACTIVE || \
  aws ecs create-cluster --cluster-name "velov-$B" \
      --tags "key=Project,value=velov" "key=Owner,value=$B" >/dev/null
echo "Cluster : velov-$B"

VPC=$(aws ec2 describe-vpcs --filters Name=is-default,Values=true --query 'Vpcs[0].VpcId' --output text)
SUBNET=$(aws ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC" --query 'Subnets[0].SubnetId' --output text)

SG=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=velov-api-$B" "Name=vpc-id,Values=$VPC" \
     --query 'SecurityGroups[0].GroupId' --output text 2>/dev/null || true)
if [ -z "$SG" ] || [ "$SG" = "None" ]; then
  SG=$(aws ec2 create-security-group --group-name "velov-api-$B" --description "API velov $B" \
       --vpc-id "$VPC" --query GroupId --output text)
  aws ec2 create-tags --resources "$SG" --tags "Key=Project,Value=velov" "Key=Owner,Value=$B"
fi

# Ouvert à /32, l'adresse publique de CE poste, et à rien d'autre : une API de TP qui
# accepte 0.0.0.0/0 est scannée en quelques minutes. L'adresse change si vous changez de
# réseau (Wi-Fi de l'école -> partage de connexion) : relancer ce script pour la rouvrir.
MYIP=$(curl -s https://checkip.amazonaws.com)
aws ec2 authorize-security-group-ingress --group-id "$SG" --protocol tcp --port 8000 \
    --cidr "$MYIP/32" 2>/dev/null || echo "Règle déjà présente pour $MYIP/32"
echo "Groupe de sécurité : $SG (8000/tcp depuis $MYIP/32 uniquement)"

if aws ecs describe-services --cluster "velov-$B" --services api \
     --query 'services[0].status' --output text 2>/dev/null | grep -q ACTIVE; then
  aws ecs update-service --cluster "velov-$B" --service api \
      --task-definition "velov-api-$B" --desired-count 1 --force-new-deployment >/dev/null
  echo "Service mis à jour (nouvelle révision déployée)"
else
  aws ecs create-service --cluster "velov-$B" --service-name api \
      --task-definition "velov-api-$B" --desired-count 1 --launch-type FARGATE \
      --network-configuration "awsvpcConfiguration={subnets=[$SUBNET],securityGroups=[$SG],assignPublicIp=ENABLED}" \
      --tags "key=Project,value=velov" "key=Owner,value=$B" --propagate-tags SERVICE >/dev/null
  echo "Service créé"
fi

aws ecs wait services-stable --cluster "velov-$B" --services api
aws ecs describe-services --cluster "velov-$B" --services api \
    --query 'services[0].{desired:desiredCount,running:runningCount,taskdef:taskDefinition}'

IP=$(./scripts/task_ip.sh)
echo "export IP=$IP"
echo
echo "--- Vérifications ---"
curl -s --max-time 10 "http://$IP:8000/ready"; echo
curl -s --max-time 10 "http://$IP:8000/v1/model" | head -c 400; echo
