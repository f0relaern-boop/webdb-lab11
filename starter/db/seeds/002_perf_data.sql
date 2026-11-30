-- Массовые данные ЛР 3. Вариант 11: управление проектами и задачами.
-- Детерминировано и идемпотентно: очистка + generate_series с явными id.
-- Состав: 200 пользователей (199 user + 1 manager), 100 проектов,
-- 50000 задач (80% в проекте 1), 150000 комментариев (3 на задачу).
-- Пары задач с одинаковым created_at сохраняют проверку tie-breaker.

BEGIN;

TRUNCATE app.task_history, app.task_comments, app.tasks, app.projects, app.users
  RESTART IDENTITY CASCADE;

INSERT INTO app.users (id, name, role) OVERRIDING SYSTEM VALUE
SELECT g,
       CASE WHEN g = 200 THEN 'PerfManager' ELSE 'PerfUser' || lpad(g::text, 3, '0') END,
       CASE WHEN g = 200 THEN 'manager' ELSE 'user' END
FROM generate_series(1, 200) AS g;

INSERT INTO app.projects (id, owner_id, name, created_at) OVERRIDING SYSTEM VALUE
SELECT g, 200, 'PerfProject' || lpad(g::text, 3, '0'),
       timestamptz '2026-01-01 00:00:00+00' + g * interval '1 minute'
FROM generate_series(1, 100) AS g;

-- g % 5 < 4 -> проект 1 (40000 задач), иначе проекты 2..100 (по ~101 задаче)
-- created_at: день + секунда; (g/2) даёт пары с равной датой -> tie-breaker по id
INSERT INTO app.tasks (id, project_id, title, status, priority, assignee_id, created_at)
OVERRIDING SYSTEM VALUE
SELECT g,
       CASE WHEN g % 5 < 4 THEN 1 ELSE 2 + (g % 99) END,
       'PerfTask' || lpad(g::text, 6, '0'),
       CASE WHEN g % 10 < 7 THEN 'done'
            WHEN g % 10 = 7 THEN 'cancelled'
            WHEN g % 10 = 8 THEN 'todo'
            ELSE 'in_progress' END,
       1 + (g % 5),
       CASE WHEN g % 7 = 0 THEN NULL ELSE 1 + (g % 199) END,
       timestamptz '2026-01-01 00:00:00+00'
         + (g % 50) * interval '1 day'
         + ((g / 2) % 86400) * interval '1 second'
FROM generate_series(1, 50000) AS g;

INSERT INTO app.task_comments (id, task_id, author_id, body, created_at)
OVERRIDING SYSTEM VALUE
SELECT (t.id - 1) * 3 + line_no,
       t.id,
       1 + ((t.id + line_no) % 199),
       'PerfComment ' || t.id || '-' || line_no,
       t.created_at + line_no * interval '1 minute'
FROM app.tasks t
CROSS JOIN generate_series(1, 3) AS line_no;

SELECT setval(pg_get_serial_sequence('app.users','id'),         (SELECT max(id) FROM app.users));
SELECT setval(pg_get_serial_sequence('app.projects','id'),      (SELECT max(id) FROM app.projects));
SELECT setval(pg_get_serial_sequence('app.tasks','id'),         (SELECT max(id) FROM app.tasks));
SELECT setval(pg_get_serial_sequence('app.task_comments','id'), (SELECT max(id) FROM app.task_comments));
SELECT setval(pg_get_serial_sequence('app.task_history','id'),  1, false);

COMMIT;

ANALYZE app.users;
ANALYZE app.projects;
ANALYZE app.tasks;
ANALYZE app.task_comments;
