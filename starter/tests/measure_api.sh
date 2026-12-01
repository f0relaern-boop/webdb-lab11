#!/usr/bin/env bash
# Задание 3.5: пять HTTP-запросов до и после изменения.
# Использование: bash tests/measure_api.sh no_idx | with_idx
set -euo pipefail
LABEL="${1:?usage: measure_api.sh <no_idx|with_idx>}"
OUT="tests/measurements.csv"
PSQL="docker compose exec -T db psql -q -X -U lab_admin -d webdb"
mkdir -p evidence/lab3
IDX_LIST=$($PSQL -t -A -c "SELECT COALESCE(pg_relation_size(to_regclass('app.tasks_project_time_idx')),0);")
IDX_COMP=$($PSQL -t -A -c "SELECT COALESCE(pg_relation_size(to_regclass('app.task_comments_task_idx')),0);")
api () {
  local name="$1" url="$2" params="$3" rows="$4" nreq="$5" idx="$6" code t run
  code=$(curl -s -o /dev/null -w '%{http_code}' "$url")
  if [ "$code" != "200" ]; then echo "СТОП: $name вернул $code"; exit 1; fi
  echo "${name}_${LABEL} warmup HTTP $code" >> evidence/lab3/http_status.txt
  for run in 1 2 3 4 5; do
    t=$(curl -s -o /dev/null -w '%{time_total}' "$url")
    echo "${name}_${LABEL},variant_11,${params},${rows},${run},,${t},${nreq},${idx}" >> "$OUT"
    echo "  ${name}_${LABEL} run${run}: ${t} s"
  done
}
api API_list   "http://127.0.0.1:8080/projects/1/tasks?limit=20" "limit=20"      20 1 "$IDX_LIST"
api API_object "http://127.0.0.1:8080/tasks/25000"               "task_id=25000" 3  2 "$IDX_COMP"
