#!/usr/bin/env bash
# Guards: Engine-AdmissionDecisionConsolidation and Engine-NoDecisionRequeue (Platform Admin, 14 Dec 2026, PC-V73-20261214-25 and -26), G2, G3,
# "nothing is dropped or deleted by an applied migration".
# Real isolated PostgreSQL only (never a Supabase project): PGHOST/PGPORT/PGUSER point at a scratch server. Builds two throwaway databases from the
# same stubs: "before" (s1954 as live: tick, diagnosis, trace) and "after" (the same, then migration 20261217140000 in one transaction). Runs the
# same frozen cases on both and compares each line with expected.tsv; checks the shared registration match against the intake writer's own text;
# checks concurrency, rollback and a bounded load. Every SQL error fails the run. No AI call, no network.
set -euo pipefail
cd "$(dirname "$0")"
ROOT=$(cd ../../.. && pwd)
M=$ROOT/supabase/migrations/20261217140000_cf247_s1955_engine_admission_decision_consolidation.sql
P="psql -v ON_ERROR_STOP=1 -q -X"
$P -d postgres <<'SQL'
do $g$ begin
  if inet_server_addr() is not null and host(inet_server_addr()) not in ('127.0.0.1', '::1') then raise exception 'local database only'; end if;
  if exists (select 1 from pg_namespace where nspname = 'supabase_migrations') and exists (select 1 from pg_roles where rolname = 'supabase_admin') then
    raise exception 'refusing a Supabase project database'; end if;
end $g$;
SQL
WORK=$(mktemp -d)
cleanup() { local code=$?; trap - EXIT; [ -n "${S1955_KEEP:-}" ] || { $P -d postgres -c "drop database if exists g_s1955_before" -c "drop database if exists g_s1955_after" >/dev/null || code=1; }; rm -rf "$WORK"; exit "$code"; }
trap cleanup EXIT
python3 -I extract.py "$ROOT" > "$WORK/before.sql"
build() {
  $P -d postgres -c "drop database if exists g_s1955_$1" -c "create database g_s1955_$1" >/dev/null
  $P -d g_s1955_$1 -f stubs.sql >/dev/null
  $P -d g_s1955_$1 -f "$WORK/before.sql" >/dev/null
  [ "$($P -d g_s1955_$1 -Atc "select md5(prosrc) from pg_proc where oid = 'security.admit_ready_tick_v1()'::regprocedure")" = 482f964846bc5776860e735c763bb2e4 ] || { echo "before tick is not the s1954 body"; exit 1; }
  if [ "$1" = after ]; then $P -d g_s1955_after -1 -f "$M" >/dev/null; fi
  $P -d g_s1955_$1 -f scenarios.sql >/dev/null
}
build before
build after
echo "after: tick md5 $($P -d g_s1955_after -Atc "select md5(prosrc) from pg_proc where oid = 'security.admit_ready_tick_v1()'::regprocedure"), diagnosis md5 $($P -d g_s1955_after -Atc "select md5(prosrc) from pg_proc where oid = 'security.admission_item_diagnose_v1(bigint)'::regprocedure")"
fail=0
q() { $P -d "g_s1955_$1" -Atc "$2"; }

# 1. the same frozen cases, before and after
printf '%s\t%s\t%s\n' case before after > "$WORK/got.tsv"
while IFS=$'\t' read -r kind name _rest; do
  [ -z "$kind" ] || [ "${kind:0:1}" = '#' ] || [ "$kind" = kind ] && continue
  fn=$([ "$kind" = case ] && echo run_case || ([ "$kind" = identity ] && echo identity_case || echo sequence_case))
  b=$(q before "select fixture.$fn('$name')"); a=$(q after "select fixture.$fn('$name')")
  printf '%s\t%s\t%s\n' "$name" "$b" "$a" >> "$WORK/got.tsv"
done < expected.tsv
awk -F'\t' 'NR>1 && $1 !~ /^#/ && $1 != "kind" {print $2 "\t" $3 "\t" $4}' expected.tsv > "$WORK/want.tsv"
tail -n +2 "$WORK/got.tsv" > "$WORK/got_body.tsv"
if diff -u "$WORK/want.tsv" "$WORK/got_body.tsv"; then echo "PASS frozen cases: $(wc -l < "$WORK/got_body.tsv") cases, before and after as expected"; else echo "FAIL frozen cases differ from expected.tsv"; fail=1; fi
sed "s/^/  /" "$WORK/got.tsv"

# 2. the shared match is the intake writer's own rule (its text from migration s1737, run as a function over the same codes)
python3 -I - "$ROOT" > "$WORK/writer_match.sql" <<'PY'
import sys
s = open(sys.argv[1] + '/supabase/migrations/20261213147500_cf247_s1737_d74_downstream_requests.sql', encoding='utf-8').read()
a = s.index("      with printed_code as materialized (\n") + len("      with printed_code as materialized (\n")
body = s[a:s.index("      ), candidates as (", a)]
assert body.count("upper(result.output->>'cricos')") == 1
print("create function fixture.writer_match(p_provider uuid, p_code text) returns setof uuid language sql stable as $w$\n"
      + body.replace("upper(result.output->>'cricos')", "upper(p_code)") + "$w$;")
PY
$P -d g_s1955_after -f "$WORK/writer_match.sql" >/dev/null
PAR=$(q after "select count(*) from (values ('AAA111'),('aaa111'),(' AAA111'),('BBB222'),('DUP999'),('INA000'),('OTH900'),(''),(null)) c(code),
  (values (fixture.k('P')),(fixture.k('P2'))) p(id)
  where array(select x from security.admit_cricos_courses_v1(p.id, c.code) x order by 1) is distinct from array(select x from fixture.writer_match(p.id, c.code) x order by 1)")
if [ "$PAR" = 0 ]; then echo "PASS shared registration match equals the intake writer's own rule on 18 code and university pairs"; else echo "FAIL shared match differs from the writer's rule on $PAR pairs"; fail=1; fi

# 3. concurrency: a second run while one holds the tick's lock changes nothing
q after "select fixture.reset(); select fixture.row(2); select fixture.item();" >/dev/null
S0=$(q after "select md5(string_agg(to_jsonb(i)::text, ',' order by id)) from pipeline.admit_ready_items i")
( $P -d g_s1955_after -c "begin; select pg_advisory_xact_lock(hashtext('admit-ready-tick')); select pg_sleep(3); commit;" >/dev/null ) &
sleep 1
R=$(q after "select security.admit_ready_tick_v1()::text")
wait
S1=$(q after "select md5(string_agg(to_jsonb(i)::text, ',' order by id)) from pipeline.admit_ready_items i")
if [ "$R" = '{"ready": {"busy": true}}' ] && [ "$S0" = "$S1" ]; then echo "PASS concurrent run: busy, nothing changed"; else echo "FAIL concurrent run: $R"; fail=1; fi

# 4. an interrupted transaction leaves nothing behind
q after "begin; select security.admit_ready_tick_v1(); rollback;" >/dev/null
S2=$(q after "select md5(string_agg(to_jsonb(i)::text, ',' order by id)) || (select count(*) from pipeline.admit_ready_runs) || (select count(*) from pipeline.admit_stage_trace) from pipeline.admit_ready_items i")
S3=$(q after "select '$S1' || 0 || 0")
if [ "$S2" = "$S3" ]; then echo "PASS rolled-back run: queue, runs and trace unchanged"; else echo "FAIL rolled-back run left changes"; fail=1; fi

# 5. the D74 build key and every security.d74_* body are unchanged by the migration
BK_B=$(q before "select security.d74_build_key_v1()"); BK_A=$(q after "select security.d74_build_key_v1()")
if [ "$BK_B" = "$BK_A" ]; then echo "PASS D74 build key unchanged ($BK_A)"; else echo "FAIL D74 build key moved"; fail=1; fi

# 6. bounded load: the same 300 keys on 100 jobs (no writer decision), four runs, before and after
load() {
  q "$1" "select fixture.reset();
    insert into pipeline.platform_toolset_settings (toolset_key, key, value) values ('pipeline', 'admit.ready_jobs_per_run', '25') on conflict (toolset_key, key) do update set value = excluded.value;
    insert into fixture.writer_rows select ('2' || lpad(j::text, 7, '0') || '-0000-0000-0000-000000000001')::uuid, fixture.k('E1'), n, fixture.k('C1'), null from generate_series(1, 100) j, generate_series(1, 3) n;
    insert into pipeline.admit_ready_items (provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, ordinal, course_id, course_checked, proof_at)
    select fixture.k('P'), ('2' || lpad(j::text, 7, '0') || '-0000-0000-0000-000000000001')::uuid, 'intakes', 2027, fixture.k('E1'), 'proved_row', j * 10 + n, n, fixture.k('C1'), true, now() - make_interval(mins => j)
      from generate_series(1, 100) j, generate_series(1, 3) n;
    insert into pipeline.d74_field_batches (provider_id, job_id, field, reporting_year, created_at)
    select fixture.k('P'), ('2' || lpad(j::text, 7, '0') || '-0000-0000-0000-000000000000')::uuid, 'intakes', 2027, now() - interval '1 day' from generate_series(1, 2000) j;
    insert into pipeline.d74_row_dispositions (batch_id, evidence_id, row_number, course_id, reason)
    select b.id, fixture.k('E1'), 100 + row_number() over (), fixture.k('C2'), 'NATIVE_ROW_REFUSED' from pipeline.d74_field_batches b;" >/dev/null
  for _ in 1 2 3 4; do q "$1" "select fixture.tick()" >/dev/null; done
  q "$1" "select json_build_object('runs_ms', (select json_agg(ms order by id) from pipeline.admit_ready_runs), 'jobs_offered', (select sum(jobs) from pipeline.admit_ready_runs),
    'writer_calls', (select count(*) from fixture.writer_calls), 'distinct_jobs_offered', (select count(distinct job_id) from fixture.writer_calls),
    'states', (select json_object_agg(k, n) from (select state || '/' || coalesce(reason, '-') k, count(*) n from pipeline.admit_ready_items group by 1) x),
    'ready_waiting', (select count(*) from pipeline.admit_ready_items where state = 'ready' and next_at > now()),
    'max_offers', (select max(offers) from pipeline.admit_ready_items), 'admitted', (select count(*) from pipeline.admit_ready_items where state = 'written'),
    'table_bytes', pg_total_relation_size('pipeline.admit_ready_items'))"
}
LB=$(load before); LA=$(load after)
echo "load before: $LB"
echo "load after:  $LA"
python3 -I - "$LB" "$LA" <<'PY' || fail=1
import json, sys
b, a = json.loads(sys.argv[1]), json.loads(sys.argv[2])
ok = a['admitted'] == 0 and a['max_offers'] <= 3 and a['distinct_jobs_offered'] == b['distinct_jobs_offered'] and a['writer_calls'] == b['writer_calls']
print(('PASS' if ok else 'FAIL') + ' bounded load: same jobs and writer calls before and after (%d), no admission, at most 3 offers, %d keys waiting for a new offer; run ms before %s after %s'
      % (a['writer_calls'], a['ready_waiting'], b['runs_ms'], a['runs_ms']))
sys.exit(0 if ok else 1)
PY

[ "$fail" = 0 ] && echo 'ALL PASS' || { echo 'FAILED'; exit 1; }
