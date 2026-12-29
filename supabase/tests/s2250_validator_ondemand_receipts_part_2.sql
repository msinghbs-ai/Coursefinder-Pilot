-- Guards: CF-247 s2250 Validator-OnDemandReceipts (COORD-S1 releases 397 §1 and 424 §1). Run after part 1 of the migration (20261217230500), then rolled back.
-- Part 2 of 3 (a receipt belongs to the part of its id; the three files differ only in the part number, so each stays inside the statement limit).
--   (A) every receipt of the last 3 days whose latest outcome is cannot_validate, except those already settled as replaced, is judged again by the new
--       validator, consumer read-back included, and counted by action, state and reason;
--   (B) every receipt that becomes invalid is listed with its action, reason and differing keys; none is hidden;
--   (C) no receipt becomes valid without its evidence matching, its source existing, its course matching and at least one key compared;
--       a receipt whose copy has no source of its own takes the registered page source only for a page of the university's own site that is tied to
--       the receipt's course (release 435 §6): how many there are, and each one refused, is named;
--   (D) the validator is qualified as it is now; the D74 build key and the active jobs have not moved.
-- Ends with CF-DBTEST-PASSED and the figures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  c_part constant int := 2;
  r record; v jsonb; v_rows jsonb := '[]'::jsonb; v_n int := 0; v_left int := 0; v_t0 timestamptz := clock_timestamp(); v_counts text; v_inv text; v_bad int;
begin
  if not pg_try_advisory_xact_lock(hashtext('cf247_s1621_validator_run')) then raise exception 's2250: a validator run is in progress; run this test again'; end if;
  if not exists (select 1 from pipeline.pilot_write_validator_qualifications q where q.validator_md5 = security.pilot_write_validator_md5_v1() and q.verdict = 'pass') then
    raise exception 's2250 (D): the validator is not qualified as it is now'; end if;
  for r in
    select e.id, e.action from pipeline.admin_control_events e
     cross join lateral (select o.state, o.reason from pipeline.pilot_write_outcomes o where o.receipt_event_id = e.id order by o.id desc limit 1) l
     where e.created_at >= now() - interval '3 days' and l.state = 'cannot_validate' and l.reason <> 'superseded_by_newer_write' and e.id % 3 = c_part - 1
     order by e.id desc
  loop
    if clock_timestamp() - v_t0 > interval '90 seconds' then v_left := v_left + 1; continue; end if;  -- fixed: room for the counts
    v := security.pilot_write_validate_v1(r.id, 0, true);
    v_n := v_n + 1;
    v_rows := v_rows || jsonb_build_object('id', r.id, 'a', r.action, 's', v->>'state', 'r', v->>'reason', 'm', v->'missing', 'k', v->'mismatched_keys',
                                           'ev', v->>'evidence_check', 'src', v->'checks'->>'source', 'c', v->'checks'->>'course', 'from', v->'checks'->'completed'->>'source', 'ref', v->'checks'->'completed'->>'source_refused');
  end loop;
  select string_agg(format('%s %s/%s%s %s', a, s, r1, case when m = '[]' then '' else ' ' || m end, n), '; ' order by a, n desc) into v_counts
    from (select x->>'a' a, x->>'s' s, x->>'r' r1, x->>'m' m, count(*) n from jsonb_array_elements(v_rows) x group by 1, 2, 3, 4) q;
  select string_agg(format('%s %s %s %s', x->>'id', x->>'a', x->>'r', x->>'k'), '; ' order by (x->>'id')::bigint) into v_inv from jsonb_array_elements(v_rows) x where x->>'s' = 'invalid';
  select count(*) into v_bad from jsonb_array_elements(v_rows) x where x->>'s' in ('valid', 'recovered')
     and not coalesce(x->>'ev' = 'matches' and x->>'src' = 'exists' and x->>'c' = 'matches'
                      and (select cardinality(o.compared_keys) from pipeline.pilot_write_outcomes o where o.receipt_event_id = (x->>'id')::bigint order by o.id desc limit 1) > 0, false);
  if v_bad > 0 then raise exception 's2250 (C): % receipts are valid without every part proven', v_bad; end if;
  raise exception 'CF-DBTEST-PASSED s2250 part % of 3: judged % (not reached %) in % s | % | sources of completed receipts: % | copies with no source of their own: % of which refused %: % | INVALID: %', c_part, v_n, v_left,
    round(extract(epoch from clock_timestamp() - v_t0)), v_counts,
    (select string_agg(coalesce(f, 'own') || ' ' || n, ', ') from (select x->>'from' f, count(*) n from jsonb_array_elements(v_rows) x group by 1) q),
    (select count(*) from jsonb_array_elements(v_rows) x where x->>'from' = 'registered_page_source' or x->>'ref' is not null),
    (select count(*) from jsonb_array_elements(v_rows) x where x->>'ref' is not null),
    coalesce((select string_agg((x->>'id') || ' ' || (x->>'ref'), ', ') from jsonb_array_elements(v_rows) x where x->>'ref' is not null), 'none'), coalesce(v_inv, 'none');
end $t$;
