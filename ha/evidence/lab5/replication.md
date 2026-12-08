=== ЛР 5. ЧАСТИ 1-2: РЕПЛИКАЦИЯ И ЗАДЕРЖКА ЧТЕНИЯ ===
Прогон: 1796757695   Дата: 2026-12-08 23:21:35 +0400
Запросы наблюдения соответствуют релевантным частям ha/observe.sql.

== 5.1. ВЕРСИИ, ПАРАМЕТРЫ РЕПЛИКАЦИИ, PGDATA И ТОМА ==
server_version primary = 18.7 (Debian 18.7-1.pgdg13+5)
server_version standby = 18.7 (Debian 18.7-1.pgdg13+5)
Основная версия совпадает: 18
wal_level                 = replica   -- возможность репликации
max_wal_senders           = 5   -- число отправителей WAL
wal_keep_size             = 128MB   -- удержание WAL без слота
synchronous_commit        = on   -- подтверждение на primary
synchronous_standby_names = ''   -- пусто => асинхронная репликация
Порты и подсеть ha (отличаются от индивидуального проекта):
PRIMARY_PORT=55433
STANDBY_PORT=55434
LAB_SUBNET=172.30.80.0/24
PGDATA primary = /var/lib/postgresql/18/docker
PGDATA standby = /var/lib/postgresql/18/docker
Сопоставление PGDATA и смонтированного тома:
узел db_primary:
  bind /run/desktop/mnt/host/wsl/docker-desktop-bind-mounts/Ubuntu/e7e4e8741c8bf4189fa412fbf6e95a961f30223bfa82532e1076a0429d9163ed -> /docker-entrypoint-initdb.d/10-replication.sh
  volume webdb-ha-next3_primary_data -> /var/lib/postgresql

узел db_standby:
  bind /run/desktop/mnt/host/wsl/docker-desktop-bind-mounts/Ubuntu/4443b10b746c1aca9e27511b5ba96403107113c3602dde40a1bdfde290251964 -> /tools/start-standby.sh
  volume webdb-ha-next3_standby_data -> /var/lib/postgresql

Слоты репликации на primary (конфигурация без слота — ожидается пусто):
 slot_name | slot_type | active 
-----------+-----------+--------
(0 rows)

primary_slot_name на standby = ''

Изучение сценариев подготовки (значения паролей замаскированы):
init-primary.sh:4:  -v replication_password=*** <<'SQL'
init-primary.sh:5:CREATE ROLE replicator LOGIN REPLICATION NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD ***'replication_password';
init-primary.sh:12:printf '\nhost replication replicator %s scram-sha-256\n' "$LAB_SUBNET" >> "$PGDATA/pg_hba.conf"
start-standby.sh:3:install -d -m 700 -o postgres -g postgres "$PGDATA"
start-standby.sh:4:lab_passfile=/var/lib/postgresql/replication.pgpass
start-standby.sh:6:printf 'db_primary:5432:replication:replicator:%s\n' "$REPLICATION_PASSWORD***$lab_passfile"
start-standby.sh:7:chown postgres:postgres "$lab_passfile"
start-standby.sh:8:chmod 600 "$lab_passfile"
start-standby.sh:9:if [[ ! -s "$PGDATA/PG_VERSION" ]]; then
start-standby.sh:10:  gosu postgres pg_basebackup \
start-standby.sh:11:    -d "host=db_primary port=5432 user=replicator passfile=$lab_passfile application_name=lab_standby" \
start-standby.sh:12:    -D "$PGDATA" -Fp -Xs -P -R
Контроль маски: незакрытых значений паролей в протоколе не найдено.

Журнал резерва: базовая копия и потоковая передача
db_standby-1  | 2026-12-08 19:17:36.876 UTC [42] LOG:  starting backup recovery with redo LSN 0/2000028, checkpoint LSN 0/2000080, on timeline ID 1
db_standby-1  | 2026-12-08 19:17:36.882 UTC [42] LOG:  completed backup recovery with redo LSN 0/2000028 and end LSN 0/2000120
db_standby-1  | 2026-12-08 19:17:36.882 UTC [42] LOG:  consistent recovery state reached at 0/2000120
db_standby-1  | 2026-12-08 19:17:36.882 UTC [1] LOG:  database system is ready to accept read-only connections
db_standby-1  | 2026-12-08 19:17:36.895 UTC [43] LOG:  started streaming WAL from primary at 0/3000000 on timeline 1

== 5.2. РОЛИ УЗЛОВ, ОТПРАВИТЕЛЬ И ПОЛУЧАТЕЛЬ WAL ==
pg_is_in_recovery primary = f  (ожидается f)
pg_is_in_recovery standby = t  (ожидается t)

pg_stat_replication (primary) — состояние отправителя:
 pid |  usename   | application_name | client_addr |   state   | sync_state | sent_lsn  | write_lsn | flush_lsn | replay_lsn 
-----+------------+------------------+-------------+-----------+------------+-----------+-----------+-----------+------------
  93 | replicator | lab_standby      | 172.30.80.3 | streaming | async      | 0/304EE00 | 0/304EE00 | 0/304EE00 | 0/304EE00
(1 row)


Столбцы pg_stat_wal_receiver в этой версии: pid,status,receive_start_lsn,receive_start_tli,written_lsn,flushed_lsn,received_tli,last_msg_send_time,last_msg_receipt_time,latest_end_lsn,latest_end_time,slot_name,sender_host,sender_port,conninfo
pg_stat_wal_receiver (standby) — состояние получателя:
 pid |  status   | sender_host | sender_port | written_lsn | flushed_lsn | latest_end_lsn | received_tli 
-----+-----------+-------------+-------------+-------------+-------------+----------------+--------------
  43 | streaming | db_primary  |        5432 | 0/304EE00   | 0/304EE00   | 0/304EE00      |            1
(1 row)


Вставка маркера на primary: repl-1796757695
 id |   request_id    |          created_at           
----+-----------------+-------------------------------
  1 | repl-1796757695 | 2026-12-08 19:21:38.947152+00
(1 row)

INSERT 0 1
Маркер прочитан на standby: 1 (ожидается 1) — передача подтверждена

Обычный INSERT на standby (ожидается отказ):
ERROR:  cannot execute INSERT in a read-only transaction

== 5.3. ПАУЗА REPLAY, ПЯТЬ МАРКЕРОВ, УСТАРЕВШЕЕ ЧТЕНИЕ ==
Условия измерения: один клиентский таймер date +%s%N; шаг опроса 0.05 с;
каждый опрос — отдельный docker compose exec, поэтому величина включает накладные
расходы клиента и является верхней оценкой задержки применения.
pg_is_wal_replay_paused = t  (ожидается t)
Маркеров на standby до вставок: 1
СНИМОК 1 (пауза, ДО вставок): flush_lsn=0/3053BD0  replay_lsn=0/3053BD0
 id |   request_id    
----+-----------------
  2 | p5-1796757695-1
(1 row)

INSERT 0 1
 id |   request_id    
----+-----------------
  3 | p5-1796757695-2
(1 row)

INSERT 0 1
 id |   request_id    
----+-----------------
  4 | p5-1796757695-3
(1 row)

INSERT 0 1
 id |   request_id    
----+-----------------
  5 | p5-1796757695-4
(1 row)

INSERT 0 1
 id |   request_id    
----+-----------------
  6 | p5-1796757695-5
(1 row)

INSERT 0 1
Прочитано на standby во время паузы: 0 из 5 (ожидается 0)
Последний маркер p5-1796757695-5 на standby: 0 (ожидается 0)
СНИМОК 2 (пауза, ПОСЛЕ вставок): flush_lsn=0/3054110  replay_lsn=0/3053BD0
Прирост flush_lsn за паузу: 1344 Б (ожидается > 0)
Прирост replay_lsn за паузу: 0 Б (ожидается 0)
Оба снимка сделаны ВНУТРИ паузы: получение и сохранение шли, применение стояло.
Полное состояние стадий во время паузы:
   state   | sent_lsn  | write_lsn | flush_lsn | replay_lsn | not_saved_bytes | not_replayed_bytes 
-----------+-----------+-----------+-----------+------------+-----------------+--------------------
 streaming | 0/3054110 | 0/3054110 | 0/3054110 | 0/3053BD0  |               0 |               1344
(1 row)

 pid |  status   | sender_host | sender_port | written_lsn | flushed_lsn | latest_end_lsn | received_tli 
-----+-----------+-------------+-------------+-------------+-------------+----------------+--------------
  43 | streaming | db_primary  |        5432 | 0/3054110   | 0/3054110   | 0/3054110      |            1
(1 row)


pg_is_wal_replay_paused после resume = f  (ожидается f)
Прочитано на standby после resume: 5 из 5
Последний маркер виден: 1
Задержка до появления последнего маркера: 371 мс

== 5.4. ОТСТАВАНИЕ ПО LSN И READ-AFTER-WRITE ==
 pid |   state   | sent_lsn  | write_lsn | flush_lsn | replay_lsn | not_sent_bytes | not_saved_bytes | not_replayed_bytes 
-----+-----------+-----------+-----------+-----------+------------+----------------+-----------------+--------------------
  93 | streaming | 0/3054110 | 0/3054110 | 0/3054110 | 0/3054110  |              0 |               0 |                  0
(1 row)

Стадии: sent — отправлено; flush — сохранено на диске резерва; replay — применено к данным.
После возобновления not_replayed_bytes должно вернуться к нулю (контраст с паузой).

Опыт двумя независимыми подключениями (запись на primary, чтение на standby):
   request_id   
----------------
 raw-1796757695
(1 row)

INSERT 0 1
немедленно на standby: 0 (ожидается 0); на primary: 1 (ожидается 1)
после возобновления на standby: 1
pg_is_wal_replay_paused итог = f  (обязательно f)

pg_last_xact_replay_timestamp (standby) = 2026-12-08 19:21:44.023862+00
now() (standby)                        = 2026-12-08 19:21:45.416946+00
Без новых транзакций эта разница отражает отсутствие применённых изменений, а не сетевую
задержку. Для отставания используется разница LSN, а не вычитание этих меток.

Маршрутизация трёх чтений варианта 11 (управление проектами и задачами):
1) GET /tasks/{id} сразу после создания задачи или PATCH -> PRIMARY.
   Требование: чтение собственной записи, допустимое устаревание 0.
2) GET /projects/{id}/tasks — обзор списка проекта (каталог) -> STANDBY допустимо.
   Требование: ограниченное устаревание; порядок детерминирован (created_at DESC, id DESC).
3) Q2 — аналитический отчёт по дням (задачи и комментарии) -> STANDBY.
   Требование: согласованный снимок на момент чтения, устаревание допустимо.
Маршрутизация не отменяет проверку участия: правила доступа применяются одинаково
на обоих узлах, чтение с резерва не расширяет права пользователя.

ГОТОВО: evidence/lab5/replication.md
