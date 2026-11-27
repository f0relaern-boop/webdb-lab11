# Пути доступа для ЛР 3

Документ фиксирует два запроса и предполагаемые индексы,
используемые далее в ЛР 3 (исследование производительности).

## Q1 — список задач проекта с фильтром и устойчивым порядком

Вход:
- `project_id` — обязательный фильтр
- `limit` — целое число в диапазоне 1..100

SQL:
SELECT id, title, status, priority, created_at
FROM app.tasks
WHERE project_id = :pid
ORDER BY created_at DESC, id DESC
LIMIT :limit

Результат: последние задачи проекта. Порядок устойчив
благодаря tie-breaker `id DESC` при совпадении моментов создания.

Индекс:
CREATE INDEX tasks_project_time_idx
ON app.tasks (project_id, created_at DESC, id DESC);

Создан миграцией 003_project_time_index.sql.
Планировщик использует индекс для Index Only Scan:
фильтр по первому столбцу, сортировка по остальным,
отдельный Sort не требуется.

## Q2 — отчёт с соединением и агрегацией

Вход:
- `project_id` — фильтр по проекту
- (опционально) диапазон дат для среза

SQL:
SELECT
    date_trunc('day', t.created_at AT TIME ZONE 'UTC') AS day,
    count(DISTINCT t.id) AS tasks,
    count(c.id) AS comments
FROM app.tasks t
LEFT JOIN app.task_comments c ON c.task_id = t.id
WHERE t.project_id = :pid
GROUP BY 1
ORDER BY 1

Результат: по дням — число задач и число комментариев.

Особенности:
- `count(DISTINCT t.id)` обязателен: JOIN с комментариями
  умножает строки задач, обычный count(*) завысил бы их число.
- `count(c.id)` корректно даёт 0 для задач без комментариев
  благодаря LEFT JOIN.

Кандидат в индексы для ЛР 3 (создаётся только если измерение
покажет выигрыш):
CREATE INDEX task_comments_task_id_idx ON app.task_comments (task_id);

Поддержка FK не автоматическая, индекс на внешнем ключе
ускоряет JOIN и каскадные удаления.

## Связь с схемой

Оба запроса используют таблицы `app.tasks` и `app.task_comments`,
ограничения `tasks_project_id_fkey` и `task_comments_task_id_fkey`,
момент `created_at` типа `timestamptz`. Права на чтение:
роль `web_app` (SELECT на обе таблицы).
