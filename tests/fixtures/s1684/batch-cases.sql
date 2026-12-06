-- CF-247 s1684: rolled-back rehearsal only. No signed-in administrator or real approval.
do $cases$
declare
  provider uuid := (select id from catalogue.providers order by id limit 1);
  mark text := 's1684-case-' || txid_current()::text;
  receipt bigint;
  job uuid;
  batch_count int;
begin
  update pipeline.platform_toolset_settings set value='1' where toolset_key='pipeline' and key='rules.promote_after';
  insert into pipeline.admin_control_events(area,action,target,detail)
    values(mark,'reader_hold',mark,jsonb_build_object('provider_id',provider,'reason',mark)) returning id into receipt;
  insert into pipeline.rule_candidates(hold_event_id,provider_id,area,action_code,reason_code,cohort_holds,cohort_events)
    values(receipt,provider,mark,'reader_hold',mark,1,1);
  insert into pipeline.admin_control_events(area,action,target,detail) values(mark,'reader_fix',mark,
    jsonb_build_object('follow_up_of',receipt,'method',mark,'field','fees','before','old','after','new','evidence','stored evidence'));
  perform security.lesson_rule_batch_tick_v1();
  perform security.lesson_rule_batch_tick_v1();
  select count(*),min(job_id::text)::uuid into batch_count,job from pipeline.lesson_rule_decisions where candidate_key->>'area'=mark;
  if batch_count<>1 or not exists(select from pipeline.admin_jobs where id=job and kind='lesson_rule_approval' and state='paused') then
    raise exception 'repeated ticks did not leave exactly one pending decision';
  end if;
  begin
    perform public.admin_lesson_rule_batch_v1(job,'[]'::jsonb,'test');
    raise exception 'unsigned decision was accepted';
  exception when insufficient_privilege then null;
  end;
  begin
    update pipeline.admin_jobs set state='queued' where id=job;
    raise exception 'approval re-entered the normal dispatcher';
  exception when raise_exception then
    if sqlerrm not like 'INVALID_INPUT: decide the pending%' then raise; end if;
  end;
end $cases$;
