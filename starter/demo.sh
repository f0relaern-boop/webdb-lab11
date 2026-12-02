#!/usr/bin/env bash
set -euo pipefail
[[ -f compose.yaml && -d db/migrations ]] || { echo "Запусти из каталога starter"; exit 1; }
BASE="http://127.0.0.1:8080"
MODE="${1:-full}"

section() { echo; echo "===== $1 ====="; }
run() { echo; echo "\$ $1"; eval "$1" 2>&1 | sed 's/^/    /'; }

if [[ "$MODE" == "clean" ]]; then
  section "ЧИСТОЕ РАЗВЁРТЫВАНИЕ — webdb-clean, порты 18080/55442"
  export WEB_PORT=18080 DB_PORT=55442
  run "docker compose -p webdb-clean up -d --build"
  run "docker compose -p webdb-clean run --rm migrate"
  run "docker compose -p webdb-clean exec -T db psql -q -v ON_ERROR_STOP=1 -U lab_admin -d webdb < db/seeds/001_fixtures.sql"
  sleep 5
  run "curl -s -w ' [%{http_code}]\n' http://127.0.0.1:18080/health/db"
  run "COMPOSE_PROJECT_NAME=webdb-clean bash tests/checks_lab2.sh http://127.0.0.1:18080"
  run "docker compose -p webdb-clean down"
  unset WEB_PORT DB_PORT
  exit 0
fi

section "ПОДГОТОВКА"
run "docker compose up -d"
sleep 4
run "curl -s -o /dev/null -w 'health/db HTTP %{http_code}\n' $BASE/health/db"
run "docker compose exec -T db psql -q -v ON_ERROR_STOP=1 -U lab_admin -d webdb < db/seeds/001_fixtures.sql"
run "docker compose exec -T db psql -U lab_admin -d webdb -c \"SELECT (SELECT count(*) FROM app.users) AS users, (SELECT count(*) FROM app.projects) AS projects, (SELECT count(*) FROM app.tasks) AS tasks, (SELECT count(*) FROM app.task_comments) AS comments;\""

section "2.1. ОКРУЖЕНИЕ И РОЛИ"
run "docker compose exec -T db psql -U lab_admin -d webdb -c \"SELECT version();\""
run "docker compose exec -T db psql -U lab_admin -d webdb -t -c \"SHOW data_directory;\""
run "docker compose exec -T db psql -U lab_admin -d webdb -c \"SELECT rolname, rolsuper, rolcreatedb, rolcreaterole FROM pg_roles WHERE rolname IN ('lab_admin','lab_owner','web_app') ORDER BY 1;\""
run "docker compose exec -T db psql -U web_app -d webdb -c \"CREATE TABLE app.evil(id int);\""
run "docker compose exec -T db psql -U web_app -d webdb -c \"ALTER TABLE app.tasks ADD COLUMN hacked text;\""
run "docker compose exec -T db psql -U web_app -d webdb -c \"SELECT count(*) FROM app.tasks;\""

section "2.2. МИГРАЦИИ И ФИКСТУРЫ"
run "docker compose run --rm migrate"
run "docker compose exec -T db psql -U lab_admin -d webdb -c \"SELECT version, applied_at FROM app.schema_migrations ORDER BY version;\""
run "docker compose exec -T db psql -U lab_admin -d webdb -c \"SELECT id, created_at, assignee_id, priority FROM app.tasks WHERE project_id=1 ORDER BY created_at DESC, id DESC;\""

section "2.3. СПИСОК, СОСТАВНОЙ ОБЪЕКТ, СОЗДАНИЕ"
run "curl -s \"$BASE/projects/1/tasks\" | head -c 300; echo"
run "curl -s -w ' [%{http_code}]\n' \"$BASE/projects/1/tasks?status=done&assignee_id=2\""
run "curl -s -w ' [%{http_code}]\n' \"$BASE/tasks/1\""
run "curl -s -w ' [%{http_code}]\n' -X POST \"$BASE/projects/1/tasks\" -H 'Content-Type: application/json' -d '{\"title\":\"Демо\",\"comments\":[\"к1\",\"к2\"]}'"

section "2.4. ПАРАМЕТРИЗОВАННЫЙ SQL"
run "wc -l src/tasks.php"
run "grep -nE 'prepare|bindValue|sortMap|ctype_digit|error_log|beginTransaction|rollBack|23514' public/index.php src/tasks.php | head -15"

section "2.5. ТРАНЗАКЦИЯ И ПОЛНЫЙ ОТКАТ"
run "docker compose exec -T db psql -U lab_admin -d webdb -c \"SELECT (SELECT count(*) FROM app.tasks) AS tasks, (SELECT count(*) FROM app.task_comments) AS comments;\""
run "curl -s -w ' [%{http_code}]\n' -X POST \"$BASE/projects/1/tasks\" -H 'Content-Type: application/json' -d '{\"title\":\"Откат\",\"comments\":[\"валидный\",\"\"]}'"
run "docker compose exec -T db psql -U lab_admin -d webdb -c \"SELECT (SELECT count(*) FROM app.tasks) AS tasks, (SELECT count(*) FROM app.task_comments) AS comments, (SELECT count(*) FROM app.tasks WHERE title='Откат') AS trace_task, (SELECT count(*) FROM app.task_comments WHERE body='валидный') AS trace_comment;\""
run "curl -s -w ' [%{http_code}]\n' -X POST \"$BASE/projects/1/tasks\" -H 'Content-Type: application/json' -d '{\"title\":\"После отката\",\"comments\":[\"ок\"]}'"

section "2.6. ПРОВЕРКИ И СОХРАННОСТЬ"
run "curl -s -w ' [%{http_code}]\n' \"$BASE/tasks/9999\""
run "curl -s -w ' [%{http_code}]\n' -X POST \"$BASE/projects/1/tasks\" -H 'Content-Type: application/json' -d '{\"title\":\"Плохой приоритет\",\"priority\":9}'"
run "curl -s -w ' [%{http_code}]\n' \"$BASE/projects/1/tasks?limit=0\""
run "curl -s -w ' [%{http_code}]\n' -X POST \"$BASE/tasks/1/comments\" -H 'Content-Type: application/json' -d '{\"body\":\"подмена\",\"author_id\":3}'"
run "bash tests/checks_lab2.sh"
if [[ "$MODE" != "fast" ]]; then
  run "bash tests/checks_lab2_restart.sh"
fi
run "git rev-parse HEAD lab2"
run "git ls-remote origin refs/tags/lab2"
run "git -C .. check-ignore -v starter/.env starter/evidence/lab2/body.json"
