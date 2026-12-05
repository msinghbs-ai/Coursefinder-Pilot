-- CF-247 s1668 integration fixture (COORD-20261206-219 option (b); validator v12). Run by scripts/ci/db-test.sh inside one transaction that always
-- ends in an exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: the qualification pack passes on v12.
-- T2: live follow-ups that name no review item, whose cited receipt on the same row names one, are no longer machine_check_unavailable /
--     no_review_item; checks.review_item_from names the cited receipt.
-- T3: a receipt's own review item still wins (a receipt that names one records no review_item_from).
-- T4: the write switches stay 0.

do $t1$
declare r jsonb;
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v12%' then
    raise exception 'T1.0 validate_v1 is not v12';
  end if;
  r := security.pilot_write_validator_qualify_v1(null);
  if r->>'verdict' is distinct from 'pass' then raise exception 'T1.1 qualification failed: %', r->'failed_cases'; end if;
end $t1$;

do $t2$
declare s record; v jsonb; n int := 0;
begin
  for s in
    select l.ev, (e.detail->>'follow_up_of')::bigint orig
      from (select distinct on (o.receipt_event_id) o.receipt_event_id ev, o.reason, o.checks
              from pipeline.pilot_write_outcomes o
             where o.reason = 'machine_check_unavailable'
             order by o.receipt_event_id, o.id desc) l
      join pipeline.admin_control_events e on e.id = l.ev
      join pipeline.admin_control_events f on f.id = (e.detail->>'follow_up_of')::bigint
     where l.checks->>'machine_check' = 'no_review_item'
       and coalesce(e.detail->>'follow_up_of', '') ~ '^[0-9]+$'
       and coalesce(e.detail->>'review_item_id', '') = ''
       and coalesce(f.detail->>'review_item_id', '') <> ''
       and coalesce(f.detail->>'row_id', f.detail->>'entity_id', '') = coalesce(e.detail->>'row_id', e.detail->>'entity_id', '')
     order by l.ev limit 6
  loop
    v := security.pilot_write_validate_v1(s.ev, 0, true);
    if coalesce(v->>'deferred', 'false') = 'true' then continue; end if;
    if (v->>'reason') = 'machine_check_unavailable' then
      raise exception 'T2.1 follow-up % still machine_check_unavailable (checks %)', s.ev, v->'checks';
    end if;
    if not exists (select 1 from pipeline.pilot_write_outcomes o where o.id = (v->>'outcome_id')::bigint and (o.checks->>'review_item_from')::bigint = s.orig) then
      raise exception 'T2.2 follow-up % does not record review_item_from %', s.ev, s.orig;
    end if;
    n := n + 1;
  end loop;
  if n = 0 then raise exception 'T2.0 no live follow-up without a review item was judged; the case was not exercised'; end if;
end $t2$;

do $t3$
declare s record; v jsonb;
begin
  select l.ev into s
    from (select distinct on (o.receipt_event_id) o.receipt_event_id ev, o.target_table
            from pipeline.pilot_write_outcomes o
           where o.target_table = 'catalogue.course_entry_requirements' and o.reason in ('matches', 'review_item_not_decided', 'machine_check_failed')
           order by o.receipt_event_id desc, o.id desc) l
    join pipeline.admin_control_events e on e.id = l.ev
   where coalesce(e.detail->>'review_item_id', '') <> ''
   order by l.ev desc limit 1;
  if s.ev is null then raise exception 'T3.0 no receipt naming its own review item found'; end if;
  v := security.pilot_write_validate_v1(s.ev, 0, true);
  if coalesce(v->>'deferred', 'false') <> 'true'
     and exists (select 1 from pipeline.pilot_write_outcomes o where o.id = (v->>'outcome_id')::bigint and o.checks ? 'review_item_from') then
    raise exception 'T3.1 receipt % names its own review item but recorded review_item_from', s.ev;
  end if;
end $t3$;

do $t4$
begin
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'T4.1 a validator write switch is on';
  end if;
end $t4$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1668 (T1 qualification pack on v12, T2 follow-ups take the cited review item, T3 own review item wins, T4 switches off)'; end $done$;
