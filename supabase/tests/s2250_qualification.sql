-- Guards: CF-247 s2250 Validator-OnDemandReceipts, the qualification as its own step (COORD-S1 release 456 section 1). Run after both parts of the
-- migration (20261217230580, 20261217230590), then rolled back. The same call is made for real, once, right after the merge.
--   (A) after the migration alone the validator is not qualified: a batch run is refused by name and judges nothing;
--   (B) security.pilot_write_validator_run_v1('qualify') passes every case, the three new ones included, for the validator as it is now, inside the
--       60 s of the rehearsal's own limit; no synthetic receipt, fixture row or outcome is left, and no setting moved;
--   (C) after it a batch run is allowed again and judges receipts;
--   (D) the report of the pack reads the same latest outcomes as the whole-table view, for the receipts of the last day;
--   (E) the D74 build key and the active jobs have not moved.
-- Ends with CF-DBTEST-PASSED and the figures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '60s';  -- fixed: the limit the in-migration qualification ran past

do $t$
declare
  v jsonb; q pipeline.pilot_write_validator_qualifications%rowtype; b jsonb; v_t timestamptz; v_ms int; v_batch_ms int; v_report_ms int; v_ids bigint[]; v_diff int; v_n int; v_set text; v_new int;
  v_key text := security.d74_build_key_v1(); v_cron int := (select count(*) from cron.job where active);
  c_since constant timestamptz := now() - interval '1 day';  -- fixed: a day of receipts is enough to compare the two readings
begin
  select md5(string_agg(s.key || '=' || s.value::text, ',' order by s.key)) into v_set from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline';
  -- (A)
  v := security.pilot_write_validator_run_v1('batch', 1);
  if v->>'code' is distinct from 'NOT_QUALIFIED' then raise exception 's2250 (A): a batch ran on a validator that is not qualified: %', left(v::text, 400); end if;
  -- (B)
  v_t := clock_timestamp();
  v := security.pilot_write_validator_run_v1('qualify');
  v_ms := round(extract(epoch from clock_timestamp() - v_t) * 1000);
  select * into q from pipeline.pilot_write_validator_qualifications x where x.id = (v->'result'->>'qualification_id')::bigint;
  if q.verdict is distinct from 'pass' or q.failed <> 0 or q.validator_md5 is distinct from security.pilot_write_validator_md5_v1() or v->>'state' is distinct from 'done' then
    raise exception 's2250 (B): not qualified: % of %, state %, failed %', q.passed, q.cases, v->>'state', left((v->'result'->'failed_cases')::text, 1500); end if;
  select count(*) into v_new from jsonb_array_elements(q.results) c
   where c->>'case' in ('completed_from_signed_read', 'copy_of_another_university', 'no_course_named') and (c->>'pass')::boolean;
  if v_new <> 3 then raise exception 's2250 (B): the new cases are not all in the pack: %', v_new; end if;
  if exists (select 1 from pipeline.admin_control_events e where e.area = 'validator_qualification' and e.created_at >= now())
     or exists (select 1 from pipeline.pilot_write_validator_fixtures) or exists (select 1 from pipeline.pilot_write_validator_key_fixtures) then
    raise exception 's2250 (B): the qualification left something behind'; end if;
  if v_set is distinct from (select md5(string_agg(s.key || '=' || s.value::text, ',' order by s.key)) from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline') then
    raise exception 's2250 (B): a setting moved'; end if;
  -- (C)
  v_t := clock_timestamp();
  b := security.pilot_write_validator_run_v1('batch', 5);
  v_batch_ms := round(extract(epoch from clock_timestamp() - v_t) * 1000);
  if not coalesce((b->>'ok')::boolean, false) or b->>'state' is distinct from 'done' then raise exception 's2250 (C): the batch did not run after the qualification: %', left(b::text, 400); end if;
  -- (D)
  v_t := clock_timestamp();
  v := security.pilot_write_outcomes_report_v1(c_since);
  v_report_ms := round(extract(epoch from clock_timestamp() - v_t) * 1000);
  select array_agg(x.id) into v_ids from pipeline.admin_control_events x
   where x.created_at >= c_since and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1');
  select count(*), count(*) filter (where o.id is distinct from l.id) into v_n, v_diff
    from unnest(v_ids) i(id)
    left join pipeline.pilot_write_outcomes_latest_v1 l on l.receipt_event_id = i.id and l.receipt_event_id = any (v_ids)
    left join lateral (select w.id from pipeline.pilot_write_outcomes w where w.receipt_event_id = i.id order by w.id desc limit 1) o on true;
  if v_diff <> 0 or (v->>'receipts')::int is distinct from v_n then raise exception 's2250 (D): the report reads other outcomes than the view: % of %, report %', v_diff, v_n, v->>'receipts'; end if;
  -- (E)
  if security.d74_build_key_v1() is distinct from v_key or (select count(*) from cron.job where active) <> v_cron then raise exception 's2250 (E): the D74 build key or the active jobs moved'; end if;
  raise exception 'CF-DBTEST-PASSED s2250 qualification: % of % cases in % ms; batch refused before, % validated after in % ms; report % ms over % receipts, 0 different; live missing %',
    q.passed, q.cases, v_ms, b->>'validated', v_batch_ms, v_report_ms, v_n, left(q.live_missing_by_area::text, 600);
end $t$;
