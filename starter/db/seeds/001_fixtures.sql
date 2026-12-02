-- Фикстуры ЛР 2. Вариант 11: управление проектами и задачами.
-- Идемпотентно: очистка + детерминированная вставка с явными id.
-- Состав: 2 user + 1 manager; 10 задач (справочник); 5 составных объектов
-- (задачи 1-5 с комментариями); граничные priority 1 и 5; задачи без assignee;
-- задачи 4 и 5 с одинаковым created_at (проверка tie-breaker по id).

BEGIN;

TRUNCATE app.task_history, app.task_comments, app.tasks, app.projects, app.users
  RESTART IDENTITY CASCADE;

-- id 1 и 2 — user, id 3 — manager (совпадает с токенами ЛР 4)
INSERT INTO app.users (id, name, role) OVERRIDING SYSTEM VALUE VALUES
  (1, 'Alice',   'user'),
  (2, 'Bob',     'user'),
  (3, 'Manager', 'manager');

INSERT INTO app.projects (id, owner_id, name, created_at) OVERRIDING SYSTEM VALUE VALUES
  (1, 3, 'Alpha', '2026-01-01 10:00:00+00'),
  (2, 3, 'Beta',  '2026-01-01 11:00:00+00');

-- id 1..6 -> проект 1, id 7..10 -> проект 2
-- ВНИМАНИЕ: задачи 4 и 5 имеют одинаковый created_at (10:04).
-- Порядок Q1 остаётся [6,5,4,3,2,1] за счёт tie-breaker id DESC.
INSERT INTO app.tasks (id, project_id, title, status, priority, assignee_id, created_at)
OVERRIDING SYSTEM VALUE VALUES
  (1,  1, 'Задача 1',  'in_progress', 2, 2,    '2026-01-02 10:01:00+00'),
  (2,  1, 'Задача 2',  'done',        3, NULL, '2026-01-02 10:02:00+00'),
  (3,  1, 'Задача 3',  'cancelled',   4, 1,    '2026-01-02 10:03:00+00'),
  (4,  1, 'Задача 4',  'todo',        5, 2,    '2026-01-02 10:04:00+00'),
  (5,  1, 'Задача 5',  'in_progress', 1, NULL, '2026-01-02 10:04:00+00'),
  (6,  1, 'Задача 6',  'done',        2, 1,    '2026-01-02 10:06:00+00'),
  (7,  2, 'Задача 7',  'cancelled',   3, 2,    '2026-01-02 10:07:00+00'),
  (8,  2, 'Задача 8',  'todo',        4, NULL, '2026-01-02 10:08:00+00'),
  (9,  2, 'Задача 9',  'in_progress', 5, 1,    '2026-01-02 10:09:00+00'),
  (10, 2, 'Задача 10', 'done',        1, 2,    '2026-01-02 10:10:00+00');

-- 5 составных объектов: задачи 1, 2, 3, 4, 5 имеют комментарии (всего 6)
INSERT INTO app.task_comments (id, task_id, author_id, body, created_at)
OVERRIDING SYSTEM VALUE VALUES
  (1, 1, 1, 'Первый комментарий к задаче 1', '2026-01-03 09:00:00+00'),
  (2, 1, 2, 'Ответ на первый комментарий',   '2026-01-03 09:05:00+00'),
  (3, 3, 1, 'Обсуждение задачи 3',           '2026-01-03 09:10:00+00'),
  (4, 2, 2, 'Замечание к задаче 2',          '2026-01-03 09:15:00+00'),
  (5, 4, 1, 'Уточнение по задаче 4',         '2026-01-03 09:20:00+00'),
  (6, 5, 3, 'Комментарий менеджера к 5',     '2026-01-03 09:25:00+00');

-- один переход у задачи 1: блокирует DELETE (инвариант I-5)
INSERT INTO app.task_history (id, task_id, from_status, to_status, changed_by, changed_at)
OVERRIDING SYSTEM VALUE VALUES
  (1, 1, 'todo', 'in_progress', 3, '2026-01-03 10:00:00+00');

-- OVERRIDING SYSTEM VALUE не двигает identity-последовательность
SELECT setval(pg_get_serial_sequence('app.users','id'),         (SELECT max(id) FROM app.users));
SELECT setval(pg_get_serial_sequence('app.projects','id'),      (SELECT max(id) FROM app.projects));
SELECT setval(pg_get_serial_sequence('app.tasks','id'),         (SELECT max(id) FROM app.tasks));
SELECT setval(pg_get_serial_sequence('app.task_comments','id'), (SELECT max(id) FROM app.task_comments));
SELECT setval(pg_get_serial_sequence('app.task_history','id'),  (SELECT max(id) FROM app.task_history));

UPDATE app.tasks SET description = 'Описание задачи 1' WHERE id = 1;
COMMIT;
