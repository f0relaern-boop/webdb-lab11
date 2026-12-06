#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a
PSQL="docker compose exec -T db psql -X -q -A -t -U lab_admin -d webdb -v ON_ERROR_STOP=1"
BASE="http://127.0.0.1:${WEB_PORT:-8080}"
mkdir -p evidence/lab4
OUT=evidence/lab4/checks.md
: > "$OUT"
$PSQL < db/seeds/001_fixtures.sql >/dev/null

req() {
  local m=$1 u=$2 t=$3 d=${4:-}
  if [ -n "$d" ]; then
    curl -s -o /tmp/l4body -w '%{http_code}' -X "$m" "$BASE$u" -H "Authorization: Bearer $t" -H 'Content-Type: application/json' -d "$d"
  else
    curl -s -o /tmp/l4body -w '%{http_code}' -X "$m" "$BASE$u" -H "Authorization: Bearer $t"
  fi
  echo " $(cat /tmp/l4body)"
}
log() { echo "$1" | tee -a "$OUT"; }
sql() { $PSQL -c "$1"; }

log "== 4.2 ПРОВЕРКИ ДОСТУПА =="
log "A-01 чтение своего (user1, task3): $(req GET /tasks/3 "$LAB_USER_TOKEN")"
log "A-02 изменение своего (user1, task3 cancelled v1 -> done): $(req PATCH /tasks/3 "$LAB_USER_TOKEN" '{"status":"done","version":1}')"
log "A-03 чтение чужого (user1, task1): $(req GET /tasks/1 "$LAB_USER_TOKEN")"
log "A-04 изменение чужого (user1, task1): $(req PATCH /tasks/1 "$LAB_USER_TOKEN" '{"status":"done","version":1}')"
log "A-04b чужая строка не изменена (task1): $(sql "SELECT version||'/'||status FROM app.tasks WHERE id=1")"
log "A-05 без токена: $(curl -s -o /tmp/l4body -w '%{http_code}' "$BASE/tasks/3") $(cat /tmp/l4body)"
log "A-06 подмена owner_id: $(req PATCH /tasks/3 "$LAB_USER_TOKEN" '{"status":"done","version":2,"owner_id":2}')"
log "A-06b подмена assignee_id: $(req PATCH /tasks/3 "$LAB_USER_TOKEN" '{"status":"done","version":2,"assignee_id":2}')"
log "A-06c строка не изменена после подмен (task3): $(sql "SELECT version||'/'||status FROM app.tasks WHERE id=3")"
log "A-07 неверный токен: $(req GET /tasks/3 "wrongtoken123")"
log "A-08 менеджер читает любую (task1): $(req GET /tasks/1 "$LAB_MANAGER_TOKEN")"
log "A-09 второй пользователь видит свои данные (user2, task1): $(req GET /tasks/1 "$LAB_OTHER_TOKEN")"

log "== 4.5 ПОЛНЫЙ ОТКАТ И СЛЕДУЮЩИЙ ЗАПРОС =="
$PSQL < db/seeds/001_fixtures.sql >/dev/null
log "R-00 до: task4=$(sql "SELECT version||'/'||status FROM app.tasks WHERE id=4"), история=$(sql "SELECT count(*) FROM app.task_history")"
log "R-01 тот же статус (user2, task4 todo->todo): $(req PATCH /tasks/4 "$LAB_OTHER_TOKEN" '{"status":"todo","version":1}')"
log "R-01b после отката: task4=$(sql "SELECT version||'/'||status FROM app.tasks WHERE id=4"), история=$(sql "SELECT count(*) FROM app.task_history")"
log "R-02 корректный запрос после ошибки: $(req PATCH /tasks/4 "$LAB_OTHER_TOKEN" '{"status":"in_progress","version":1}')"
log "R-02b после успеха: task4=$(sql "SELECT version||'/'||status FROM app.tasks WHERE id=4"), история=$(sql "SELECT count(*) FROM app.task_history")"
log "R-03 health: $(curl -s -o /tmp/l4body -w '%{http_code}' "$BASE/health/db") $(cat /tmp/l4body)"
log "ГОТОВО: evidence/lab4/checks.md"
