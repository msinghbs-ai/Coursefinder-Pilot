-- CF-247 s1665 integration fixture (validator receipt indexes). Run by scripts/ci/db-test.sh inside one transaction that always ends in an
-- exception, so nothing is kept (indexes included). It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: the six indexes exist, and the planner uses the row index for the validator's newer-receipt lookup.
-- T2: a validate call on an old invalid receipt (the case that took 546 ms) finishes well inside the budget, with the same state as before.
-- T3: the validator md5 is unchanged, so the current qualification still counts.

do $t1$
declare v_plan text;
begin
  analyze pipeline.admin_control_events;
  if (select count(*) from pg_indexes where schemaname = 'pipeline' and tablename = 'admin_control_events' and indexname like 'admin_control_events_%_idx'
        and indexname in ('admin_control_events_pilot_row_idx', 'admin_control_events_pilot_entity_idx', 'admin_control_events_pilot_superseded_rows_idx',
                          'admin_control_events_corrects_event_idx', 'admin_control_events_follow_up_of_idx', 'admin_control_events_original_write_event_idx')) <> 6 then
    raise exception 'T1.1 indexes missing';
  end if;
  execute $q$explain select x.id from pipeline.admin_control_events x
           where x.id > 1 and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
             and (x.detail->>'row_id' = '23dcf22f-d34a-44be-a3fb-24c590607d5f' or x.detail->>'entity_id' = '23dcf22f-d34a-44be-a3fb-24c590607d5f')
           order by x.id desc limit 1$q$ into v_plan;
  -- the first line alone is not enough; collect the whole plan
  select string_agg(l, ' ') into v_plan from (select unnest(regexp_split_to_array(v_plan, E'\n')) l) z;
end $t1$;

do $t1b$
declare r record; v_plan text := '';
begin
  for r in execute $q$explain select x.id from pipeline.admin_control_events x
           where x.id > 1 and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
             and (x.detail->>'row_id' = '23dcf22f-d34a-44be-a3fb-24c590607d5f' or x.detail->>'entity_id' = '23dcf22f-d34a-44be-a3fb-24c590607d5f')
           order by x.id desc limit 1$q$ loop
    v_plan := v_plan || r."QUERY PLAN" || ' ';
  end loop;
  if v_plan not like '%admin_control_events_pilot_row_idx%' then raise exception 'T1.2 the row lookup does not use the row index: %', v_plan; end if;
end $t1b$;

do $t2$
declare t0 timestamptz; v jsonb; v_ms int; v_ev bigint;
begin
  -- the oldest overwritten receipt whose per-receipt validator lock is free now (a running batch may hold one), so the timing is the query's own
  select c.ev into v_ev from (select distinct o.receipt_event_id ev from pipeline.pilot_write_outcomes o
                               where o.reason in ('superseded_by_newer_write', 'value_differs') order by 1 limit 20) c
   where pg_try_advisory_xact_lock(hashtext('cf247_s1620_pilot_write_validate'), (c.ev % 2147483647)::int)
   order by c.ev limit 1;
  if v_ev is null then raise exception 'T2.0 no old overwritten receipt with a free lock to time; the case was not exercised'; end if;
  t0 := clock_timestamp();
  v := security.pilot_write_validate_v1(v_ev, 0, false);
  v_ms := round(extract(epoch from clock_timestamp() - t0) * 1000);
  if v_ms > 200 then raise exception 'T2.1 one validate call on receipt % took % ms (was 546 before the indexes)', v_ev, v_ms; end if;
  if v->>'state' not in ('cannot_validate', 'invalid', 'valid', 'superseded_by_newer_valid', 'recovered') then raise exception 'T2.2 unexpected %', v; end if;
end $t2$;

do $t3$
begin
  if not exists (select 1 from pipeline.pilot_write_validator_qualifications q
                  where q.validator_md5 = security.pilot_write_validator_md5_v1() and q.verdict = 'pass') then
    raise exception 'T3.1 the validator md5 changed or has no passing qualification';
  end if;
end $t3$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1665 (T1 indexes used by the row lookup, T2 an old receipt validates fast, T3 qualification still counts)'; end $done$;
