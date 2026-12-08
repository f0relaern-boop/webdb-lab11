=== ЛР 5. ЧАСТЬ 3: ОТКАЗ И ПЕРЕКЛЮЧЕНИЕ ===
Прогон: 1796757804   Дата: 2026-12-08 23:23:24 +0400
Журнал подтверждений: evidence/lab5/acknowledged_before_failover.csv
Первая строка журнала: request_id,client_ack_utc
Определён столбец request_id: 1; заголовок пропущен: 1
Подтверждённых маркеров: 33
Последний подтверждённый маркер: marker_20261208T192239Z_33,2026-12-08T19:23:18Z

== СХЕМА РОЛЕЙ ДО ПЕРЕКЛЮЧЕНИЯ ==
db_primary: pg_is_in_recovery = f  — единственный писатель
db_standby: pg_is_in_recovery = t  — только чтение

Отказ моделируется управляемой остановкой контейнера (штатное завершение с тайм-аутом).
 Container webdb-ha-next3-db_primary-1 Stopping 
 Container webdb-ha-next3-db_primary-1 Stopped 
t0 = 1796757805824 мс (непосредственно перед остановкой primary)

Недоступность записи по прежнему адресу db_primary:5432:
psql: error: could not translate host name "db_primary" to address: No address associated with hostname
Длительность пробы прежнего адреса: 4192 мс (входит в RTO)
Проба включает разрешение имени в DNS Docker и не является временем восстановления.
Старый primary оставлен остановленным: двух писателей нет.

Пауза replay перед повышением: f
Повышение: SELECT pg_promote();  (wait=true, без искусственных задержек)
pg_is_in_recovery нового писателя: f (ожидается f)

== ТРИ ЦИКЛА INSERT + SELECT НА НОВОМ PRIMARY ==
цикл 1:
 id |    request_id     
----+-------------------
 41 | post-1796757804-1
(1 row)

INSERT 0 1
 id |    request_id     
----+-------------------
 41 | post-1796757804-1
(1 row)

t1 = 1796757811102 мс (первый успешный цикл завершён)
цикл 2:
 id |    request_id     
----+-------------------
 42 | post-1796757804-2
(1 row)

INSERT 0 1
 id |    request_id     
----+-------------------
 42 | post-1796757804-2
(1 row)

цикл 3:
 id |    request_id     
----+-------------------
 43 | post-1796757804-3
(1 row)

INSERT 0 1
 id |    request_id     
----+-------------------
 43 | post-1796757804-3
(1 row)


RTO = t1 - t0 = 5278 мс
Точность: миллисекунды, один клиентский таймер date +%s%3N.
В длительность входят: остановка контейнера, проба прежнего адреса (4192 мс),
проверка паузы, pg_promote(), ожидание выхода из recovery, первый цикл INSERT+SELECT.
Ручные действия оператора входят в RTO.

== 5.6. СВЕРКА ВСЕХ ПОДТВЕРЖДЁННЫХ request_id (набором) ==
Подтверждено в журнале: 33
Проверено строк журнала: 33 из 33
Найдено на новом primary: 33
Отсутствует: 0
Не удалось определить: 0
Всего маркеров на новом primary: 43

Вывод по данному опыту: все 33 подтверждённых маркеров найдены, потерь нет.
Это не доказывает RPO=0: асинхронная репликация не гарантирует доставку последних изменений.
Остановка генератора до отказа и штатная остановка контейнера снижают вероятность
наблюдать потери, но не меняют семантику асинхронной репликации.

== СХЕМА РОЛЕЙ ПОСЛЕ ПЕРЕКЛЮЧЕНИЯ ==
db_standby: pg_is_in_recovery = f  — новый писатель
db_primary: остановлен, автоматически не запускается
NAME                          IMAGE         COMMAND                  SERVICE      CREATED         STATUS                      PORTS
webdb-ha-next3-db_primary-1   postgres:18   "docker-entrypoint.s…"   db_primary   6 minutes ago   Exited (0) 13 seconds ago   
webdb-ha-next3-db_standby-1   postgres:18   "docker-entrypoint.s…"   db_standby   6 minutes ago   Up 6 minutes (healthy)      127.0.0.1:55434->5432/tcp

Повторение: mv evidence/acknowledged.csv evidence/lab5/acknowledged_run_1796757804.csv
  docker compose down; docker compose -p webdb-ha-next2 up -d
  COMPOSE_PROJECT_NAME=webdb-ha-next2 bash tools/lab5_replication.sh
ГОТОВО: evidence/lab5/failover.md
