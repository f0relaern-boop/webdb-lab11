#!/usr/bin/env bash
# Демонстрация ЛР 2 - вариант 11 (управление проектами и задачами)
# Запуск: bash tests/demo.sh

cd "$(dirname "$0")/.." || { echo "Не найден каталог starter"; exit 1; }

echo
echo "============================================================"
echo "  ПОДГОТОВКА. Стенд и фикстуры"
echo "============================================================"
docker compose up -d
sleep 3
curl -s -o /dev/null -w 'health/db HTTP %{http_code}\n' http://127.0.0.1:8080/health/db
docker compose exec -T db psql -q -v ON_ERROR_STOP=1 -U lab_admin -d webdb < db/seeds/001_fixtures.sql > /dev/null
docker compose exec -T db psql -U lab_admin -d webdb -c "SELECT (SELECT count(*) FROM app.users) AS users, (SELECT count(*) FROM app.projects) AS projects, (SELECT count(*) FROM app.tasks) AS tasks, (SELECT count(*) FROM app.task_comments) AS comments;"

echo
echo "============================================================"
echo "  ЗАДАНИЕ 2.1. ОКРУЖЕНИЕ И РОЛИ"
echo "============================================================"
echo "-- Версия PostgreSQL"
docker compose exec -T db psql -U lab_admin -d webdb -c "SELECT version();"
echo "-- Каталог данных"
docker compose exec -T db psql -U lab_admin -d webdb -t -c "SHOW data_directory;"
echo "-- Три роли"
docker compose exec -T db psql -U lab_admin -d webdb -c "SELECT rolname, rolsuper, rolcreatedb, rolcreaterole FROM pg_roles WHERE rolname IN ('lab_admin','lab_owner','web_app') ORDER BY 1;"
echo "-- web_app НЕ может создать таблицу"
docker compose exec -T db psql -U web_app -d webdb -c "CREATE TABLE app.evil(id int);"
echo "-- web_app НЕ может ALTER"
docker compose exec -T db psql -U web_app -d webdb -c "ALTER TABLE app.tasks ADD COLUMN hacked text;"
echo "-- web_app МОЖЕТ читать"
docker compose exec -T db psql -U web_app -d webdb -c "SELECT count(*) FROM app.tasks;"

echo
echo "============================================================"
echo "  ЗАДАНИЕ 2.2. МИГРАЦИИ И ФИКСТУРЫ"
echo "============================================================"
echo "-- Повторный запуск миграций (идемпотентность)"
docker compose run --rm migrate
echo "-- История применения"
docker compose exec -T db psql -U lab_admin -d webdb -c "SELECT version, applied_at FROM app.schema_migrations ORDER BY version;"
echo "-- Стабильная сортировка (tie-breaker)"
docker compose exec -T db psql -U lab_admin -d webdb -c "SELECT id, created_at, assignee_id, priority FROM app.tasks WHERE project_id=1 ORDER BY created_at DESC, id DESC;"

echo
echo "============================================================"
echo "  ЗАДАНИЕ 2.3. СПИСОК, СОСТАВНОЙ ОБЪЕКТ, СОЗДАНИЕ"
echo "============================================================"
echo "-- GET список задач проекта 1 (порядок 6,5,4,3,2,1)"
curl -s 'http://127.0.0.1:8080/projects/1/tasks' | head -c 300; echo
echo "-- GET фильтр без результатов"
curl -s -w ' [%{http_code}]\n' 'http://127.0.0.1:8080/projects/1/tasks?status=done&assignee_id=2'
echo "-- GET составной объект (задача + комментарии)"
curl -s -w ' [%{http_code}]\n' 'http://127.0.0.1:8080/tasks/1'
echo "-- POST создание задачи с двумя комментариями"
curl -s -w ' [%{http_code}]\n' -X POST 'http://127.0.0.1:8080/projects/1/tasks' -H 'Content-Type: application/json' -d '{"title":"Демо","comments":["к1","к2"]}'

echo
echo "============================================================"
echo "  ЗАДАНИЕ 2.4. ПАРАМЕТРИЗОВАННЫЙ SQL"
echo "============================================================"
echo "-- Модуль работы с данными"
wc -l src/tasks.php
echo "-- Маркеры безопасности (prepare, bindValue, sortMap, ctype_digit, rollBack)"
grep -nE 'prepare|bindValue|sortMap|ctype_digit|beginTransaction|rollBack' src/tasks.php public/index.php | head -15

echo
echo "============================================================"
echo "  ЗАДАНИЕ 2.5. ТРАНЗАКЦИЯ И ПОЛНЫЙ ОТКАТ"
echo "============================================================"
echo "-- Состояние ДО"
docker compose exec -T db psql -U lab_admin -d webdb -c "SELECT (SELECT count(*) FROM app.tasks) AS tasks, (SELECT count(*) FROM app.task_comments) AS comments;"
echo "-- Отправка: первый коммент валидный, второй пустой"
curl -s -w ' [%{http_code}]\n' -X POST 'http://127.0.0.1:8080/projects/1/tasks' -H 'Content-Type: application/json' -d '{"title":"Откат","comments":["валидный",""]}'
echo "-- Состояние ПОСЛЕ (счётчики те же, следов нет)"
docker compose exec -T db psql -U lab_admin -d webdb -c "SELECT (SELECT count(*) FROM app.tasks) AS tasks, (SELECT count(*) FROM app.task_comments) AS comments, (SELECT count(*) FROM app.tasks WHERE title='Откат') AS trace_task, (SELECT count(*) FROM app.task_comments WHERE body='валидный') AS trace_comment;"
echo "-- Корректный POST после ошибки"
curl -s -w ' [%{http_code}]\n' -X POST 'http://127.0.0.1:8080/projects/1/tasks' -H 'Content-Type: application/json' -d '{"title":"После отката","comments":["ок"]}'

echo
echo "============================================================"
echo "  ЗАДАНИЕ 2.6. ПРОВЕРКИ И СОХРАННОСТЬ"
echo "============================================================"
echo "-- 404 на отсутствующую задачу"
curl -s -w ' [%{http_code}]\n' 'http://127.0.0.1:8080/tasks/9999'
echo "-- 404 на несуществующий проект"
curl -s -w ' [%{http_code}]\n' 'http://127.0.0.1:8080/projects/999/tasks'
echo "-- 422 неверный приоритет"
curl -s -w ' [%{http_code}]\n' -X POST 'http://127.0.0.1:8080/projects/1/tasks' -H 'Content-Type: application/json' -d '{"title":"Плохой","priority":9}'
echo "-- 422 подмена author_id"
curl -s -w ' [%{http_code}]\n' -X POST 'http://127.0.0.1:8080/tasks/1/comments' -H 'Content-Type: application/json' -d '{"body":"подмена","author_id":3}'
echo "-- Полный прогон 25 проверок"
bash tests/checks_lab2.sh
echo "-- Фиксация версии"
git rev-parse HEAD lab2
git ls-remote origin refs/tags/lab2
echo
echo "============================================================"
echo "  ДЕМОНСТРАЦИЯ ЗАВЕРШЕНА"
echo "============================================================"
echo
