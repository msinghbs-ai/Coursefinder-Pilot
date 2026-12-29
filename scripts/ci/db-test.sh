#!/usr/bin/env bash
# CF-247 s1623 (S2-Dev-C, COORD-20261204-121 (3)): a rolled-back integration test against the Pilot, through the Supabase Management API, so no
# person answers a confirmation prompt. The named migration files (optional; not yet applied, in this order) and then the test file under
# supabase/tests run inside one BEGIN; the test's last block raises CF-DBTEST-PASSED, which ends the transaction, so nothing is kept: no history
# row, no object, no row. The test passes only when the reply carries that marker; any other error fails it.
# Refuses: a bad file name, a file with its own BEGIN, COMMIT or ROLLBACK, CONCURRENTLY, or a test without the marker. Same rules as
# dry-run-migration.sh, which it mirrors.
# Needs: SUPABASE_ACCESS_TOKEN, REF. Arguments: the test file name under supabase/tests, then any migration file names under supabase/migrations.
set -euo pipefail
TEST="$1"; shift || true
t="supabase/tests/$TEST"
if ! [[ "$TEST" =~ ^[a-z0-9_]+\.sql$ ]] || [ ! -f "$t" ]; then echo "::error::Refused test: $TEST"; exit 1; fi
if ! grep -q "raise exception 'CF-DBTEST-PASSED" "$t"; then echo "::error::Refused: $TEST does not end by raising CF-DBTEST-PASSED"; exit 1; fi
files=()
for m in "$@"; do
  f="supabase/migrations/$m"
  if ! [[ "$m" =~ ^[0-9]{14}_[a-z0-9_]+\.sql$ ]] || [ ! -f "$f" ]; then echo "::error::Refused file: $m"; exit 1; fi
  files+=("$f")
done
for f in "${files[@]}" "$t"; do
  outside=$(perl -0777 -pe 's/(\$[A-Za-z_]*\$).*?\1//gs' "$f")
  if grep -nEi '^\s*(begin|commit|rollback|end)\s*;' <<< "$outside"; then echo "::error::Refused: $f ends or opens its own transaction"; exit 1; fi
  if grep -nEi '\bconcurrently\b' "$f"; then echo "::error::Refused: $f uses CONCURRENTLY"; exit 1; fi
done
{
  printf "begin;\nset local statement_timeout = '%s';\n" "${DBTEST_STATEMENT_TIMEOUT:-120s}"
  for f in "${files[@]}"; do cat "$f"; printf '\n\n'; done
  cat "$t"
  printf "\nrollback;\n"
} > dbtest.sql
jq -n --rawfile q dbtest.sql '{query:$q}' > dbtest-q.json
code=$(curl -sS -o dbtest-r.json -w '%{http_code}' -X POST -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H "Content-Type: application/json" \
  --data @dbtest-q.json "https://api.supabase.com/v1/projects/$REF/database/query")
msg=$(head -c 4000 dbtest-r.json | tr -d '\n')
if grep -q 'CF-DBTEST-PASSED' dbtest-r.json; then
  echo "::notice::$TEST passed and was rolled back (test md5 $(md5sum < "$t" | cut -c1-8))"
  printf '%s passed, rolled back (test md5 %s; migrations: %s)\n\n```\n%s\n```\n' "$TEST" "$(md5sum < "$t" | cut -c1-8)" "${*:-none}" "$msg" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
  echo "$msg"
  exit 0
fi
echo "::error::$TEST failed (HTTP $code): ${msg:0:800}"
printf '%s FAILED (HTTP %s)\n\n```\n%s\n```\n' "$TEST" "$code" "$msg" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
exit 1
