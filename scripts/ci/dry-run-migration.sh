#!/usr/bin/env bash
# CF-247 S1-Build (Platform Admin 17 Nov 2026 18:25): the rolled-back live dry run of ONE migration file, run by GitHub Actions through the
# Supabase Management API so no person has to answer a confirmation prompt. The file runs inside BEGIN on the project in $REF, then an
# exception (CF-DRYRUN-ROLLED-BACK) ends the transaction, so nothing it did is kept: no history row, no object, no row. The dry run passes only
# when the reply carries that exception (the file and its own post-checks ran to the end); any other error fails it.
# Refuses: a bad file name, a file with its own BEGIN, COMMIT or ROLLBACK, or with CONCURRENTLY (cannot run in a transaction).
# Needs: SUPABASE_ACCESS_TOKEN, REF; argument: the file name under supabase/migrations. Optional: PROBE, one SQL expression whose value is
# printed with the result (it runs after the file, inside the same rolled-back transaction).
set -euo pipefail
FILE="$1"
f="supabase/migrations/$FILE"
if ! [[ "$FILE" =~ ^[0-9]{14}_[a-z0-9_]+\.sql$ ]] || [ ! -f "$f" ]; then echo "::error::Refused file: $FILE"; exit 1; fi
# outside dollar-quoted bodies (a procedure may COMMIT inside its own body)
outside=$(perl -0777 -pe 's/(\$[A-Za-z_]*\$).*?\1//gs' "$f")
if grep -nEi '^\s*(begin|commit|rollback|end)\s*;' <<< "$outside"; then echo "::error::Refused: $FILE ends or opens its own transaction"; exit 1; fi
if grep -nEi '\bconcurrently\b' "$f"; then echo "::error::Refused: $FILE uses CONCURRENTLY, which cannot run in the dry run's transaction"; exit 1; fi
if grep -q 'cf_dryrun' "$f"; then echo "::error::Refused: $FILE contains the dry run's marker"; exit 1; fi
# s1591 (WP0 repo parity): a version already in the live history is not rehearsed: equal recorded statements pass as parity, a different file fails
had=$(scripts/ci/applied-versions.sh "$FILE" | cut -d: -f2)
if [ -n "$had" ]; then
  want=$(md5sum < "$f" | cut -c1-32)
  if [ "$had" = "$want" ]; then echo "::notice::$FILE is already applied live with the same md5 (${want:0:8}): repository parity, nothing to rehearse"; echo "$FILE: parity (already applied, md5 ${want:0:8})" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"; exit 0; fi
  echo "::error::$FILE is already applied (version ${FILE:0:14}) with a different md5 ($had, file $want)"; exit 1
fi
probe="${PROBE:-}"
[ -n "$probe" ] || probe="'no probe'"
# s980: the probe is a read-back, not part of the migration. It runs through EXECUTE inside its own block, so a mistake in it (a wrong name, a
# bracket, a time-out) is printed as PROBE-ERROR and does not fail a dry run whose migration passed.
if grep -q 'cf_probe' <<< "$probe"; then echo "::error::Refused: the probe contains the dry run's probe marker"; exit 1; fi
{
  printf "begin;\nset local statement_timeout = '%s';\n" "${DRYRUN_STATEMENT_TIMEOUT:-60s}"
  cat "$f"
  printf "\n\ndo \$cf_dryrun\$ declare v text; begin\n  begin execute \$cf_probe\$select (%s)::text\$cf_probe\$ into v;\n  exception when others or query_canceled then v := 'PROBE-ERROR: ' || sqlerrm; end;\n  raise exception 'CF-DRYRUN-ROLLED-BACK %%', v; end \$cf_dryrun\$;\nrollback;\n" "$probe"
} > dryrun.sql
jq -n --rawfile q dryrun.sql '{query:$q}' > q.json
code=$(curl -sS -o r.json -w '%{http_code}' -X POST -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H "Content-Type: application/json" \
  --data @q.json "https://api.supabase.com/v1/projects/$REF/database/query")
msg=$(head -c 4000 r.json | tr -d '\n')
if grep -q 'CF-DRYRUN-ROLLED-BACK' r.json; then
  echo "::notice::$FILE dry run passed and was rolled back (md5 $(md5sum < "$f" | cut -c1-8))"
  printf '%s dry run passed, rolled back (md5 %s)\n\n```\n%s\n```\n' "$FILE" "$(md5sum < "$f" | cut -c1-8)" "$msg" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
  echo "$msg"
  if grep -q 'PROBE-ERROR' r.json; then echo "::warning::$FILE passed; its probe failed (printed above as PROBE-ERROR)"; fi
  exit 0
fi
echo "::error::$FILE dry run failed (HTTP $code): ${msg:0:800}"
printf '%s dry run FAILED (HTTP %s)\n\n```\n%s\n```\n' "$FILE" "$code" "$msg" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
exit 1
