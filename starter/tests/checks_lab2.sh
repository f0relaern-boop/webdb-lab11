#!/usr/bin/env bash
set -euo pipefail
BASE="${1:-http://127.0.0.1:8080}"
PSQL="docker compose exec -T db psql -q -X -At -U lab_admin -d webdb"
OUT="evidence/lab2"; mkdir -p "$OUT"; FAILED=0
q() { $PSQL -c "$1"; }
call() {
  if [[ -n "${3:-}" ]]; then
    curl -sS -o "$OUT/body.json" -w '%{http_code}' -X "$1" -H 'Content-Type: application/json' -d "$3" "$BASE$2"
  else
    curl -sS -o "$OUT/body.json" -w '%{http_code}' -X "$1" "$BASE$2"
  fi
}
check() {
  local r="PASS"; [[ "$3" == "$4" ]] || { r="FAIL"; FAILED=1; }
  printf '| %s | %s | %s | %s | %s |\n' "$1" "$2" "$3" "$4" "$r" >> "$OUT/checks.md"
  printf '%s %s\n' "$r" "$1"
}
docker compose exec -T db psql -v ON_ERROR_STOP=1 -U lab_admin -d webdb < db/seeds/001_fixtures.sql >/dev/null
{
  echo "# Проверки API ЛР 2 (фактические результаты)"; echo
  echo "Фикстуры пересозданы перед прогоном: 3 пользователя, 2 проекта, 10 задач, 6 комментариев, 1 запись истории."; echo
  echo "| ID | Действие | Ожидание | Факт | Итог |"
  echo "|---|---|---|---|---|"
} > "$OUT/checks.md"
check C-01 "GET /health/db" 200 "$(call GET /health/db)"
call GET '/projects/1/tasks' >/dev/null
IDS=$(grep -o '"id":[0-9]*' "$OUT/body.json" | cut -d: -f2 | tr '\n' ' ' | sed 's/ $//')
check C-02 "порядок id списка" "6 5 4 3 2 1" "$IDS"
call GET '/projects/1/tasks?status=done&assignee_id=2' >/dev/null
check C-03 "фильтр без результатов" '"tasks":[]' "$(grep -o '"tasks":\[\]' "$OUT/body.json" || echo none)"
check C-04 "GET /tasks/9999" 404 "$(call GET /tasks/9999)"
check C-04b "GET /projects/999/tasks" 404 "$(call GET /projects/999/tasks)"
T0=$(q "SELECT count(*) FROM app.tasks"); C0=$(q "SELECT count(*) FROM app.task_comments")
check C-05 "POST составной задачи" 201 "$(call POST /projects/1/tasks '{"title":"Составная задача","comments":["первый","второй"]}')"
check C-05b "задач стало" "$((T0+1))" "$(q 'SELECT count(*) FROM app.tasks')"
check C-05c "комментариев стало" "$((C0+2))" "$(q 'SELECT count(*) FROM app.task_comments')"
T1=$(q "SELECT count(*) FROM app.tasks"); C1=$(q "SELECT count(*) FROM app.task_comments")
check C-06 "POST priority=9" 422 "$(call POST /projects/1/tasks '{"title":"Плохой приоритет","priority":9}')"
check C-06b "задачи не изменились" "$T1" "$(q 'SELECT count(*) FROM app.tasks')"
check C-07a "GET limit=0" 422 "$(call GET '/projects/1/tasks?limit=0')"
check C-07b "GET sort=random" 422 "$(call GET '/projects/1/tasks?sort=random')"
check C-08 "POST откат дочерней строки" 422 "$(call POST /projects/1/tasks '{"title":"Откат","comments":["валидный",""]}')"
check C-08a "sqlstate" 23514 "$(grep -o '"sqlstate":"[0-9A-Z]*"' "$OUT/body.json" | cut -d'"' -f4)"
check C-08b "задачи откатились" "$T1" "$(q 'SELECT count(*) FROM app.tasks')"
check C-08c "комментарии откатились" "$C1" "$(q 'SELECT count(*) FROM app.task_comments')"
check C-08d "следов задачи нет" 0 "$(q "SELECT count(*) FROM app.tasks WHERE title='Откат'")"
check C-08e "следов комментария нет" 0 "$(q "SELECT count(*) FROM app.task_comments WHERE body='валидный'")"
check C-08f "корректный запрос после ошибки" 201 "$(call POST /projects/1/tasks '{"title":"После отката","comments":["валидный","тоже валидный"]}')"
check C-08g "подключение работоспособно" 200 "$(call GET /health/db)"
check C-08h "задач стало" "$((T1+1))" "$(q 'SELECT count(*) FROM app.tasks')"
check C-08i "комментариев стало" "$((C1+2))" "$(q 'SELECT count(*) FROM app.task_comments')"
C2=$(q "SELECT count(*) FROM app.task_comments")
check C-09 "POST подмена author_id=3" 422 "$(call POST /tasks/1/comments '{"body":"подмена","author_id":3}')"
check C-09b "комментарии не изменились" "$C2" "$(q 'SELECT count(*) FROM app.task_comments')"
check C-09c "чужая строка не создана" 0 "$(q "SELECT count(*) FROM app.task_comments WHERE body='подмена' AND author_id=3")"
{
  echo "# Протокол развёртывания ЛР 2"; echo
  echo "## Версия PostgreSQL"; echo '```'; q "SELECT version()"; echo '```'; echo
  echo "## Каталог данных"; echo '```'; q "SHOW data_directory"; echo '```'; echo
  echo "## Роли"; echo '```'; q "SELECT rolname, rolsuper, rolcreatedb, rolcreaterole FROM pg_roles WHERE rolname IN ('lab_admin','lab_owner','web_app') ORDER BY 1"; echo '```'; echo
  echo "## Повторный запуск миграций"; echo '```'; docker compose --progress plain run --rm migrate 2>&1; echo '```'; echo
  echo "## История миграций"; echo '```'; q "SELECT version, applied_at FROM app.schema_migrations ORDER BY version"; echo '```'; echo
  echo "## Владельцы индексов app"; echo '```'; q "SELECT c.relname, pg_get_userbyid(c.relowner) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='app' AND c.relkind='i' ORDER BY 1"; echo '```'; echo
  echo "## Отказ DDL для web_app"; echo '```'
  docker compose exec -T db psql -U web_app -d webdb -c "CREATE TABLE app.evil(id int)" 2>&1 || true
  docker compose exec -T db psql -U web_app -d webdb -c "ALTER TABLE app.tasks ADD COLUMN x int" 2>&1 || true
  docker compose exec -T db psql -U web_app -d webdb -c "SELECT count(*) FROM app.tasks" 2>&1 || true
  echo '```'; echo
  echo "## Образы"; echo '```'; docker compose images || true
  docker image inspect postgres:18 --format '{{.Id}} {{index .RepoDigests 0}}' || true; echo '```'
} > "$OUT/protocol.md"
echo; echo "Результаты: $OUT/checks.md"; echo "Протокол: $OUT/protocol.md"
[[ "$FAILED" == 0 ]] && echo "ВСЕ ПРОВЕРКИ ПРОЙДЕНЫ" || { echo "ЕСТЬ FAIL"; exit 1; }
