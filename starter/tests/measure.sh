#!/usr/bin/env bash
# Замеры ЛР 3: проверка правильности, 1 прогрев + 5 измерений.
# Использование: bash tests/measure.sh no_idx | with_idx
set -euo pipefail

LABEL="${1:?usage: measure.sh <no_idx|with_idx>}"
OUT="tests/measurements.csv"
PSQL="docker compose exec -T db psql -q -X -U lab_admin -d webdb"

mkdir -p evidence/lab3
[ -f "$OUT" ] || echo "query,variant,parameters,rows,run,sql_ms,http_seconds,sql_requests,index_bytes" > "$OUT"

# Якорь keyset: последняя строка страницы перед OFFSET 5000
ANCHOR=$($PSQL -t -A -F'|' -c "SELECT created_at, id FROM app.tasks WHERE project_id=1 ORDER BY created_at DESC, id DESC OFFSET 4999 LIMIT 1;")
A_TS="${ANCHOR%%|*}"; A_ID="${ANCHOR##*|}"
echo "anchor: created_at=$A_TS id=$A_ID"

Q1_OFFSET="SELECT id, title, status, priority, assignee_id, created_at FROM app.tasks WHERE project_id = 1 ORDER BY created_at DESC, id DESC LIMIT 20 OFFSET 5000;"
Q1_KEYSET="SELECT id, title, status, priority, assignee_id, created_at FROM app.tasks WHERE project_id = 1 AND (created_at, id) < ('$A_TS', $A_ID) ORDER BY created_at DESC, id DESC LIMIT 20;"
Q2="SELECT date_trunc('day', t.created_at AT TIME ZONE 'UTC') AS day, count(DISTINCT t.id) AS tasks, count(c.id) AS comments FROM app.tasks t JOIN app.task_comments c ON c.task_id = t.id WHERE t.status = 'done' GROUP BY 1 ORDER BY 1;"

# ПРОВЕРКА ПРАВИЛЬНОСТИ ДО ИЗМЕРЕНИЯ: offset и keyset обязаны дать одинаковые id
$PSQL -t -A -c "SELECT id FROM app.tasks WHERE project_id=1 ORDER BY created_at DESC, id DESC LIMIT 20 OFFSET 5000;" > /tmp/q1a.txt
$PSQL -t -A -c "SELECT id FROM app.tasks WHERE project_id=1 AND (created_at,id) < ('$A_TS',$A_ID) ORDER BY created_at DESC, id DESC LIMIT 20;" > /tmp/q1b.txt
if diff -q /tmp/q1a.txt /tmp/q1b.txt >/dev/null; then echo "Q1 correctness: IDENTICAL"; else echo "Q1 MISMATCH"; exit 1; fi

size_of () { $PSQL -t -A -c "SELECT COALESCE(pg_relation_size(to_regclass('$1')),0);"; }
IDX_Q1=$(size_of app.tasks_project_time_idx)
IDX_Q2=$(size_of app.task_comments_task_idx)

measure () {  # name params sql rows index_bytes
  local name="$1" params="$2" sql="$3" rows="$4" idx="$5" plan ms run
  $PSQL -t -A -c "EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) $sql" > /dev/null   # прогрев
  for run in 1 2 3 4 5; do
    plan=$($PSQL -t -A -c "EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) $sql")
    echo "$plan" > "evidence/lab3/${name}_${LABEL}_run${run}.json"
    ms=$(echo "$plan" | grep -o '"Execution Time": [0-9.]*' | head -1 | awk '{print $3}')
    echo "${name}_${LABEL},variant_11,${params},${rows},${run},${ms},,,${idx}" >> "$OUT"
    echo "  ${name}_${LABEL} run${run}: ${ms} ms"
  done
}

measure Q1_offset "offset=5000"     "$Q1_OFFSET" 20 "$IDX_Q1"
measure Q1_keyset "anchor=$A_ID"    "$Q1_KEYSET" 20 "$IDX_Q1"
measure Q2        "status=done"     "$Q2"        35 "$IDX_Q2"
echo "index_bytes: Q1=$IDX_Q1 Q2=$IDX_Q2"
