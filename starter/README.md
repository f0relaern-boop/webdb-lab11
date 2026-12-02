# Вариант 11 — управление проектами и задачами (ЛР 2)

## Среда
Docker Engine, Compose v2, Bash, curl, openssl. Windows — WSL. PostgreSQL 18, PHP 8.4, Apache.

## Запуск
    bash tools/init-env.sh
    docker compose build web
    docker compose up -d
    docker compose run --rm migrate
    docker compose exec -T db psql -v ON_ERROR_STOP=1 -U lab_admin -d webdb < db/seeds/001_fixtures.sql
    curl -i http://127.0.0.1:8080/health/db
    bash tests/smoke.sh
    bash tests/checks_lab2.sh

Все команды выполняются из каталога starter. Неявных ручных действий нет.

## Адреса и роли
API — 127.0.0.1:8080; PostgreSQL с компьютера — 127.0.0.1:55432, из API — db:5432.
lab_admin — первичная настройка, lab_owner — владелец схемы app и миграции, web_app — приложение.

## Окружение
Секреты создаёт tools/init-env.sh в локальном .env, в Git не попадает; образец — .env.example.
APP_USER_ID задаёт серверный контекст пользователя (по умолчанию 1).
Изменение пароля в .env после инициализации тома не меняет пароль существующей роли.

## Миграции
001_schema, 002_task_description, 003_project_time_index, 004_unique_constraints, 005_comments_task_index.
Применённые файлы не изменяются, история хранится в app.schema_migrations.

## Маршруты
| Метод | Путь | Назначение |
|---|---|---|
| GET | /projects/{id}/tasks | фильтры status и assignee_id, sort, limit 1..100 |
| GET | /tasks/{id} | задача и комментарии |
| POST | /projects/{id}/tasks | задача и комментарии одной транзакцией |
| POST | /tasks/{id}/comments | комментарий к задаче |

Сортировки: created_desc (по умолчанию), priority_desc, title_asc; tie-breaker по id.
Вход POST: {"title":"...","status":"todo","priority":3,"assignee_id":2,"comments":["..."]}.
Обязательное поле — title; успех — 201 и {"status":"created","task_id":N,"comments":M}.

## Коды ответов
200 — чтение; 201 — создано; 400 — неверный JSON; 404 — объект или маршрут не найден;
422 — неверные данные или нарушение ограничения БД; 500 — внутренняя ошибка; 503 — БД недоступна.
409 — конфликт бизнес-состояния. В функциональном срезе ЛР 2 таких операций нет;
код закреплён за критическим переходом ЛР 4 (устаревшая ожидаемая версия задачи).
Автор записи задаётся сервером (APP_USER_ID); author_id из тела отклоняется с 422 author_id_not_allowed.
DSN, текст SQL и трассировка клиенту не возвращаются.

## Проверки
tests/checks_lab2.sh — предметные проверки, результат в evidence/lab2/checks.md,
протокол развёртывания — evidence/lab2/protocol.md. tests/contract.md — контракт.

## Чистая копия
    WEB_PORT=18080 DB_PORT=55442 docker compose -p webdb-check up -d --build
    WEB_PORT=18080 DB_PORT=55442 docker compose -p webdb-check run --rm migrate
    WEB_PORT=18080 DB_PORT=55442 docker compose -p webdb-check exec -T db psql -v ON_ERROR_STOP=1 -U lab_admin -d webdb < db/seeds/001_fixtures.sql
    docker compose -p webdb-check down

Имя проекта задаёт имена томов: повторное использование прежнего имени подключит
старый том, и миграции покадут Already applied вместо применения с нуля.
Для проверки установки с нуля брать новое имя проекта, например webdb-clean.
Основной том webdb-student_pgdata не удалять, down -v для основного проекта не использовать.
