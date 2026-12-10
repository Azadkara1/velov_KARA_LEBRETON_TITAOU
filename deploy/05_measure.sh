#!/usr/bin/env bash
# Étape 4 (S7) : mesurer le service cloud avec le MÊME locustfile qu'en S5.
# Lancé DEPUIS LE POSTE, jamais depuis la machine qui sert l'API : sinon on mesure
# la contention du poste, pas le service (protocole de mesure, S5).
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=/dev/null
. deploy/env.sh

IP=${IP:-$(./scripts/task_ip.sh)}
USERS=${USERS:-10}
DUREE=${DUREE:-2m}
OUT=${OUT:-results/cloud}
mkdir -p "$(dirname "$OUT")"

echo "Cible      : http://$IP:8000"
echo "Protocole  : $USERS usagers, montée 2/s, $DUREE, locustfile de S5"
curl -sf --max-time 10 "http://$IP:8000/ready" >/dev/null || { echo "ÉCHEC : /ready ne répond pas" >&2; exit 1; }

# Échauffement : les premières requêtes paient le chargement paresseux de scikit-learn.
for _ in $(seq 1 20); do curl -s -o /dev/null "http://$IP:8000/health"; done

locust -f loadtest/locustfile.py --headless -u "$USERS" -r 2 -t "$DUREE" \
       --host "http://$IP:8000" --csv "$OUT" --only-summary

echo
echo "Chiffres à reporter dans docs/couts.md et le README :"
python3 - "$OUT"_stats.csv <<'PY'
import csv, sys
for row in csv.DictReader(open(sys.argv[1], encoding="utf-8")):
    if row["Name"] == "Aggregated":
        print(f"  requêtes      : {row['Request Count']} (échecs : {row['Failure Count']})")
        print(f"  p50 / p95     : {row['50%']} ms / {row['95%']} ms")
        print(f"  débit         : {float(row['Requests/s']):.1f} req/s")
PY
