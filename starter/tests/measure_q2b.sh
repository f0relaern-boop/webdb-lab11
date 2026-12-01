#!/usr/bin/env bash
# Задание 3.4: переписать Q2 без лишнего чтения.
# Гипотеза: исходный Q2 соединяет 35000 задач x 3 = 105000 строк и считает
# count(DISTINCT t.id), что требует узла Sort для устранения повторов.
# Предварительная агрегация комментариев по task_id убирает DISTINCT и Sort.
set -euo pipefail
OUT="tests/measurements.csv"
PSQL="docker compose exec -T db psql -q -X -U lab_admin -d webdb"
mkdir -p evidence/lab3

Q2_ORIG="SELECT date_trunc('day', t.created_at AT TIME ZONE 'UTC') AS day, count(DISTINCT t.id) AS tasks, count(c.id) AS comments FROM app.tasks t JOIN app.task_comments c ON c.task_id = t.id WHERE t.status = 'done' GROUP BY 1 ORDER BY 1;"
Q2_NEW="SELECT date_trunc('day', t.created_at AT TIME ZONE 'UTC') AS day, count(*) AS tasks, sum(c.n) AS comments FROM app.tasks t JOIN (SELECT task_id, count(*) AS n FROM app.task_comments GROUP BY task_id) c ON c.task_id = t.id WHERE t.status = 'done' GROUP BY 1 ORDER BY 1;"

# ПРОВЕРКА ПРАВИЛЬНОСТИ ДО ИЗМЕРЕНИЯ
$PSQL -t -A -c "$Q2_ORIG" > /tmp/q2a.txt
$PSQL -t -A -c "$Q2_NEW"  > /tmp/q2b.txt
if diff -q /tmp/q2a.txt /tmp/q2b.txt >/dev/null; then
  echo "Q2 correctness: IDENTICAL ($(wc -l < /tmp/q2a.txt) строк)"
else
  echo "Q2 MISMATCH"; diff /tmp/q2a.txt /tmp/q2b.txt | head -n 10; exit 1
fi

IDX=$($PSQL -t -A -c "SELECT COALESCE(pg_relation_size(to_regclass('app.task_comments_task_idx')),0);")

# прогрев
$PSQL -t -A -c "EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) $Q2_NEW" > /dev/null
for run in 1 2 3 4 5; do
  plan=$($PSQL -t -A -c "EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) $Q2_NEW")
  echo "$plan" > "evidence/lab3/Q2_rewrite_with_idx_run${run}.json"
  ms=$(echo "$plan" | grep -o '"Execution Time": [0-9.]*' | head -1 | awk '{print $3}')
  echo "Q2_rewrite_with_idx,variant_11,status=done,35,${run},${ms},,,${IDX}" >> "$OUT"
  echo "  Q2_rewrite_with_idx run${run}: ${ms} ms"
done

echo "=== Узлы нового плана ==="
grep -o '"Node Type": "[^"]*"' evidence/lab3/Q2_rewrite_with_idx_run1.json | sort | uniq -c
