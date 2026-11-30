#!/usr/bin/env bash
set -euo pipefail
LABEL="${1:?usage: measure_q3.sh <no_idx|with_idx>}"
OUT="tests/measurements.csv"
PSQL="docker compose exec -T db psql -q -X -U lab_admin -d webdb"
mkdir -p evidence/lab3
IDX=$($PSQL -t -A -c "SELECT COALESCE(pg_relation_size(to_regclass('app.task_comments_task_idx')),0);")
Q3="SELECT id, author_id, body, created_at FROM app.task_comments WHERE task_id = 25000 ORDER BY created_at, id;"
$PSQL -t -A -c "EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) $Q3" > /dev/null
for run in 1 2 3 4 5; do
  plan=$($PSQL -t -A -c "EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) $Q3")
  echo "$plan" > "evidence/lab3/Q3_${LABEL}_run${run}.json"
  ms=$(echo "$plan" | grep -o '"Execution Time": [0-9.]*' | head -1 | awk '{print $3}')
  echo "Q3_${LABEL},variant_11,task_id=25000,3,${run},${ms},,,${IDX}" >> "$OUT"
  echo "  Q3_${LABEL} run${run}: ${ms} ms"
done
echo "index_bytes: Q3=$IDX"
