-- Guards: CF-247 s2250 Validator-OnDemandReceipts, the receipts judged again and again (COORD-S1 release 397 §1, second item). Part 2 of 2: half of
-- the receipts (by their number), so one run keeps inside one API answer. Run after part 1 of the
-- migration (20261217230580), then rolled back.
--   (A) every receipt inside validator.lookback_days whose latest outcome is invalid is judged again, after the later receipts that replaced its row or its
--       course's address (so a later write can count as valid), and counted by table and outcome: replaced by a later write, or still invalid;
--   (B) every one still invalid is listed for S1-Acceptance;
--   (C) no receipt is called replaced without naming the later receipt, and that receipt is newer and not itself invalid;
--   (D) the batch no longer takes a settled receipt: with every receipt due, none of them is among the due ones.
-- Ends with CF-DBTEST-PASSED and the figures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  c_part constant int := 2;  -- fixed: which half this file judges
  r record; v jsonb; v_rows jsonb := '[]'::jsonb; v_t0 timestamptz := clock_timestamp(); v_times text := ''; v_counts text; v_inv text; v_bad int; v_left int := 0; v_later int := 0;
  v_ids bigint[]; v_settled bigint[]; v_again int; v_days int := security.pipeline_num_v1('validator.lookback_days', 14)::int;
begin
  if not pg_try_advisory_xact_lock(hashtext('cf247_s1621_validator_run')) then raise exception 's2250: a validator run is in progress; run this test again'; end if;
  select array_agg(e.id) into v_ids from pipeline.admin_control_events e
   cross join lateral (select o.state from pipeline.pilot_write_outcomes o where o.receipt_event_id = e.id order by o.id desc limit 1) l
   where e.created_at >= now() - make_interval(days => v_days) and l.state = 'invalid' and e.id % 2 = c_part - 1;
  -- the newest later link receipt of each course, and every later receipt that names one of the rows among those it replaced, first
  for r in
    with inv as materialized (select e.id, e.area, e.detail->>'course_id' course_id, e.detail->>'table' tbl, e.detail->>'row_id' row_id from pipeline.admin_control_events e where e.id = any (v_ids)),
    w as materialized (select x.id, x.area, x.detail->>'course_id' course_id, case when jsonb_typeof(x.detail->'superseded_row_ids') = 'array' then x.detail->'superseded_row_ids' end old_rows
                         from pipeline.admin_control_events x
                        where x.created_at >= now() - make_interval(days => v_days) and x.detail->>'contract' = 'pilot_write_v1')
    select q.id from (
    (select distinct on (e.course_id) w.id from inv e join w on w.area = 'course_links' and w.id > e.id and w.course_id = e.course_id
      where e.tbl in ('catalogue.courses', 'catalogue.course_links') order by e.course_id, w.id desc)
    union
    select w.id from w join inv e on w.old_rows is not null and w.area = e.area and w.id > e.id and w.old_rows ? e.row_id) q order by q.id desc
  loop
    if clock_timestamp() - v_t0 > interval '60 seconds' then v_left := v_left + 1; continue; end if;  -- fixed: room for the replaced receipts
    perform security.pilot_write_validate_v1(r.id, 0, true); v_later := v_later + 1;
  end loop;
  v_times := 'later ' || round(extract(epoch from clock_timestamp() - v_t0));
  for r in select e.id, e.action, e.detail->>'table' tbl from pipeline.admin_control_events e where e.id = any (v_ids) order by e.id loop
    v := security.pilot_write_validate_v1(r.id, 0, true);
    v_rows := v_rows || jsonb_build_object('id', r.id, 'a', r.action, 't', r.tbl, 's', v->>'state', 'r', v->>'reason', 'k', v->'mismatched_keys');
  end loop;
  v_times := v_times || ', again ' || round(extract(epoch from clock_timestamp() - v_t0));
  select string_agg(format('%s %s/%s %s', t, s, r1, n), '; ' order by t, n desc) into v_counts
    from (select x->>'t' t, x->>'s' s, x->>'r' r1, count(*) n from jsonb_array_elements(v_rows) x group by 1, 2, 3) q;
  select string_agg(format('%s %s %s %s', x->>'id', x->>'t', x->>'r', x->>'k'), '; ' order by (x->>'id')::bigint) into v_inv from jsonb_array_elements(v_rows) x where x->>'s' = 'invalid';
  select count(*) filter (where o.superseded_by_event_id is null or o.superseded_by_event_id <= o.receipt_event_id
                             or coalesce((select z.state from pipeline.pilot_write_outcomes z where z.receipt_event_id = o.superseded_by_event_id order by z.id desc limit 1), '') = 'invalid'),
         array_agg(o.receipt_event_id)
    into v_bad, v_settled
    from jsonb_array_elements(v_rows) x
    cross join lateral (select * from pipeline.pilot_write_outcomes o where o.receipt_event_id = (x->>'id')::bigint order by o.id desc limit 1) o
   where o.state = 'superseded_by_newer_valid' or o.reason = 'superseded_by_newer_write';
  if v_bad > 0 then raise exception 's2250 (C): % receipts are called replaced without a sound later receipt', v_bad; end if;
  -- (D) one small batch over the oldest receipts, every receipt due
  update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'validator.revalidate_hours';
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'validator.batch_oldest_share';
  select max(o.id) into v_again from pipeline.pilot_write_outcomes o;
  v := security.pilot_write_validate_batch_v1(60);
  if exists (select 1 from pipeline.pilot_write_outcomes o where o.id > v_again and o.receipt_event_id = any (v_settled)) then
    raise exception 's2250 (D): the batch judged a settled receipt again'; end if;
  raise exception 'CF-DBTEST-PASSED s2250 replaced receipts, part % of 2: % invalid before; % later receipts judged first (not reached %); % s (%) | % | batch of % took none of the % settled | STILL INVALID: %',
    c_part, cardinality(v_ids), v_later, v_left, round(extract(epoch from clock_timestamp() - v_t0)), v_times, v_counts, v->>'validated', cardinality(v_settled), coalesce(v_inv, 'none');
end $t$;
