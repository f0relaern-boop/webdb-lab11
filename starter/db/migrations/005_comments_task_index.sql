-- Индекс на FK подтверждён ЛР3: Q3 61.4x, Q2 0.99x.
CREATE INDEX IF NOT EXISTS task_comments_task_idx
  ON app.task_comments (task_id);
