-- CF-247 s2071, rolled back: the writer no longer opens the gate; a valid validation outcome of a verified fee-schedule receipt opens that source's gate
-- and queues only that receipt's course; a cannot_validate outcome opens nothing; a blocked gate stays blocked and nothing is queued; the helper re-reads
-- the winning row; the validator md5 is unchanged. The source and receipt are fixtures (the source's live gate, opened by COORD at 16:12, is removed
-- inside this transaction to stand for a first validated receipt). Ends with CF-DBTEST-PASSED.
-- s2205 part 3: the proof for a source with no gate row runs at the end of the validator run (deferred trigger fee_schedule_gate_after_run); here
-- each inserted outcome stands for a whole run, as before.
set constraints pipeline.fee_schedule_gate_after_run immediate;
do $t$
declare src uuid := 'bd3ee459-a933-48f9-b5a7-d972c36ff6cf'; rc bigint; crs uuid; n0 int; n1 int; nid bigint;
begin
  select e.id, (e.detail->>'course_id')::uuid into rc, crs from pipeline.admin_control_events e
   where e.area = 'fees' and e.action = 'pilot_write_v1' and e.detail->>'method' = 'schedule_verified' and e.detail->>'source_id' = src::text order by e.id desc limit 1;
  if rc is null then raise exception 'fixture: no verified schedule receipt for the source'; end if;
  if pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) ~ 'fee_schedule_search_gate_open_v1\(' then raise exception '(1) the writer still opens the gate'; end if;
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception '(1) validator md5 changed'; end if;
  delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test only
  select coalesce(max(id), 0) + 1 into nid from pipeline.pilot_write_outcomes;
  -- (2) cannot_validate opens nothing
  select count(*) into n0 from search.course_refresh_requests;
  insert into pipeline.pilot_write_outcomes (receipt_event_id, state, reason, area, action, validator_version) values (rc, 'cannot_validate', 's2071 test', 'fees', 'pilot_write_v1', 's2071 test');
  if exists (select 1 from search.enrichment_source_gates where source_id = src) then raise exception '(2) a cannot_validate outcome opened the gate'; end if;
  if (select count(*) from search.course_refresh_requests) <> n0 then raise exception '(2) a cannot_validate outcome queued a refresh'; end if;
  -- (3) valid opens the receipt's own source and queues only its course
  insert into pipeline.pilot_write_outcomes (receipt_event_id, state, reason, area, action, validator_version) values (rc, 'valid', 's2071 test', 'fees', 'pilot_write_v1', 's2071 test');
  if (select gate_status from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition') is distinct from 'approved' then
    raise exception '(3) a valid outcome did not open the gate'; end if;
  select count(*) into n1 from search.course_refresh_requests where id > 0 and requested_at >= now() and course_id = crs;
  if n1 < 1 then raise exception '(3) the validated course was not queued'; end if;
  if exists (select 1 from search.course_refresh_requests where requested_at >= now() and requested_by like 'fee schedule %validated' and course_id <> crs) then raise exception '(3) another course was queued'; end if;
  -- (4) blocked stays blocked, nothing queued
  update search.enrichment_source_gates set gate_status = 'blocked' where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';
  select count(*) into n0 from search.course_refresh_requests;
  insert into pipeline.pilot_write_outcomes (receipt_event_id, state, reason, area, action, validator_version) values (rc, 'valid', 's2071 test', 'fees', 'pilot_write_v1', 's2071 test');
  if (select gate_status from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition') <> 'blocked'
     or (select count(*) from search.course_refresh_requests) <> n0 then raise exception '(4) a blocked gate was opened or queued'; end if;
  -- (5) the helper reports a blocked winner, never opened
  if security.fee_schedule_search_gate_open_v1(src, array[crs], 's2071 test')->>'outcome' <> 'gate_blocked' then raise exception '(5) the blocked winner was not reported'; end if;
  raise exception 'CF-DBTEST-PASSED s2071';
end $t$;
