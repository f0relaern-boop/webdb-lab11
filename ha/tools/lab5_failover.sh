#!/usr/bin/env bash
# ЛР 5, задания 5.5-5.6
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p evidence/lab5
OUT=evidence/lab5/failover.md
: > "$OUT"
log(){ echo "$1" | tee -a "$OUT"; }
q(){ docker compose exec -T "$1" psql -X -q -A -t -U lab_admin -d webdb -c "$2" </dev/null; }
raw(){ docker compose exec -T "$1" psql -X -U lab_admin -d webdb -c "$2" </dev/null 2>&1; }
P=db_primary; S=db_standby
J=evidence/acknowledged.csv
C=evidence/lab5/acknowledged_before_failover.csv
RUN=$(date +%s)
[ -f "$J" ] || { echo "Нет журнала $J. Сначала markers.sh, затем Ctrl+C"; exit 1; }
cp "$J" "$C"
HDR=$(head -1 "$C")
COL=1; SKIP=0
if printf '%s' "$HDR" | grep -qi 'request_id'; then
  SKIP=1
  COL=$(printf '%s' "$HDR" | awk -F, '{for(i=1;i<=NF;i++) if(tolower($i) ~ /request_id/){print i; exit}}')
  [ -z "$COL" ] && COL=1
fi
log "=== ЛР 5. ЧАСТЬ 3: ОТКАЗ И ПЕРЕКЛЮЧЕНИЕ ==="
log "Прогон: $RUN   Дата: $(date '+%Y-%m-%d %H:%M:%S %z')"
log "Журнал подтверждений: $C"
log "Первая строка журнала: $HDR"
log "Определён столбец request_id: $COL; заголовок пропущен: $SKIP"
TOTAL=$(tail -n +$((SKIP+1)) "$C" | grep -c '[^[:space:]]' || true)
log "Подтверждённых маркеров: $TOTAL"
log "Последний подтверждённый маркер: $(tail -1 "$C")"
log ""
log "== СХЕМА РОЛЕЙ ДО ПЕРЕКЛЮЧЕНИЯ =="
log "db_primary: pg_is_in_recovery = $(q $P 'SELECT pg_is_in_recovery();')  — единственный писатель"
log "db_standby: pg_is_in_recovery = $(q $S 'SELECT pg_is_in_recovery();')  — только чтение"
log ""
log "Отказ моделируется управляемой остановкой контейнера (штатное завершение с тайм-аутом)."
T0=$(date +%s%3N)
docker compose stop db_primary 2>&1 | tee -a "$OUT"
log "t0 = $T0 мс (непосредственно перед остановкой primary)"
log ""
log "Недоступность записи по прежнему адресу db_primary:5432:"
PR0=$(date +%s%3N)
docker compose exec -T "$S" env PGCONNECT_TIMEOUT=5 psql -h db_primary -p 5432 -U lab_admin -d webdb -c "INSERT INTO public.lab_markers (request_id) VALUES ('probe-old-$RUN');" </dev/null 2>&1 | tee -a "$OUT" || true
PR1=$(date +%s%3N)
PROBE=$((PR1-PR0))
log "Длительность пробы прежнего адреса: $PROBE мс (входит в RTO)"
log "Проба включает разрешение имени в DNS Docker и не является временем восстановления."
log "Старый primary оставлен остановленным: двух писателей нет."
log ""
PAUSED=$(q $S 'SELECT pg_is_wal_replay_paused();' | tr -d '[:space:]')
log "Пауза replay перед повышением: $PAUSED"
if [ "$PAUSED" = "t" ]; then q $S "SELECT pg_wal_replay_resume();" >/dev/null; log "Пауза снята"; fi
log "Повышение: SELECT pg_promote();  (wait=true, без искусственных задержек)"
q $S "SELECT pg_promote();" >/dev/null
REC=t
for i in $(seq 1 120); do
  REC=$(q $S 'SELECT pg_is_in_recovery();' | tr -d '[:space:]')
  if [ "$REC" = "f" ]; then break; fi
  sleep 0.1
done
log "pg_is_in_recovery нового писателя: $REC (ожидается f)"
if [ "$REC" != "f" ]; then log "ОШИБКА: узел не вышел из recovery"; exit 1; fi
log ""
log "== ТРИ ЦИКЛА INSERT + SELECT НА НОВОМ PRIMARY =="
T1=""
for i in 1 2 3; do
  RID="post-$RUN-$i"
  log "цикл $i:"
  raw $S "INSERT INTO public.lab_markers (request_id) VALUES ('$RID') RETURNING id, request_id;" | tee -a "$OUT"
  raw $S "SELECT id, request_id FROM public.lab_markers WHERE request_id='$RID';" | tee -a "$OUT"
  if [ -z "$T1" ]; then T1=$(date +%s%3N); log "t1 = $T1 мс (первый успешный цикл завершён)"; fi
done
RTO=$((T1-T0))
log ""
log "RTO = t1 - t0 = $RTO мс"
log "Точность: миллисекунды, один клиентский таймер date +%s%3N."
log "В длительность входят: остановка контейнера, проба прежнего адреса ($PROBE мс),"
log "проверка паузы, pg_promote(), ожидание выхода из recovery, первый цикл INSERT+SELECT."
log "Ручные действия оператора входят в RTO."
log ""
log "== 5.6. СВЕРКА ВСЕХ ПОДТВЕРЖДЁННЫХ request_id (набором) =="
FOUND=0; MISSING=0; UNDEF=0; MISSLIST=""
while IFS= read -r line <&3; do
  RID=$(printf '%s' "$line" | cut -d, -f"$COL" | sed 's/^"//; s/"$//; s/[[:space:]]//g')
  if [ -z "$RID" ]; then continue; fi
  CNT=$(q $S "SELECT count(*) FROM public.lab_markers WHERE request_id='$RID';" 2>/dev/null | tr -d '[:space:]' || echo "")
  case "$CNT" in
    ''|*[!0-9]*) UNDEF=$((UNDEF+1)); log "НЕ ОПРЕДЕЛЕНО: $RID" ;;
    0) MISSING=$((MISSING+1)); MISSLIST="$MISSLIST $RID" ;;
    *) FOUND=$((FOUND+1)) ;;
  esac
done 3< <(tail -n +$((SKIP+1)) "$C")
CHECKED=$((FOUND+MISSING+UNDEF))
log "Подтверждено в журнале: $TOTAL"
log "Проверено строк журнала: $CHECKED из $TOTAL"
log "Найдено на новом primary: $FOUND"
log "Отсутствует: $MISSING"
log "Не удалось определить: $UNDEF"
if [ "$CHECKED" -ne "$TOTAL" ]; then log "ВНИМАНИЕ: сверка неполная — вывод о потерях делать нельзя"; fi
if [ -n "$MISSLIST" ]; then log "Отсутствующие:$MISSLIST"; fi
log "Всего маркеров на новом primary: $(q $S 'SELECT count(*) FROM public.lab_markers;' | tr -d '[:space:]')"
log ""
if [ "$CHECKED" -eq "$TOTAL" ] && [ "$MISSING" = "0" ] && [ "$UNDEF" = "0" ]; then
  log "Вывод по данному опыту: все $TOTAL подтверждённых маркеров найдены, потерь нет."
  log "Это не доказывает RPO=0: асинхронная репликация не гарантирует доставку последних изменений."
else
  log "Вывод: проверено=$CHECKED, отсутствует=$MISSING, не определено=$UNDEF."
fi
log "Остановка генератора до отказа и штатная остановка контейнера снижают вероятность"
log "наблюдать потери, но не меняют семантику асинхронной репликации."
log ""
log "== СХЕМА РОЛЕЙ ПОСЛЕ ПЕРЕКЛЮЧЕНИЯ =="
log "db_standby: pg_is_in_recovery = $(q $S 'SELECT pg_is_in_recovery();')  — новый писатель"
log "db_primary: остановлен, автоматически не запускается"
docker compose ps -a 2>&1 | tee -a "$OUT"
log ""
log "Повторение: mv evidence/acknowledged.csv evidence/lab5/acknowledged_run_$RUN.csv"
log "  docker compose down; docker compose -p webdb-ha-next2 up -d"
log "  COMPOSE_PROJECT_NAME=webdb-ha-next2 bash tools/lab5_replication.sh"
log "ГОТОВО: $OUT"
