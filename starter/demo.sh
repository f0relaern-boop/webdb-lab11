#!/usr/bin/env bash
set -euo pipefail

echo "=== ПОДГОТОВКА ==="
docker compose up -d
sleep 4
curl -s -o /dev/null -w 'health/db HTTP %{http_code}\n' http://127.0.0.1:8080/health/db
docker compose exec -T db psql -q -v ON_ERROR_STOP=1 -U lab_admin -d webdb < db/seeds/001_fixtures.sql
docker compose exec -T db psql -U lab_admin -d webdb -c "SELECT (SELECT count(*) FROM app.users) AS users, (SELECT count(*) FROM app.projects) AS projects, (SELECT count(*) FROM app.tasks) AS tasks, (SELECT count(*) FROM app.task_comments) AS comments;"

echo
echo "=== 2.1. ОКРУЖЕНИЕ И РОЛИ ==="
docker compose exec -T db psql -U lab_admin -d webdb -c "SELECT version();"
docker compose exec -T db psql -U lab_admin -d webdb -t -c "SHOW data_directory;"
docker compose exec -T db psql -U lab_admin -d webdb -c "SELECT rolname, rolsuper, rolcreatedb, rolcreaterole FROM pg_roles WHERE rolname IN ('lab_admin','lab_owner','web_app') ORDER BY 1;"
docker compose exec -T db psql -U web_app -d webdb -c "CREATE TABLE app.evil(id int);"
docker compose exec -T db psql -U web_app -d webdb -c "ALTER TABLE app.tasks ADD COLUMN hacked text;"
docker compose exec -T db psql -U web_app -d webdb -c "SELECT count(*) FROM app.tasks;"

echo
echo "=== 2.2. МИГРАЦИИ И ФИКСТУРЫ ==="
docker compose run --rm migrate
docker compose exec -T db psql -U lab_admin -d webdb -c "SELECT version, applied_at FROM app.schema_migrations ORDER BY version;"
docker compose exec -T db psql -U lab_admin -d webdb -c "SELECT id, created_at, assignee_id, priority FROM app.tasks WHERE project_id=1 ORDER BY created_at DESC, id DESC;"

echo
echo "=== 2.3. СПИСОК, СОСТАВНОЙ ОБЪЕКТ, СОЗДАНИЕ ==="
curl -s 'http://127.0.0.1:8080/projects/1/tasks' | head -c 300; echo
curl -s -w ' [%{http_code}]\n' 'http://127.0.0.1:8080/projects/1/tasks?status=done&assignee_id=2'
curl -s -w ' [%{http_code}]\n' 'http://127.0.0.1:8080/tasks/1'
curl -s -w ' [%{http_code}]\n' -X POST 'http://127.0.0.1:8080/projects/1/tasks' -H 'Content-Type: application/json' -d '{"title":"Демо","comments":["к1","к2"]}'

echo
echo "=== 2.4. ПАРАМЕТРИЗОВАННЫЙ SQL ==="
wc -l src/tasks.php
grep -nE 'prepare|bindValue|sortMap|ctype_digit|error_log|beginTransaction|rollBack' public/index.php src/tasks.php | head -15

echo
echo "=== 2.5. ТРАНЗАКЦИЯ И ПОЛНЫЙ ОТКАТ ==="
docker compose exec -T db psql -U lab_admin -d webdb -c "SELECT (SELECT count(*) FROM app.tasks) AS tasks, (SELECT count(*) FROM app.task_comments) AS comments;"
curl -s -w ' [%{http_code}]\n' -X POST 'http://127.0.0.1:8080/projects/1/tasks' -H 'Content-Type: application/json' -d '{"title":"Откат","comments":["валидный",""]}'
docker compose exec -T db psql -U lab_admin -d webdb -c "SELECT (SELECT count(*) FROM app.tasks) AS tasks, (SELECT count(*) FROM app.task_comments) AS comments, (SELECT count(*) FROM app.tasks WHERE title='Откат') AS trace_task, (SELECT count(*) FROM app.task_comments WHERE body='валидный') AS trace_comment;"
curl -s -w ' [%{http_code}]\n' -X POST 'http://127.0.0.1:8080/projects/1/tasks' -H 'Content-Type: application/json' -d '{"title":"После отката","comments":["ок"]}'

echo
echo "=== 2.6. ПРОВЕРКИ И СОХРАННОСТЬ ==="
curl -s -w ' [%{http_code}]\n' 'http://127.0.0.1:8080/tasks/9999'
curl -s -w ' [%{http_code}]\n' -X POST 'http://127.0.0.1:8080/projects/1/tasks' -H 'Content-Type: application/json' -d '{"title":"Плохой","priority":9}'
curl -s -w ' [%{http_code}]\n' 'http://127.0.0.1:8080/projects/1/tasks?limit=0'
bash tests/checks_lab2.sh
git rev-parse HEAD lab2
git ls-remote origin refs/tags/lab2
