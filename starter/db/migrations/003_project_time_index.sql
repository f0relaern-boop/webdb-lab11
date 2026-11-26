CREATE INDEX IF NOT EXISTS tasks_project_time_idx
ON app.tasks (project_id, created_at DESC, id DESC);
