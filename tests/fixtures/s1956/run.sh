#!/usr/bin/env bash
# Guards: Engine-AdmissionSingleQueue items 7 and 8 (Platform Admin by name, 14 Dec 2026 22:55 AEDT); G2; "nothing is dropped or deleted by an applied migration".
# Real isolated PostgreSQL only (never a Supabase project). Builds the s1955 fixture twice ("before": s1954 then s1955; "after": the same, then
# migration 20261217150000) and compares each case line with expected.tsv. No AI call, no network.
set -euo pipefail
cd "$(dirname "$0")"
ROOT=$(cd ../../.. && pwd)
P="psql -v ON_ERROR_STOP=1 -q -X"
$P -d postgres -c "do \$g\$ begin if exists (select 1 from pg_namespace where nspname = 'supabase_migrations') and exists (select 1 from pg_roles where rolname = 'supabase_admin') then raise exception 'refusing a Supabase project database'; end if; end \$g\$;"
WORK=$(mktemp -d)
trap 'code=$?; $P -d postgres -c "drop database if exists g_s1956_before" -c "drop database if exists g_s1956_after" >/dev/null || true; rm -rf "$WORK"; exit $code' EXIT
python3 -I ../s1955/extract.py "$ROOT" > "$WORK/before.sql"
build() {
  $P -d postgres -c "drop database if exists g_s1956_$1" -c "create database g_s1956_$1" >/dev/null
  $P -d g_s1956_$1 -f ../s1955/stubs.sql -f stubs.sql -f "$WORK/before.sql" >/dev/null
  $P -d g_s1956_$1 -1 -f "$ROOT/supabase/migrations/20261217140000_cf247_s1955_engine_admission_decision_consolidation.sql" >/dev/null
  if [ "$1" = after ]; then $P -d g_s1956_after -1 -f "$ROOT/supabase/migrations/20261217150000_cf247_s1956_engine_admission_single_queue_rc1.sql" >/dev/null; fi
  $P -d g_s1956_$1 -f ../s1955/scenarios.sql -f cases.sql >/dev/null
}
build before; build after
fail=0
printf '%s\t%s\t%s\n' case before after > "$WORK/got.tsv"
for c in t1_proof_wait_trace t2_retry_trace r1_missing_after_admitted f1_changed f2_identical f3_switch_off f4_per_session; do
  b=$($P -d g_s1956_before -Atc "select fixture.s1956_case('$c')"); a=$($P -d g_s1956_after -Atc "select fixture.s1956_case('$c')")
  printf '%s\t%s\t%s\n' "$c" "$b" "$a" >> "$WORK/got.tsv"
done
grep -v '^#' expected.tsv > "$WORK/want.tsv" || true
if diff -u "$WORK/want.tsv" <(tail -n +2 "$WORK/got.tsv"); then echo "PASS s1956 cases as expected"; else echo "FAIL s1956 cases differ from expected.tsv"; fail=1; fi
sed 's/^/  /' "$WORK/got.tsv"
BK_B=$($P -d g_s1956_before -Atc "select security.d74_build_key_v1()"); BK_A=$($P -d g_s1956_after -Atc "select security.d74_build_key_v1()")
[ "$BK_B" = "$BK_A" ] && echo "PASS D74 build key unchanged" || { echo "FAIL D74 build key moved"; fail=1; }
[ "$fail" = 0 ] && echo 'ALL PASS' || { echo FAILED; exit 1; }
