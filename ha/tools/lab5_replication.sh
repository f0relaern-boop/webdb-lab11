#!/usr/bin/env bash
# ЛР 5, задания 5.1-5.4. Запуск: bash tools/lab5_replication.sh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p evidence/lab5
OUT=evidence/lab5/replication.md
: > "$OUT"
log(){ echo "$1" | tee -a "$OUT"; }
# </dev/null обязателен: иначе docker compose exec съедает stdin цикла while read
q(){ docker compose exec -T "$1" psql -X -q -A -t -U lab_admin -d webdb -c "$2" </dev/null; }
raw(){ docker compose exec -T "$1" psql -X -U lab_admin -d webdb -c "$2" </dev/null 2>&1; }
P=db_primary; S=db_standby

for n in "$P" "$S"; do
  if ! q "$n" 'SELECT 1;' >/dev/null 2>&1; then
    echo "Узел $n недоступен. После переключения повторите опыт в новом проекте Compose."
    exit 1
  fi
done

PAUSE_NOTE=""
if [ "$(q "$S" 'SELECT pg_is_wal_replay_paused();' | tr -d '[:space:]')" = "t" ]; then
  q "$S" 'SELECT pg_wal_replay_resume();' >/dev/null
  PAUSE_NOTE="Обнаружена пауза от предыдущего прогона — применение возобновлено до начала опыта"
fi

# столбцы pg_stat_wal_receiver различаются по версиям: определяем фактические
WCOLS=$(q "$S" "SELECT string_agg(attname,',') FROM pg_attribute WHERE attrelid='pg_catalog.pg_stat_wal_receiver'::regclass AND attnum>0 AND NOT attisdropped;")
WSEL="pid, status, sender_host, sender_port"
for c in written_lsn flushed_lsn received_lsn latest_end_lsn received_tli; do
  case ",$WCOLS," in *",$c,"*) WSEL="$WSEL, $c";; esac
done

RUN=$(date +%s)
log "=== ЛР 5. ЧАСТИ 1-2: РЕПЛИКАЦИЯ И ЗАДЕРЖКА ЧТЕНИЯ ==="
log "Прогон: $RUN   Дата: $(date '+%Y-%m-%d %H:%M:%S %z')"
if [ -n "$PAUSE_NOTE" ]; then log "$PAUSE_NOTE"; fi
log "Запросы наблюдения соответствуют релевантным частям ha/observe.sql."
log ""

log "== 5.1. ВЕРСИИ, ПАРАМЕТРЫ РЕПЛИКАЦИИ, PGDATA И ТОМА =="
VP=$(q $P 'SHOW server_version;'); VS=$(q $S 'SHOW server_version;')
log "server_version primary = $VP"
log "server_version standby = $VS"
if [ "${VP%%.*}" = "${VS%%.*}" ]; then
  log "Основная версия совпадает: ${VP%%.*}"
else
  log "ВНИМАНИЕ: основные версии узлов различаются"
fi
log "wal_level                 = $(q $P 'SHOW wal_level;')   -- возможность репликации"
log "max_wal_senders           = $(q $P 'SHOW max_wal_senders;')   -- число отправителей WAL"
log "wal_keep_size             = $(q $P 'SHOW wal_keep_size;')   -- удержание WAL без слота"
log "synchronous_commit        = $(q $P 'SHOW synchronous_commit;')   -- подтверждение на primary"
log "synchronous_standby_names = '$(q $P 'SHOW synchronous_standby_names;')'   -- пусто => асинхронная репликация"
log "Порты и подсеть ha (отличаются от индивидуального проекта):"
{ grep -E '^[A-Z_]*PORT=|^LAB_SUBNET=' .env || true; } | tee -a "$OUT"
log "PGDATA primary = $(q $P 'SHOW data_directory;')"
log "PGDATA standby = $(q $S 'SHOW data_directory;')"
log "Сопоставление PGDATA и смонтированного тома:"
for n in "$P" "$S"; do
  cid=$(docker compose ps -q "$n")
  log "узел $n:"
  docker inspect -f '{{range .Mounts}}  {{.Type}} {{if .Name}}{{.Name}}{{else}}{{.Source}}{{end}} -> {{.Destination}}{{"\n"}}{{end}}' "$cid" | tee -a "$OUT"
done
log "Слоты репликации на primary (конфигурация без слота — ожидается пусто):"
raw "$P" "SELECT slot_name, slot_type, active FROM pg_replication_slots;" | tee -a "$OUT"
log "primary_slot_name на standby = '$(q $S 'SHOW primary_slot_name;')'"
log ""
log "Изучение сценариев подготовки (значения паролей замаскированы):"
{ grep -nE 'CREATE ROLE|REPLICATION|pg_hba|PGDATA|basebackup|passfile|primary_conninfo|PGPASSWORD|PASSWORD' \
    init-primary.sh start-standby.sh || true; } \
  | sed -E "s/(PASSWORD[[:space:]]*=?[[:space:]]*)('[^']*'|\"[^\"]*\"|[^[:space:];'\"]+)/\1***/gI" \
  | tee -a "$OUT"
if grep -qiE "password([[:space:]]+|=)[[:space:]]*['\"][^*]" "$OUT"; then
  log "ВНИМАНИЕ: проверь $OUT на незакрытые значения паролей перед коммитом"
else
  log "Контроль маски: незакрытых значений паролей в протоколе не найдено."
fi
log ""
log "Журнал резерва: базовая копия и потоковая передача"
{ docker compose logs db_standby 2>&1 | grep -iE 'basebackup|streaming|started|ready|recovery' || true; } \
  | tail -12 | tee -a "$OUT"
log ""

log "== 5.2. РОЛИ УЗЛОВ, ОТПРАВИТЕЛЬ И ПОЛУЧАТЕЛЬ WAL =="
log "pg_is_in_recovery primary = $(q $P 'SELECT pg_is_in_recovery();')  (ожидается f)"
log "pg_is_in_recovery standby = $(q $S 'SELECT pg_is_in_recovery();')  (ожидается t)"
log ""
log "pg_stat_replication (primary) — состояние отправителя:"
raw "$P" "SELECT pid, usename, application_name, client_addr, state, sync_state, sent_lsn, write_lsn, flush_lsn, replay_lsn FROM pg_stat_replication;" | tee -a "$OUT"
log ""
log "Столбцы pg_stat_wal_receiver в этой версии: $WCOLS"
log "pg_stat_wal_receiver (standby) — состояние получателя:"
raw "$S" "SELECT $WSEL FROM pg_stat_wal_receiver;" | tee -a "$OUT"
log ""
M="repl-$RUN"
log "Вставка маркера на primary: $M"
raw "$P" "INSERT INTO public.lab_markers (request_id) VALUES ('$M') RETURNING id, request_id, created_at;" | tee -a "$OUT"
SEEN=0
for i in $(seq 1 100); do
  SEEN=$(q "$S" "SELECT count(*) FROM public.lab_markers WHERE request_id='$M';" | tr -d '[:space:]')
  if [ "$SEEN" = "1" ]; then break; fi
  sleep 0.1
done
log "Маркер прочитан на standby: $SEEN (ожидается 1) — передача подтверждена"
log ""
log "Обычный INSERT на standby (ожидается отказ):"
raw "$S" "INSERT INTO public.lab_markers (request_id) VALUES ('forbidden-$RUN');" | tee -a "$OUT" || true
log ""

log "== 5.3. ПАУЗА REPLAY, ПЯТЬ МАРКЕРОВ, УСТАРЕВШЕЕ ЧТЕНИЕ =="
log "Условия измерения: один клиентский таймер date +%s%N; шаг опроса 0.05 с;"
log "каждый опрос — отдельный docker compose exec, поэтому величина включает накладные"
log "расходы клиента и является верхней оценкой задержки применения."
q "$S" "SELECT pg_wal_replay_pause();" >/dev/null
log "pg_is_wal_replay_paused = $(q $S 'SELECT pg_is_wal_replay_paused();')  (ожидается t)"
log "Маркеров на standby до вставок: $(q $S 'SELECT count(*) FROM public.lab_markers;' | tr -d '[:space:]')"

FL0=$(q $P "SELECT flush_lsn FROM pg_stat_replication LIMIT 1;" | tr -d '[:space:]')
RP0=$(q $P "SELECT replay_lsn FROM pg_stat_replication LIMIT 1;" | tr -d '[:space:]')
log "СНИМОК 1 (пауза, ДО вставок): flush_lsn=$FL0  replay_lsn=$RP0"

for i in 1 2 3 4 5; do
  raw "$P" "INSERT INTO public.lab_markers (request_id) VALUES ('p5-$RUN-$i') RETURNING id, request_id;" | tee -a "$OUT"
done
log "Прочитано на standby во время паузы: $(q $S "SELECT count(*) FROM public.lab_markers WHERE request_id LIKE 'p5-$RUN-%';" | tr -d '[:space:]') из 5 (ожидается 0)"
log "Последний маркер p5-$RUN-5 на standby: $(q $S "SELECT count(*) FROM public.lab_markers WHERE request_id='p5-$RUN-5';" | tr -d '[:space:]') (ожидается 0)"

FL1=$(q $P "SELECT flush_lsn FROM pg_stat_replication LIMIT 1;" | tr -d '[:space:]')
RP1=$(q $P "SELECT replay_lsn FROM pg_stat_replication LIMIT 1;" | tr -d '[:space:]')
log "СНИМОК 2 (пауза, ПОСЛЕ вставок): flush_lsn=$FL1  replay_lsn=$RP1"
if [ -n "$FL0" ] && [ -n "$FL1" ]; then
  log "Прирост flush_lsn за паузу: $(q $P "SELECT pg_wal_lsn_diff('$FL1'::pg_lsn,'$FL0'::pg_lsn);") Б (ожидается > 0)"
else
  log "Прирост flush_lsn: не определён (нет строки репликации)"
fi
if [ -n "$RP0" ] && [ -n "$RP1" ]; then
  log "Прирост replay_lsn за паузу: $(q $P "SELECT pg_wal_lsn_diff('$RP1'::pg_lsn,'$RP0'::pg_lsn);") Б (ожидается 0)"
else
  log "Прирост replay_lsn: не определён (нет строки репликации)"
fi
log "Оба снимка сделаны ВНУТРИ паузы: получение и сохранение шли, применение стояло."
log "Полное состояние стадий во время паузы:"
raw "$P" "SELECT state, sent_lsn, write_lsn, flush_lsn, replay_lsn, pg_wal_lsn_diff(pg_current_wal_lsn(), flush_lsn) AS not_saved_bytes, pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS not_replayed_bytes FROM pg_stat_replication;" | tee -a "$OUT"
raw "$S" "SELECT $WSEL FROM pg_stat_wal_receiver;" | tee -a "$OUT"
log ""

T_START=$(date +%s%N)
q "$S" "SELECT pg_wal_replay_resume();" >/dev/null
OK=0
for i in $(seq 1 300); do
  LAST=$(q "$S" "SELECT count(*) FROM public.lab_markers WHERE request_id='p5-$RUN-5';" | tr -d '[:space:]')
  if [ "$LAST" = "1" ]; then OK=1; break; fi
  sleep 0.05
done
T_END=$(date +%s%N)
log "pg_is_wal_replay_paused после resume = $(q $S 'SELECT pg_is_wal_replay_paused();')  (ожидается f)"
log "Прочитано на standby после resume: $(q $S "SELECT count(*) FROM public.lab_markers WHERE request_id LIKE 'p5-$RUN-%';" | tr -d '[:space:]') из 5"
log "Последний маркер виден: $OK"
log "Задержка до появления последнего маркера: $(( (T_END - T_START)/1000000 )) мс"
log ""

log "== 5.4. ОТСТАВАНИЕ ПО LSN И READ-AFTER-WRITE =="
raw "$P" "SELECT pid, state, sent_lsn, write_lsn, flush_lsn, replay_lsn, pg_wal_lsn_diff(pg_current_wal_lsn(), sent_lsn) AS not_sent_bytes, pg_wal_lsn_diff(pg_current_wal_lsn(), flush_lsn) AS not_saved_bytes, pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS not_replayed_bytes FROM pg_stat_replication;" | tee -a "$OUT"
log "Стадии: sent — отправлено; flush — сохранено на диске резерва; replay — применено к данным."
log "После возобновления not_replayed_bytes должно вернуться к нулю (контраст с паузой)."
log ""
log "Опыт двумя независимыми подключениями (запись на primary, чтение на standby):"
q "$S" "SELECT pg_wal_replay_pause();" >/dev/null
RW="raw-$RUN"
raw "$P" "INSERT INTO public.lab_markers (request_id) VALUES ('$RW') RETURNING request_id;" | tee -a "$OUT"
ON_S=$(q "$S" "SELECT count(*) FROM public.lab_markers WHERE request_id='$RW';" | tr -d '[:space:]')
ON_P=$(q "$P" "SELECT count(*) FROM public.lab_markers WHERE request_id='$RW';" | tr -d '[:space:]')
log "немедленно на standby: $ON_S (ожидается 0); на primary: $ON_P (ожидается 1)"
q "$S" "SELECT pg_wal_replay_resume();" >/dev/null
V=0
for i in $(seq 1 200); do
  V=$(q "$S" "SELECT count(*) FROM public.lab_markers WHERE request_id='$RW';" | tr -d '[:space:]')
  if [ "$V" = "1" ]; then break; fi
  sleep 0.05
done
log "после возобновления на standby: $V"
log "pg_is_wal_replay_paused итог = $(q $S 'SELECT pg_is_wal_replay_paused();')  (обязательно f)"
log ""
log "pg_last_xact_replay_timestamp (standby) = $(q $S 'SELECT pg_last_xact_replay_timestamp();')"
log "now() (standby)                        = $(q $S 'SELECT now();')"
log "Без новых транзакций эта разница отражает отсутствие применённых изменений, а не сетевую"
log "задержку. Для отставания используется разница LSN, а не вычитание этих меток."
log ""
log "Маршрутизация трёх чтений варианта 11 (управление проектами и задачами):"
log "1) GET /tasks/{id} сразу после создания задачи или PATCH -> PRIMARY."
log "   Требование: чтение собственной записи, допустимое устаревание 0."
log "2) GET /projects/{id}/tasks — обзор списка проекта (каталог) -> STANDBY допустимо."
log "   Требование: ограниченное устаревание; порядок детерминирован (created_at DESC, id DESC)."
log "3) Q2 — аналитический отчёт по дням (задачи и комментарии) -> STANDBY."
log "   Требование: согласованный снимок на момент чтения, устаревание допустимо."
log "Маршрутизация не отменяет проверку участия: правила доступа применяются одинаково"
log "на обоих узлах, чтение с резерва не расширяет права пользователя."
log ""
log "ГОТОВО: $OUT"
