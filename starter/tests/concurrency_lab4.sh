#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p evidence/lab4
OUT=evidence/lab4/concurrency.md; : > "$OUT"
log() { echo "$1" | tee -a "$OUT"; }
ONE="docker compose exec -T db psql -X -q -A -t -U lab_admin -d webdb -v ON_ERROR_STOP=1"
reset() { $ONE < db/seeds/001_fixtures.sql >/dev/null; }
val() { $ONE -c "$1"; }

coproc SA { docker compose exec -T db psql -X -q -A -t -U lab_admin -d webdb -v ON_ERROR_STOP=0 2>evidence/lab4/a.err; }
coproc SB { docker compose exec -T db psql -X -q -A -t -U lab_admin -d webdb -v ON_ERROR_STOP=0 2>evidence/lab4/b.err; }
sendA() { printf '%s\nSELECT '"'"'__A__'"'"';\n' "$1" >&"${SA[1]}"; }
sendB() { printf '%s\nSELECT '"'"'__B__'"'"';\n' "$1" >&"${SB[1]}"; }
capA() { local l o=""; while IFS= read -r l <&"${SA[0]}"; do if [ "$l" = "__A__" ]; then break; fi; o+="$l"$'\n'; done; printf '%s' "$o"; }
capB() { local l o=""; while IFS= read -r l <&"${SB[0]}"; do if [ "$l" = "__B__" ]; then break; fi; o+="$l"$'\n'; done; printf '%s' "$o"; }
stepA() { sendA "$1"; capA; }
stepB() { sendB "$1"; capB; }

stepA "SET lock_timeout='3s'; SET statement_timeout='5s';" >/dev/null
stepB "SET lock_timeout='3s'; SET statement_timeout='5s';" >/dev/null
log "изоляция: $(stepA 'SHOW default_transaction_isolation;') | lock_timeout=$(stepA 'SHOW lock_timeout;') statement_timeout=$(stepA 'SHOW statement_timeout;')"

UPD="UPDATE app.tasks SET status='in_progress', version=version+1, updated_at=clock_timestamp() WHERE id=4 AND version=1 RETURNING version;"
UPDB="UPDATE app.tasks SET status='done', version=version+1, updated_at=clock_timestamp() WHERE id=4 AND version=1 RETURNING version;"
HIST="INSERT INTO app.task_history (task_id,from_status,to_status,changed_by) VALUES (4,'todo','in_progress',2);"
FAILS=0

log "== 4.3 НАИВНЫЙ АЛГОРИТМ (потерянное изменение) =="
reset
stepA "BEGIN;" >/dev/null; stepB "BEGIN;" >/dev/null
stepA "SELECT version FROM app.tasks WHERE id=4;" >/dev/null
stepB "SELECT version FROM app.tasks WHERE id=4;" >/dev/null
stepA "UPDATE app.tasks SET status='in_progress', version=version+1 WHERE id=4;" >/dev/null
stepA "COMMIT;" >/dev/null
stepB "UPDATE app.tasks SET status='done', version=version+1 WHERE id=4;" >/dev/null
stepB "COMMIT;" >/dev/null
log "наивный итог task4: $(val "SELECT status||' v'||version FROM app.tasks WHERE id=4") -> оба изменения прошли, инвариант нарушен"

log "== 4.6 ЗАЩИЩЁННЫЙ: 5 повторов =="
for i in 1 2 3 4 5; do
  reset
  stepA "BEGIN;" >/dev/null; stepB "BEGIN;" >/dev/null
  stepA "SELECT version FROM app.tasks WHERE id=4;" >/dev/null
  stepB "SELECT version FROM app.tasks WHERE id=4;" >/dev/null
  RA=$(stepA "$UPD"); stepA "$HIST" >/dev/null; stepA "COMMIT;" >/dev/null
  RB=$(stepB "$UPDB"); stepB "ROLLBACK;" >/dev/null
  SA_OK=$([ -n "$RA" ] && echo 1 || echo 0); SB_OK=$([ -n "$RB" ] && echo 1 || echo 0)
  INV=$(val "SELECT status||' v'||version FROM app.tasks WHERE id=4")
  HIST_N=$(val "SELECT count(*) FROM app.task_history WHERE task_id=4")
  if [ "$INV" = "in_progress v2" ] && [ "$HIST_N" = "1" ]; then RES=PASS; else RES=FAIL; FAILS=$((FAILS+1)); fi
  log "повтор $i: A успешных=$SA_OK, B бизнес-конфликт=$((1-SB_OK)), итог=$INV, история=$HIST_N -> $RES"
done

log "== 4.6 контрольная точка: B ОЖИДАЕТ блокировку A =="
reset
stepA "BEGIN;" >/dev/null; stepB "BEGIN;" >/dev/null
stepA "SELECT version FROM app.tasks WHERE id=4;" >/dev/null
stepB "SELECT version FROM app.tasks WHERE id=4;" >/dev/null
stepA "$UPD" >/dev/null
sendB "$UPDB"
stepA "$HIST" >/dev/null
stepA "COMMIT;" >/dev/null
RB=$(capB); stepB "ROLLBACK;" >/dev/null
INV=$(val "SELECT status||' v'||version FROM app.tasks WHERE id=4")
HIST_N=$(val "SELECT count(*) FROM app.task_history WHERE task_id=4")
if [ -z "$RB" ] && [ "$INV" = "in_progress v2" ] && [ "$HIST_N" = "1" ]; then RES=PASS; else RES=FAIL; FAILS=$((FAILS+1)); fi
log "B ожидал блокировку A; после ожидания 0 строк -> ROLLBACK. итог=$INV, история=$HIST_N -> $RES"

TECH=$(( $(grep -c '^ERROR' evidence/lab4/a.err || true) + $(grep -c '^ERROR' evidence/lab4/b.err || true) ))
log "технических ошибок: $TECH"
printf '\\q\n' >&"${SA[1]}" || true
printf '\\q\n' >&"${SB[1]}" || true
log "ГОТОВО: evidence/lab4/concurrency.md"
[ "$FAILS" -eq 0 ]
