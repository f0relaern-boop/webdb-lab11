# Проверки контракта ЛР 2 — вариант 11 (управление проектами и задачами)

Дата выполнения: 2026-11-28.
Фикстуры: db/seeds/001_fixtures.sql (3 пользователя, 2 проекта, 10 задач,
6 комментариев, 1 запись истории; 5 составных объектов — задачи 1, 2, 3, 4, 5).
Базовый адрес: http://127.0.0.1:8080

## Восемь проверок API

| ID | Запрос | HTTP | Тело / проверяемое поле | Проверка в БД | Итог |
|----|--------|------|--------------------------|----------------|------|
| C-01 | GET /health/db | 200 | status=ok, database=available | — | PASS |
| C-02 | GET /projects/1/tasks | 200 | tasks[].id = [6,5,4,3,2,1] | SELECT id ... ORDER BY created_at DESC, id DESC — совпадает | PASS |
| C-03 | GET /projects/1/tasks?status=done&assignee_id=2 | 200 | tasks=[] | тот же SELECT + фильтры → 0 строк | PASS |
| C-04 | GET /tasks/9999 | 404 | error=task_not_found | SELECT count(*) WHERE id=9999 → 0 | PASS |
| C-05 | POST /projects/1/tasks {"title":"Составная задача","comments":["первый","второй"]} | 201 | task_id=11, comments=2 | count(tasks) 10→11; count(task_comments) 6→8 | PASS |
| C-06 | POST /projects/1/tasks {"title":"Плохой приоритет","priority":9} | 422 | error=priority_out_of_range | count(tasks)=11 без изменений | PASS |
| C-07a | GET /projects/1/tasks?limit=0 | 422 | error=limit_out_of_range | — | PASS |
| C-07b | GET /projects/1/tasks?sort=random | 422 | error=unknown_sort | — | PASS |
| C-08 | POST /projects/1/tasks {"title":"Откат","comments":["валидный",""]} | 422 | error=comment_body_empty, sqlstate=23514 | см. ниже | PASS |

## Доказательство отката (C-08)

Ошибка возникает в БД на второй дочерней строке (CHECK length(body) > 0),
когда задача и первый комментарий уже вставлены внутри транзакции.
Содержимое комментариев в PHP намеренно не валидируется заранее.

| Момент | count(tasks) | count(task_comments) |
|--------|--------------|----------------------|
| До запроса | 11 | 8 |
| После ответа 422 | 11 | 8 |

Запросы следов, выполненные в прогоне C-08 (вернули 0 строк):
SELECT id FROM app.tasks WHERE title='Откат';            -> 0 строк
SELECT id FROM app.task_comments WHERE body='валидный';  -> 0 строк

Задача и успешно вставленный первый комментарий откатились целиком (ROLLBACK).

## Составной объект (GET /tasks/1)

Задача читается по PK, комментарии — одним SELECT по task_id
(ORDER BY created_at, id). Два запроса независимо от числа комментариев — нет N+1.

## Разделение ролей

| Действие | Роль | Результат |
|----------|------|-----------|
| CREATE TABLE app.evil | web_app | ERROR: permission denied for schema app |
| ALTER TABLE app.tasks | web_app | ERROR: must be owner of table tasks |
| SELECT count(*) FROM app.tasks | web_app | 10 (чтение разрешено) |
| SELECT count(*) FROM app.tasks | lab_owner | 10 (владелец видит объекты) |

Приложение может читать и изменять данные, но не структуру схемы.

## Сохранность данных после перезапуска

| Момент | count(tasks) | count(task_comments) |
|--------|--------------|----------------------|
| До docker compose down | 10 | 6 |
| После docker compose up -d | 10 | 6 |

diff /tmp/before.json /tmp/after.json -> пустой вывод (IDENTICAL).
Данные хранятся в именованном томе pgdata и переживают остановку контейнеров.

## Чистое развёртывание

Команды запуска отдельной копии на портах 18080/55442:
WEB_PORT=18080 DB_PORT=55442 docker compose -p webdb-check up -d --build
WEB_PORT=18080 DB_PORT=55442 docker compose -p webdb-check run --rm migrate
WEB_PORT=18080 DB_PORT=55442 docker compose -p webdb-check exec -T db psql -v ON_ERROR_STOP=1 -U lab_admin -d webdb < db/seeds/001_fixtures.sql

Результат: миграции применены, фикстуры вставлены, /health/db на 18080 отвечает 200.
Проект разворачивается с нуля по README без знания локальных путей автора.
Остановка: docker compose -p webdb-check down (основной проект не затронут).

## Версии образов

| Образ | IMAGE ID | Размер | Создан |
|-------|----------|--------|--------|
| postgres:18 | c69930380214 | 670MB | 4 days ago |
| webdb-student-web:latest | aeccda831fbb | 744MB | 2 days ago |

Данные актуальны на момент выполнения ЛР 2 (2026-11-28).
Конфигурация без секретов: .env.example коммитится, .env исключён из Git через .gitignore.

## Дополнение к протоколу (задания 2.1, 2.2, 2.5, 2.6)

Фактические значения сняты воспроизводимым скриптом tests/checks_lab2.sh:
- evidence/lab2/checks.md — 25 проверок: восемь обязательных (C-01…C-08) и дополнительные
  C-04b (404 на несуществующий проект), C-05b/c и C-06b (сверка с БД),
  C-08a–C-08e (откат заголовка и дочерних строк), C-08f–C-08i (корректная операция
  после ошибки и работоспособность подключения), C-09 (подмена author_id отклонена).
- evidence/lab2/protocol.md — версия PostgreSQL, SHOW data_directory, роли,
  повторный запуск миграций, история app.schema_migrations, владельцы индексов,
  отказ CREATE TABLE и ALTER TABLE для web_app, версии и digest образов.
- evidence/lab2/clean_deploy.md — развёртывание с нуля в проекте webdb-check
  на портах 18080/55442, остановлен только тестовый проект.

Изменения относительно первой версии lab2:
- контекст пользователя задаётся сервером (APP_USER_ID), author_id из тела отклоняется с 422;
- предметный SQL вынесен в src/tasks.php, limit передаётся параметром;
- список выполняет один SQL-запрос, проверка существования проекта — только при пустом ответе;
- правила контракта и команды запуска закреплены в README.md;
- индекс task_comments_task_idx оформлен миграцией 005 и принадлежит lab_owner.

Примечание к чистому развёртыванию: имя проекта Compose определяет имена томов.
Первая попытка на проекте webdb-check подключила том, оставшийся с ноября,
поэтому миграции 001-004 показали Already applied. Итоговая проверка выполнена
на проекте webdb-clean с новыми пустыми томами: применены все пять миграций,
фикстуры загружены, /health/db ответил 200, набор из 25 проверок пройден
(evidence/lab2/checks_clean_deploy.md). Остановлен только тестовый проект,
основной том webdb-student_pgdata не затронут.

## Согласование состояний между прогонами

Разделы выше описывают прогон 2026-11-28 на исходных фикстурах (10 задач, 6 комментариев).
Раздел «Сохранность данных после перезапуска» снят до C-05, поэтому там 10/6;
C-05 создаёт задачу 11 и два комментария (11/8), C-08 выполняется при 11/8.
Итоговый воспроизводимый прогон 2026-12-02 (tests/checks_lab2.sh) каждый раз начинает
с пересоздания фикстур 10/6 и завершается при 12/10: C-05 → 11/8, C-08f → 12/10.
Фактические значения текущего прогона — evidence/lab2/checks.md.

## ЛР 4 — доступ и критическая операция
Все предметные маршруты требуют Authorization: Bearer <token> (LAB_USER_TOKEN id=1 user,
LAB_OTHER_TOKEN id=2 user, LAB_MANAGER_TOKEN id=3 manager). Без токена / неверный токен -> 401.
Действительные токены не публикуются в отчёте, Git и журналах.
Права: user — задачи, где assignee=я или owner проекта=я; manager — любые.
Несуществующий объект -> 404; существующий чужой -> 403 (правило закреплено).
Поля owner_id/assignee_id/changed_by/author_id в теле запрещены -> 422 field_not_allowed.
PATCH /tasks/{id}: тело {"status": todo|in_progress|done|cancelled, "version": int>=1}.
Успех -> 200 {version+1, from_status, to_status}; устаревшая версия -> 409 version_conflict;
переход в тот же статус -> 422 same_status_transition (CHECK, полный откат).
Изоляция READ COMMITTED; lock_timeout='3s', statement_timeout='5s'; после тайм-аута ROLLBACK.
Конкуренция синхронизирована пошагово (сентинел), случайные задержки не используются.
