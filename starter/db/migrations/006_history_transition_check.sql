-- ЛР 4: переход истории должен менять статус.
-- Даёт естественную ошибку ПОСЛЕ первого изменения (UPDATE задачи) для проверки полного отката.
ALTER TABLE app.task_history
  ADD CONSTRAINT task_history_transition_check CHECK (from_status <> to_status);
