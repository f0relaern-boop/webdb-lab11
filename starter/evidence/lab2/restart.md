# Сохранность данных после перезапуска (задание 2.6)
Дата: 2026-12-02T23:17:53+04:00
Том pgdata именованный, down без -v.

| Момент | count(tasks) | count(task_comments) |
|---|---|---|
| До docker compose down | 10 | 6 |
| После docker compose up -d | 10 | 6 |

diff снимка app.tasks до и после: IDENTICAL
GET /health/db после перезапуска: HTTP 200
