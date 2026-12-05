-- CF-247 s1664 integration fixture (COORD-20261206-201; validator v10). Run by scripts/ci/db-test.sh inside one transaction that always ends in an
-- exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: the qualification pack passes on v10.
-- T2: live value_differs invalids whose newest later receipt on the same row carries the differing field with the row's value (and is not invalid)
--     are now cannot_validate / superseded_by_newer_write, naming that receipt.
-- T3: a batch run takes the oldest unjudged receipt within the lookback (it gets an outcome in that run), not only the newest.
-- T4: the write switches stay 0.

do $t1$
declare r jsonb;
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v10%' then
    raise exception 'T1.0 validate_v1 is not v10';
  end if;
  r := security.pilot_write_validator_qualify_v1(null);
  if r->>'verdict' is distinct from 'pass' then raise exception 'T1.1 qualification failed: %', r->'failed_cases'; end if;
end $t1$;

do $t2$
declare s record; v jsonb; n int := 0;
begin
  for s in
    select distinct on (o.receipt_event_id) o.receipt_event_id ev
      from pipeline.pilot_write_outcomes o
     where o.run_id >= 205 and o.state = 'invalid' and o.reason = 'value_differs' and o.action in ('course_url_set', 'course_link_update')
     order by o.receipt_event_id limit 3
  loop
    v := security.pilot_write_validate_v1(s.ev, 0, false);
    if (v->>'state') || '/' || (v->>'reason') is distinct from 'cannot_validate/superseded_by_newer_write' then
      raise exception 'T2.1 receipt % gave %/% (checks %)', s.ev, v->>'state', v->>'reason', v->'checks';
    end if;
    if not exists (select 1 from pipeline.pilot_write_outcomes o where o.receipt_event_id = s.ev and o.superseded_by_event_id > s.ev and o.id = (v->>'outcome_id')::bigint) then
      raise exception 'T2.2 receipt % names no newer receipt', s.ev;
    end if;
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'T2.0 no live value_differs invalid met the preconditions; the case was not exercised'; end if;
end $t2$;

do $t3$
declare v_oldest bigint; r jsonb;
begin
  select x.id into v_oldest from pipeline.admin_control_events x
   where x.created_at >= now() - make_interval(days => security.pipeline_num_v1('validator.lookback_days', 14)::int)
     and (x.detail->>'contract' = 'pilot_write_v1' or x.action = 'pilot_write_v1')
     and not exists (select 1 from pipeline.pilot_write_outcomes o where o.receipt_event_id = x.id
                       and o.validated_at > now() - make_interval(hours => security.pipeline_num_v1('validator.revalidate_hours', 24)::int))
   order by x.id asc limit 1;
  if v_oldest is null then raise exception 'T3.0 nothing due; the case was not exercised'; end if;
  r := security.pilot_write_validator_run_v1('batch', 10);
  if r->>'state' is distinct from 'done' then raise exception 'T3.1 batch run is %: %', r->>'state', r; end if;
  if not exists (select 1 from pipeline.pilot_write_outcomes o where o.receipt_event_id = v_oldest and o.run_id = (r->>'run')::bigint)
     and coalesce((r->'result'->>'deferred')::int, 0) = 0 then
    raise exception 'T3.2 the oldest due receipt % was not taken by the batch (result %)', v_oldest, r->'result';
  end if;
end $t3$;

do $t4$
begin
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'T4.1 a validator write switch is on';
  end if;
end $t4$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1664 (T1 qualification pack on v10, T2 overwritten writes superseded_by_newer_write, T3 batch takes the oldest due receipt, T4 switches off)'; end $done$;
