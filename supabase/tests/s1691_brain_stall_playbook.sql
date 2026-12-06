-- Rolled-back s1691 fixture. A fresh job result solves one roadblock, and the other exhausts its playbook.
do $test$
declare
  key_solved text := 's1691-solved-'||gen_random_uuid();
  key_stalled text := 's1691-stalled-'||gen_random_uuid();
  flag_solved bigint;
  flag_stalled bigint;
  gap_solved bigint;
  gap_stalled bigint;
  a pipeline.brain_gap_progress;
begin
  insert into pipeline.rollup_targets(target_code,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,note,last_status,last_finished_at)
  values
    (key_solved,'select 1',md5('select 1'),'0 * * * *','A',4,false,'live',1000,'s1691 test','succeeded',now()),
    (key_stalled,'select 1',md5('select 1'),'0 * * * *','A',4,false,'live',1000,'s1691 test','failed',now());

  insert into pipeline.enrichment_flags(entity,entity_key,field,reason_code,reason,source,kind,state,flagged_at)
  values ('job',key_solved,'schedule','job_overdue','s1691 test','reconciler','hard','raised',now()-interval '1 hour')
  returning id into flag_solved;
  insert into pipeline.enrichment_flags(entity,entity_key,field,reason_code,reason,source,kind,state,flagged_at)
  values ('job',key_stalled,'schedule','job_overdue','s1691 test','reconciler','hard','raised',now()-interval '1 hour')
  returning id into flag_stalled;

  gap_solved := security.engine_gap_open_v1('recovery_exhausted','platform','reconciler',null,'schedule',
    jsonb_build_object('flag_id',flag_solved),'enrichment-flag',flag_solved::text);
  gap_stalled := security.engine_gap_open_v1('recovery_exhausted','platform','reconciler',null,'schedule',
    jsonb_build_object('flag_id',flag_stalled),'enrichment-flag',flag_stalled::text);
  update pipeline.gap_register set opened_at=now()-interval '100 years' where id in (gap_solved,gap_stalled);

  perform security.brain_tick_v1();
  if (select state from pipeline.brain_gap_progress where gap_id=gap_solved) is distinct from 'solved'
    or (select state from pipeline.brain_gap_progress where gap_id=gap_stalled) is distinct from 'queued'
    then raise exception 's1691: solved and stalled fixtures did not diverge'; end if;

  perform security.brain_tick_v1();
  if (select count(*) from pipeline.recovery_actions where rule_key='brain_stall_observe' and scope_key=gap_stalled::text) <> 1
    then raise exception 's1691: retry interval was ignored'; end if;

  -- A second observation is made due without sleeping in the fixture.
  update pipeline.brain_gap_progress set next_at=now()-interval '1 second' where gap_id=gap_stalled;
  perform security.brain_tick_v1();
  perform security.brain_tick_v1();
  select * into strict a from pipeline.brain_gap_progress where gap_id=gap_stalled;
  if a.state<>'exception' or a.finished_at is null or a.version<>1
    or (select array_agg(result->>'outcome' order by id) from pipeline.recovery_actions
          where rule_key='brain_stall_observe' and scope_key=gap_stalled::text) is distinct from array['retry','exception']
    then raise exception 's1691: exhaustion or attempt history is incorrect'; end if;
  if not exists (select from pipeline.brain_hourly_digest
    where hour=date_trunc('hour',now(),'UTC') and solved>=1 and exceptions>=1 and actual_usd=0)
    then raise exception 's1691: hourly digest omits this observation'; end if;
  if (select count(*) from pipeline.gap_register where id in (gap_solved,gap_stalled) and state='open')<>2
    then raise exception 's1691: observation changed E3b gap ownership'; end if;

  if has_function_privilege('anon','public.admin_brain_overview_v1()','execute')
    or has_function_privilege('authenticated','security.brain_tick_v1()','execute')
    then raise exception 's1691: unexpected execution grant'; end if;
  begin
    perform public.admin_brain_overview_v1();
    raise exception 's1691: unsigned Admin read succeeded';
  exception when insufficient_privilege then null;
  end;
end $test$;
do $done$ begin raise exception 'CF-DBTEST-PASSED s1691 (D68 stall closure, exhaustion, idempotence, digest and grants)'; end $done$;
