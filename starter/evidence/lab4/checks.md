== 4.2 ПРОВЕРКИ ДОСТУПА ==
A-01 чтение своего (user1, task3): 200 {"id":3,"project_id":1,"title":"Задача 3","status":"cancelled","priority":4,"assignee_id":1,"attributes":"{}","version":1,"description":null,"created_at":"2026-01-02 10:03:00+00","updated_at":"2026-12-06 15:06:45.086395+00","comments":[{"id":3,"author_id":1,"body":"Обсуждение задачи 3","created_at":"2026-01-03 09:10:00+00"}]}
A-02 изменение своего (user1, task3 cancelled v1 -> done): 200 {"status":"updated","id":3,"version":2,"from_status":"cancelled","to_status":"done"}
A-03 чтение чужого (user1, task1): 403 {"error":"forbidden"}
A-04 изменение чужого (user1, task1): 403 {"error":"forbidden"}
A-04b чужая строка не изменена (task1): 1/in_progress
A-05 без токена: 401 {"error":"authentication_required"}
A-06 подмена owner_id: 422 {"error":"field_not_allowed","field":"owner_id"}
A-06b подмена assignee_id: 422 {"error":"field_not_allowed","field":"assignee_id"}
A-06c строка не изменена после подмен (task3): 2/done
A-07 неверный токен: 401 {"error":"invalid_token"}
A-08 менеджер читает любую (task1): 200 {"id":1,"project_id":1,"title":"Задача 1","status":"in_progress","priority":2,"assignee_id":2,"attributes":"{}","version":1,"description":"Описание задачи 1","created_at":"2026-01-02 10:01:00+00","updated_at":"2026-12-06 15:06:45.0862+00","comments":[{"id":1,"author_id":1,"body":"Первый комментарий к задаче 1","created_at":"2026-01-03 09:00:00+00"},{"id":2,"author_id":2,"body":"Ответ на первый комментарий","created_at":"2026-01-03 09:05:00+00"}]}
A-09 второй пользователь видит свои данные (user2, task1): 200 {"id":1,"project_id":1,"title":"Задача 1","status":"in_progress","priority":2,"assignee_id":2,"attributes":"{}","version":1,"description":"Описание задачи 1","created_at":"2026-01-02 10:01:00+00","updated_at":"2026-12-06 15:06:45.0862+00","comments":[{"id":1,"author_id":1,"body":"Первый комментарий к задаче 1","created_at":"2026-01-03 09:00:00+00"},{"id":2,"author_id":2,"body":"Ответ на первый комментарий","created_at":"2026-01-03 09:05:00+00"}]}
== 4.5 ПОЛНЫЙ ОТКАТ И СЛЕДУЮЩИЙ ЗАПРОС ==
R-00 до: task4=1/todo, история=1
R-01 тот же статус (user2, task4 todo->todo): 422 {"error":"same_status_transition","sqlstate":"23514"}
R-01b после отката: task4=1/todo, история=1
R-02 корректный запрос после ошибки: 200 {"status":"updated","id":4,"version":2,"from_status":"todo","to_status":"in_progress"}
R-02b после успеха: task4=2/in_progress, история=2
R-03 health: 200 {"status":"ok","database":"available"}
ГОТОВО: evidence/lab4/checks.md
== 4.4 API-КОНФЛИКТ ВЕРСИИ ==
устаревшая версия (task4, version=99): {"error":"version_conflict"} [409]
строка не изменена (task4): 2/in_progress
