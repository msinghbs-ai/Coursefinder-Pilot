#!/usr/bin/env bash
# CF-247 s1621 (COORD-20261204-120 PR-D): concurrency tests for the s1620/s1621 write validator, against the live project in $REF, through the
# Supabase Management API. Every query runs in its own session and transaction and ends in an exception, so nothing any of them did is kept.
#   T1 (R1, one run at a time): session A starts a run and holds it; session B, started while A holds it, must be refused at once with
#      RUN_IN_PROGRESS (well under A's hold, so it did not wait); session C, after A has ended, must get the lock.
#   T2 (one validation of a receipt at a time): session A validates a receipt and holds it; session B validates the same receipt and must wait
#      for A (its time is at least most of A's hold), then finish.
# Needs: SUPABASE_ACCESS_TOKEN, REF. Optional: HOLD_SECONDS (default 8), RECEIPT (default: the newest pilot_write_v1 receipt).
set -euo pipefail
HOLD="${HOLD_SECONDS:-8}"   # fixed: test timing only
[[ "$HOLD" =~ ^[0-9]+$ ]] && [ "$HOLD" -ge 3 ] && [ "$HOLD" -le 30 ] || { echo "::error::HOLD_SECONDS must be 3 to 30"; exit 1; }
RECEIPT="${RECEIPT:-}"
[ -z "$RECEIPT" ] || [[ "$RECEIPT" =~ ^[0-9]+$ ]] || { echo "::error::RECEIPT must be an event id"; exit 1; }

q() {  # $1 = label, $2 = SQL; prints the exception text the session ended with
  local body; body=$(jq -n --arg q "$2" '{query:$q}')
  curl -sS -X POST -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H "Content-Type: application/json" \
    --data "$body" "https://api.supabase.com/v1/projects/$REF/database/query" > "conc-$1.json" || true
  grep -o 'CF-CONC-[A-Z0-9]* [^"\\]*' "conc-$1.json" | head -1 > "conc-$1.txt" || true
  [ -s "conc-$1.txt" ] || head -c 600 "conc-$1.json" > "conc-$1.txt"
}
wrap() {  # $1 = DO body; the transaction always rolls back
  printf "begin;\nset local statement_timeout = '60s';\ndo \$cfc\$ declare v jsonb; t0 timestamptz := clock_timestamp(); begin\n%s\nend \$cfc\$;\nrollback;\n" "$1"
}
receipt_sql="coalesce(${RECEIPT:-null}, (select max(x.id) from pipeline.admin_control_events x where x.detail->>'contract' = 'pilot_write_v1'))"

# T1
q t1a "$(wrap "v := security.pilot_write_validator_run_v1('qualify'); perform pg_sleep($HOLD); raise exception 'CF-CONC-T1A % ms=%', v->>'state', round(extract(epoch from clock_timestamp() - t0) * 1000);")" &
pa=$!
sleep 2
q t1b "$(wrap "v := security.pilot_write_validator_run_v1('qualify'); raise exception 'CF-CONC-T1B % ms=%', coalesce(v->>'code', v->>'state'), round(extract(epoch from clock_timestamp() - t0) * 1000);")"
wait $pa
q t1c "$(wrap "v := security.pilot_write_validator_run_v1('qualify'); raise exception 'CF-CONC-T1C % ms=%', coalesce(v->>'code', v->>'state'), round(extract(epoch from clock_timestamp() - t0) * 1000);")"

# T2
q t2a "$(wrap "v := security.pilot_write_validate_v1($receipt_sql, 0, false); perform pg_sleep($HOLD); raise exception 'CF-CONC-T2A % ms=%', v->>'state', round(extract(epoch from clock_timestamp() - t0) * 1000);")" &
pa=$!
sleep 2
q t2b "$(wrap "v := security.pilot_write_validate_v1($receipt_sql, 0, false); raise exception 'CF-CONC-T2B % ms=%', v->>'state', round(extract(epoch from clock_timestamp() - t0) * 1000);")"
wait $pa

ms() { grep -o 'ms=[0-9]*' "conc-$1.txt" | cut -d= -f2; }
fail=0
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; fail=1; fi; }
for t in t1a t1b t1c t2a t2b; do echo "$t: $(cat conc-$t.txt)"; done
check "T1 A ran"                         'grep -q "CF-CONC-T1A done" conc-t1a.txt'
check "T1 B refused RUN_IN_PROGRESS"     'grep -q "CF-CONC-T1B RUN_IN_PROGRESS" conc-t1b.txt'
check "T1 B did not wait"                '[ -n "$(ms t1b)" ] && [ "$(ms t1b)" -lt 2000 ]'
check "T1 C ran after A ended"           'grep -q "CF-CONC-T1C done" conc-t1c.txt'
check "T2 A validated"                   'grep -Eq "CF-CONC-T2A (valid|invalid|cannot_validate|recovered|superseded_by_newer_valid) " conc-t2a.txt'
check "T2 B validated"                   'grep -Eq "CF-CONC-T2B (valid|invalid|cannot_validate|recovered|superseded_by_newer_valid) " conc-t2b.txt'
check "T2 B waited for A"                '[ -n "$(ms t2b)" ] && [ "$(ms t2b)" -ge $(( (HOLD - 3) * 1000 )) ]'
{ echo "### Validator concurrency (all rolled back)"; for t in t1a t1b t1c t2a t2b; do echo "- $t: $(cat conc-$t.txt)"; done; } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
exit $fail
