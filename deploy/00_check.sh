#!/usr/bin/env bash
# Étape 0 (S7) : vérifie que le terminal est prêt AVANT de créer la moindre ressource.
# Ne crée rien, ne modifie rien : lisible sans risque.
set -euo pipefail

fail() { echo "ÉCHEC : $*" >&2; exit 1; }

command -v aws >/dev/null || fail "la CLI AWS n'est pas installée (winget/brew/zip officiel)"
aws --version 2>&1 | grep -q "aws-cli/2" || echo "ATTENTION : CLI v1 détectée, le polycopié suppose la v2"

[ -f deploy/env.sh ] || fail "deploy/env.sh absent : cp deploy/env.sh.example deploy/env.sh puis l'éditer"
# shellcheck source=/dev/null
. deploy/env.sh

: "${AWS_REGION:?AWS_REGION non défini dans deploy/env.sh}"
: "${B:?B (numéro de binôme) non défini dans deploy/env.sh}"
: "${ACCOUNT:?ACCOUNT vide : aws sts get-caller-identity a échoué, la clé est-elle configurée ?}"

ARN=$(aws sts get-caller-identity --query Arn --output text)
case "$ARN" in
  *":root") fail "vous êtes connecté en root : utilisez un utilisateur IAM (polycopié S7, slide 3)" ;;
  *) echo "Identité  : $ARN" ;;
esac

echo "Compte    : $ACCOUNT"
echo "Région    : $AWS_REGION"
echo "Binôme    : $B"
git check-ignore -q deploy/env.sh || fail "deploy/env.sh n'est PAS ignoré par git"
echo "git       : deploy/env.sh est bien ignoré"

echo
echo "Budget : à créer une seule fois dans la console (Billing › Budgets › Create budget),"
echo "         Monthly cost budget, alertes à 50 / 80 / 100 %, avec les deux adresses du binôme."
echo "         Sans accès à Billing : noter ici le crédit restant affiché, à relire en fin de TP8."
