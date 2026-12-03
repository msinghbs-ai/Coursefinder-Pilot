#!/usr/bin/env bash
# CF-247 s1561 (P0 INCIDENT 20261203-1014, Platform Admin 11:05 "no rehearsals during bulk work"): read the database load gate before a rehearsal or
# a pull request dry run. Argument: rehearsal (also red while a bulk re-capture runs) or job (load only; pull request dry runs).
# Exit 0 when green (or when the gate is not installed yet), 3 when red; the reasons are printed and added to the summary.
# Needs: SUPABASE_ACCESS_TOKEN, REF.
set -uo pipefail
FOR="${1:-rehearsal}"; case "$FOR" in rehearsal|job) ;; *) echo "::error::load-gate.sh: unknown gate $FOR"; exit 2;; esac
jq -n --arg q "select security.load_gate_v1('$FOR') as g" '{query:$q}' > gate-q.json
code=$(curl -sS -o gate-r.json -w '%{http_code}' -X POST -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H "Content-Type: application/json" \
       --data @gate-q.json "https://api.supabase.com/v1/projects/$REF/database/query")
if grep -q 'load_gate_v1' gate-r.json && grep -qi 'does not exist' gate-r.json; then echo "::notice::Load gate not installed yet; going ahead"; exit 0; fi
if [ "$code" -lt 200 ] || [ "$code" -ge 300 ]; then
  echo "::warning::Load gate unreadable (HTTP $code): $(head -c 300 gate-r.json | tr -d '\n')"; echo "LOAD GATE UNREADABLE (HTTP $code)" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"; exit 3
fi
green=$(jq -r '.[0].g.green // false' gate-r.json)
reasons=$(jq -r '.[0].g.reasons // [] | join("; ")' gate-r.json)
if [ "$green" = "true" ]; then echo "Load gate green"; echo "Load gate: green" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"; exit 0; fi
echo "::warning::Load gate red: $reasons"; echo "LOAD GATE RED: $reasons" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"; exit 3
