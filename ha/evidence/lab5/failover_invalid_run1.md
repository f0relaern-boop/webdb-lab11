=== ЛР 5. ЧАСТЬ 3: ОТКАЗ И ПЕРЕКЛЮЧЕНИЕ ===
Прогон: 1796753243   Дата: 2026-12-08 22:07:23 +0400
Журнал подтверждений: evidence/lab5/acknowledged_before_failover.csv
Первая строка журнала: request_id,client_ack_utc
Определён столбец request_id: 1; заголовок пропущен: 1
Подтверждённых маркеров: 16
Последний подтверждённый маркер: marker_20261208T180646Z_16,2026-12-08T18:07:05Z

== СХЕМА РОЛЕЙ ДО ПЕРЕКЛЮЧЕНИЯ ==
db_primary: pg_is_in_recovery = f  — единственный писатель
db_standby: pg_is_in_recovery = t  — только чтение

Отказ моделируется управляемой остановкой контейнера (docker compose stop,
штатное завершение с тайм-аутом), а не внезапным падением процесса.
 Container webdb-ha-db_primary-1 Stopping 
 Container webdb-ha-db_primary-1 Stopped 
t0 = 1796753244137 мс (зафиксирован непосредственно перед остановкой primary)

Недоступность записи по прежнему адресу db_primary:5432 (проверка из живого узла):
psql: error: could not translate host name "db_primary" to address: No address associated with hostname
Длительность пробы прежнего адреса: 4204 мс (входит в RTO; тайм-аут соединения 5 с)
Старый primary оставлен остановленным: запись через него исключена, двух писателей нет.

Пауза replay на standby перед повышением: f
Повышение: SELECT pg_promote();  (wait=true, искусственных задержек нет)
pg_is_in_recovery нового писателя: f (ожидается f)

== ТРИ ПОСЛЕДОВАТЕЛЬНЫХ ЦИКЛА INSERT + SELECT НА НОВОМ PRIMARY ==
цикл 1:
 id |    request_id     
----+-------------------
 34 | post-1796753243-1
(1 row)

INSERT 0 1
 id |    request_id     
----+-------------------
 34 | post-1796753243-1
(1 row)

t1 = 1796753249866 мс (завершён первый успешный цикл INSERT+SELECT)
цикл 2:
 id |    request_id     
----+-------------------
 35 | post-1796753243-2
(1 row)

INSERT 0 1
 id |    request_id     
----+-------------------
 35 | post-1796753243-2
(1 row)

цикл 3:
 id |    request_id     
----+-------------------
 36 | post-1796753243-3
(1 row)

INSERT 0 1
 id |    request_id     
----+-------------------
 36 | post-1796753243-3
(1 row)


RTO = t1 - t0 = 5729 мс
Точность фиксации: миллисекунды, один клиентский таймер date +%s%3N.
В длительность входят: остановка контейнера, проба недоступности прежнего адреса,
проверка паузы, pg_promote(), ожидание выхода из recovery, первый цикл INSERT+SELECT.
Ручные действия оператора входят в RTO; промышленный оркестратор не используется.

== 5.6. СВЕРКА ВСЕХ ПОДТВЕРЖДЁННЫХ request_id (набором, не по max id) ==
Подтверждено в журнале: 16
Найдено на новом primary: 1
Отсутствует: 0
Не удалось определить: 0
Всего маркеров на новом primary: 19

Вывод по данному опыту: потерянных подтверждённых маркеров не обнаружено.
Это не доказывает RPO=0: асинхронная репликация не гарантирует доставку последних
подтверждённых изменений при внезапном отказе.
Остановка генератора до отказа и штатная остановка контейнера уменьшают вероятность
наблюдать потери: между последним подтверждением и отказом остаётся время на передачу
и применение журнала. Общую семантику асинхронной репликации это не меняет.

== СХЕМА РОЛЕЙ ПОСЛЕ ПЕРЕКЛЮЧЕНИЯ ==
db_standby: pg_is_in_recovery = f  — новый писатель
db_primary: остановлен, автоматически не запускается
Состояние контейнеров:
NAME                    IMAGE         COMMAND                  SERVICE      CREATED         STATUS                     PORTS
webdb-ha-db_primary-1   postgres:18   "docker-entrypoint.s…"   db_primary   3 minutes ago   Exited (0) 7 seconds ago   
webdb-ha-db_standby-1   postgres:18   "docker-entrypoint.s…"   db_standby   3 minutes ago   Up 3 minutes (healthy)     127.0.0.1:55434->5432/tcp

Повторение опыта (журнал не перезаписывается, прежние тома сохраняются):
  mv evidence/acknowledged.csv evidence/lab5/acknowledged_run_1796753243.csv
  docker compose down                                   # без -v
  docker compose -p webdb-ha-next up -d
  COMPOSE_PROJECT_NAME=webdb-ha-next bash tools/lab5_replication.sh
  COMPOSE_PROJECT_NAME=webdb-ha-next bash tools/markers.sh
  COMPOSE_PROJECT_NAME=webdb-ha-next bash tools/lab5_failover.sh
Все команды нового прогона выполнять с тем же проектом Compose.
Два проекта с одной подсетью и одинаковыми портами одновременно не запускать.
ГОТОВО: evidence/lab5/failover.md
