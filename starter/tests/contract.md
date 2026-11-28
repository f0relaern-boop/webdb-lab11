# Проверки контракта ЛР 2 — вариант 11 (управление проектами и задачами)

Дата выполнения: 2026-11-28. Фикстуры: db/seeds/001_fixtures.sql
(3 пользователя, 2 проекта, 10 задач, 3 комментария, 1 запись истории).
Базовый адрес: http://127.0.0.1:8080

| ID | Запрос | HTTP факт | Тело / проверяемое поле | Проверка в БД | Итог |
|----|--------|-----------|--------------------------|----------------|------|
| C-01 | GET /health/db | 200 | status=ok, database=available | — | PASS |
| C-02 | GET /projects/1/tasks | 200 | tasks[].id = [6,5,4,3,2,1] | SELECT id FROM app.tasks WHERE project_id=1 ORDER BY created_at DESC, id DESC — совпадает | PASS |
| C-03 | GET /projects/1/tasks?status=done&assignee_id=2 | 200 | tasks=[] | тот же SELECT + AND status='done' AND assignee_id=2 → 0 строк | PASS |
| C-04 | GET /tasks/9999 | 404 | error=task_not_found | SELECT count(*) WHERE id=9999 → 0 | PASS |
| C-05 | POST /projects/1/tasks {"title":"Составная задача","comments":["первый комментарий","второй комментарий"]} | 201 | task_id=11, comments=2 | count(tasks) 10→11; count(task_comments) 3→5, оба с task_id=11 | PASS |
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
| До запроса | 11 | 5 |
| После ответа 422 | 11 | 5 |

SELECT id FROM app.tasks WHERE title='Откат';             → 0 строк
SELECT id FROM app.task_comments WHERE body='валидный';   → 0 строк

Задача и успешно вставленный первый комментарий откатились целиком (ROLLBACK).

## Составной объект (GET /tasks/1)

Задача читается по PK, комментарии — одним SELECT по task_id
(ORDER BY created_at, id). Два запроса независимо от числа комментариев — нет N+1.
