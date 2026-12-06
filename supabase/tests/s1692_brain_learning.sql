-- Rolled-back s1692 fixture. Only comparable steps are re-ranked, preserving unsampled positions.
do $test$
declare
  v_class text := 's1692_fixture_'||gen_random_uuid();
  v_flag bigint;
  v_gap bigint;
  local_week timestamp := date_trunc('week',now() at time zone 'Australia/Sydney');
  sample_at timestamptz := (local_week - interval '2 days') at time zone 'Australia/Sydney';
begin
  insert into pipeline.brain_roadblock_classes(class_key,label,detector,scope_kind,escalation)
  values (v_class,'s1692 fixture','test','module','exhausted');
  insert into pipeline.brain_playbooks(class_key,version,active) values (v_class,1,true);
  insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,success_test,max_attempts)
  select v_class,1,p,'observe_dispatcher','pipeline',0,'dispatch_progress',3 from generate_series(1,3) p;

  insert into pipeline.enrichment_flags(entity,entity_key,field,reason_code,reason,source,kind,state)
  values ('job',v_class,'schedule','job_overdue','s1692 fixture','reconciler','hard','raised') returning id into v_flag;
  v_gap := security.engine_gap_open_v1('recovery_exhausted','platform','reconciler',null,'schedule',
    jsonb_build_object('flag_id',v_flag),'enrichment-flag',v_flag::text);
  insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version) values(v_gap,v_flag,v_class,1);

  insert into pipeline.recovery_actions(rule_key,scope_key,action,result,at)
  select 'brain_stall_observe',v_gap::text,'observe_dispatcher',
    jsonb_build_object('position',p,'attempt',n,'actual_usd',case p when 2 then 1 else 0 end,
      'elapsed_ms',200,'outcome',case when p=3 or n=1 then 'solved' else 'retry' end),sample_at
  from generate_series(2,3) p cross join generate_series(1,3) n;

  perform security.brain_weekly_rank_v1();
  perform security.brain_weekly_rank_v1();
  if (select count(*) from pipeline.brain_weekly_rankings where class_key=v_class)<>2
    or not exists (select from pipeline.brain_weekly_rankings where class_key=v_class
                  and position=3 and recommended_position=2 and solved_count=3 and actual_usd=0)
    or not exists (select from pipeline.brain_weekly_rankings where class_key=v_class
                  and position=2 and recommended_position=3 and solved_count=1 and actual_usd=3)
    then raise exception 's1692: invalid ranking, duplicate or unmeasured step included'; end if;
  if (select count(*) from pipeline.brain_playbooks where class_key=v_class and active and version=1)<>1
    then raise exception 's1692: ranking changed the active configuration'; end if;
end $test$;
do $done$ begin raise exception 'CF-DBTEST-PASSED s1692 (cost-adjusted ranks, sample thresholds and immutable playbook version)'; end $done$;
