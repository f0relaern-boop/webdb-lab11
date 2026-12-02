#!/usr/bin/env bash
set -euo pipefail
PSQL="docker compose exec -T db psql -q -X -At -U lab_admin -d webdb"
OUT="evidence/lab2"; mkdir -p "$OUT"
q() { $PSQL -c "$1"; }
snap() { q "SELECT json_agg(t ORDER BY t.id) FROM app.tasks t"; }

docker compose exec -T db psql -v ON_ERROR_STOP=1 -U lab_admin -d webdb < db/seeds/001_fixtures.sql >/dev/null
BT=$(q "SELECT count(*) FROM app.tasks"); BC=$(q "SELECT count(*) FROM app.task_comments")
snap > "$OUT/before.json"

docker compose down
docker compose up -d
for i in $(seq 1 30); do
  docker compose exec -T db pg_isready -q -h 127.0.0.1 -U lab_admin -d webdb 2>/dev/null && break
  sleep 2
done

AT=$(q "SELECT count(*) FROM app.tasks"); AC=$(q "SELECT count(*) FROM app.task_comments")
snap > "$OUT/after.json"
if diff -q "$OUT/before.json" "$OUT/after.json" >/dev/null; then D="IDENTICAL"; else D="DIFFERENT"; fi
H=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/health/db)

{
  echo "# Сохранность данных после перезапуска (задание 2.6)"
  echo "Дата: $(date -Is)"
  echo "Том pgdata именованный, down без -v."
  echo
  echo "| Момент | count(tasks) | count(task_comments) |"
  echo "|---|---|---|"
  echo "| До docker compose down | $BT | $BC |"
  echo "| После docker compose up -d | $AT | $AC |"
  echo
  echo "diff снимка app.tasks до и после: $D"
  echo "GET /health/db после перезапуска: HTTP $H"
} > "$OUT/restart.md"
cat "$OUT/restart.md"
[[ "$D" == "IDENTICAL" && "$BT" == "$AT" && "$BC" == "$AC" && "$H" == "200" ]] \
  && echo "PASS сохранность данных" || { echo "FAIL"; exit 1; }
