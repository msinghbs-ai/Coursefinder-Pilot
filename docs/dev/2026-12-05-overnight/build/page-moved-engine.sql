-- Replaces: security.brain_governed_classes_v1(integer,text[]) adds the scoped moved-page executor and preserves the deployed fee, calendar and mapping routes.
-- Retires: nothing.
do $pre$ begin
 if md5(pg_get_functiondef('security.brain_governed_classes_v1(integer,text[])'::regprocedure)) is distinct from 'c8b51c43ef8e8408880c04087cb3eb98'
 then raise exception 'B-2 governed dispatcher predecessor changed'; end if;
end $pre$;
CREATE OR REPLACE FUNCTION security.brain_governed_classes_v1(p_limit integer, p_classes text[])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  item record;
  started timestamptz;
  observation jsonb;
  outcome text;
  step_attempt integer;
  wait_since timestamptz;
  handled integer:=0;
  wait_minutes integer:=security.pipeline_num_v1('brain.action_wait_minutes',120)::integer;
  retry_minutes integer:=security.pipeline_num_v1('brain.stall_retry_minutes',30)::integer;
begin
  if coalesce(p_limit,0)<1 then return 0; end if;
  if p_classes is null or p_classes && array['fee_year_missing','fee_schedule_source_missing','fee_list_missing'] then
    perform security.brain_fee_schedule_cohort_v1();
  end if;
  for item in
    select a.class_key,a.gap_id,a.flag_id,a.opened_at,coalesce(s.position,0) position,
      coalesce(s.action_kind,'playbook_step_disabled') action_kind,coalesce(s.max_attempts,1) max_attempts
    from pipeline.brain_gap_progress a
    left join lateral (
      select step.position,step.action_kind,step.max_attempts
      from pipeline.brain_playbook_steps step
      join pipeline.brain_action_routes r using (action_kind,toolset_key)
      where (step.class_key,step.version)=(a.class_key,a.version) and step.enabled and ((r.execution_mode='observation'
        and (step.action_kind,step.success_test) in (
          ('observe_plan_gate','d63_qualified_adoption_receipt'),('stored_read','owned_course_artifact_read'),
          ('requalify','pinned_draft_passes_module_qualification'),('mapping_activation_handoff','d56_activation_gate_receipt')))
         or (a.class_key='page_moved' and r.execution_mode='registered_service' and
          ((step.action_kind='map' and r.toolset_key='firecrawl' and r.target='security.ondemand_site_map_v1(uuid,text[],text,text,uuid)'::regprocedure)
            or (step.action_kind in ('course_code_filter','course_relink') and r.toolset_key='pipeline' and r.target='security.page_moved_step_v1(bigint,text)'::regprocedure)) and (step.action_kind,step.success_test) in
             (('map','official_map_available'),('course_code_filter','one_exact_course_code'),('course_relink','bound_url_verified')))
         or (a.class_key='mapping_incomplete' and r.execution_mode='registered_service'
          and step.action_kind=any(array['fetch_planned','derive_url_pattern','derive_intl_view','mine_patterns','calendar_lookup','fee_schedule_lookup','save_draft','qualify_by_row'])
          and step.success_test=step.action_kind||'_receipt')
         or (a.class_key='calendar_missing' and r.execution_mode='registered_service'
           and r.target='security.calendar_gap_step_v1(bigint,text)'::regprocedure
           and step.action_kind in ('calendar_official_source_lookup','calendar_stored_read','calendar_read','calendar_qualify')
           and step.success_test=step.action_kind||'_receipt')
          or (a.class_key in ('fee_year_missing','fee_schedule_source_missing','fee_list_missing')
            and r.execution_mode='registered_service'
            and (step.action_kind,step.success_test) in (
              ('year_context_read','fee_year_and_basis_proven'),('schedule_preview','official_cricos_schedule_previewed'),
              ('registration_row','exact_schedule_source_qualified'),('schedule_apply','qualified_schedule_applied'))))
        and not exists(select from pipeline.recovery_actions e where e.rule_key='brain_stall_observe'
          and e.scope_key=a.gap_id::text and e.result->>'position'=step.position::text and e.result->>'outcome'='advance')
      order by step.position limit 1
    ) s on true
    where a.state='queued' and (p_classes is null or a.class_key=any(p_classes)) and a.next_at<=now() and (s.position is not null
      or a.class_key in ('plan_gate_failure','qualification_dispatch_blocked','mapping_incomplete','calendar_missing','page_moved')
      or (a.class_key='stall' and not exists (
        select from pipeline.brain_playbook_steps step where (step.class_key,step.version)=(a.class_key,a.version)
          and step.enabled and (step.action_kind,step.success_test)=('observe_dispatcher','dispatch_progress'))))
    order by a.next_at,a.gap_id limit least(p_limit,200) for update of a skip locked
  loop
    started:=clock_timestamp();
    if item.action_kind='playbook_step_disabled' then
      observation:=jsonb_build_object('status','failed','reason','PLAYBOOK_STEP_DISABLED_OR_EXHAUSTED');
    elsif item.class_key='page_moved' then
      begin
        observation:=security.page_moved_step_v1(item.gap_id,item.action_kind);
      exception when others then
        observation:=jsonb_build_object('status','failed','reason','PAGE_MOVED_EXECUTOR_ERROR','sqlstate',sqlstate,'detail',left(sqlerrm,300));
      end;
    elsif item.class_key='calendar_missing' then
      begin
        observation:=security.calendar_gap_step_v1(item.gap_id,item.action_kind);
      exception when others then
        observation:=jsonb_build_object('status','failed','reason','CALENDAR_EXECUTOR_ERROR','sqlstate',sqlstate,'detail',left(sqlerrm,300));
      end;
    elsif item.class_key='mapping_incomplete' then
      begin
        observation:=case item.action_kind
          when 'fetch_planned' then security.mapping_build_fetch_v1(item.gap_id)
          when 'save_draft' then security.mapping_build_save_v1(item.gap_id)
          when 'qualify_by_row' then security.mapping_build_qualify_v1(item.gap_id)
          else security.mapping_build_derive_v1(item.gap_id,item.action_kind) end;
      exception when others then
        observation:=jsonb_build_object('status','failed','reason','MAPPING_EXECUTOR_ERROR','sqlstate',sqlstate,'detail',left(sqlerrm,300));
      end;
    elsif item.action_kind in ('year_context_read','schedule_preview','registration_row','schedule_apply') then
      begin
        observation:=security.brain_fee_schedule_step_v1(item.gap_id,item.action_kind);
      exception when others then
        observation:=jsonb_build_object('status','failed','reason','FEE_SCHEDULE_EXECUTOR_ERROR',
          'sqlstate',sqlstate,'detail',left(sqlerrm,300));
      end;
    elsif item.action_kind='observe_plan_gate' then
      observation:=case when security.brain_d63_adopted_v1(item.gap_id) then jsonb_build_object('status','solved')
        else jsonb_build_object('status','wait','reason','D63_ADOPTION_RECEIPT_PENDING') end;
    elsif item.action_kind='stored_read' then
      observation:=security.brain_stored_read_v1(item.gap_id);
      outcome:=case when observation->>'status'='verified' then 'solved' else 'failed' end;
      observation:=jsonb_build_object('status',outcome,'stored_read',observation);
    else
      observation:=security.brain_qualification_receipt_v1(item.gap_id,item.action_kind='mapping_activation_handoff');
    end if;
    select count(*)+1,min(e.at) into step_attempt,wait_since from pipeline.recovery_actions e
    where e.rule_key='brain_stall_observe' and e.scope_key=item.gap_id::text and e.result->>'position'=item.position::text;
    outcome:=case observation->>'status'
      when 'solved' then 'solved'
      when 'advance' then 'advance'
      when 'wait' then case when now()<(case when item.class_key in ('mapping_incomplete','calendar_missing','page_moved') then coalesce(wait_since,now()) else item.opened_at end)+make_interval(mins=>wait_minutes) then 'wait' else 'exception' end
      else case when step_attempt<item.max_attempts then 'retry' else 'exception' end end;

    insert into pipeline.recovery_actions(rule_key,scope_key,action,result)
    values('brain_stall_observe',item.gap_id::text,item.action_kind,
      jsonb_build_object('gap_id',item.gap_id,'flag_id',item.flag_id,'position',item.position,'attempt',step_attempt,
        'actual_usd',0,'elapsed_ms',round(extract(epoch from clock_timestamp()-started)*1000)::bigint,
        'outcome',outcome,'observation',observation));
    update pipeline.brain_gap_progress set
      state=case when outcome in ('solved','exception') then outcome else 'queued' end,
      next_at=case when outcome='advance' then now() else now()+make_interval(mins=>retry_minutes) end,
      finished_at=case when outcome in ('solved','exception') then now() end
    where gap_id=item.gap_id;
    handled:=handled+1;
  end loop;
  return handled;
end $function$;

update pipeline.brain_action_routes set target='security.page_moved_step_v1(bigint,text)'::regprocedure,
 execution_mode='registered_service' where toolset_key='pipeline' and action_kind in ('course_code_filter','course_relink');
update pipeline.brain_playbooks set active=true where class_key='page_moved' and version=1
 and not exists(select from pipeline.brain_playbooks other where other.class_key='page_moved' and other.version<>1 and other.active);
update pipeline.brain_playbook_steps set enabled=true where class_key='page_moved' and version=1
 and version=(select version from pipeline.brain_playbooks where class_key='page_moved' and active)
 and (action_kind,success_test) in (('map','official_map_available'),('course_code_filter','one_exact_course_code'),('course_relink','bound_url_verified'));
do $registered$ begin
 if (select count(*) from pipeline.brain_playbook_steps s join pipeline.brain_action_routes r using(action_kind,toolset_key) join pipeline.brain_playbooks b using(class_key,version)
  where s.class_key='page_moved' and b.active and s.enabled and ((s.action_kind='map' and r.target='security.ondemand_site_map_v1(uuid,text[],text,text,uuid)'::regprocedure)
    or (s.action_kind in ('course_code_filter','course_relink') and r.target='security.page_moved_step_v1(bigint,text)'::regprocedure)))<>3 then raise exception 'B-2 registration incomplete'; end if;
end $registered$;
do $cadence$ declare cmd text;
begin
 update pipeline.rollup_targets set call_sql=replace(call_sql,$old$array['calendar_missing','mapping_incomplete']$old$,$new$array['calendar_missing','mapping_incomplete','page_moved']$new$),
 call_md5=md5(replace(call_sql,$old$array['calendar_missing','mapping_incomplete']$old$,$new$array['calendar_missing','mapping_incomplete','page_moved']$new$))
 where target_code='university-evidence-steps' and enabled and call_sql like '%calendar_missing%mapping_incomplete%'
 and strpos(call_sql,$old$array['calendar_missing','mapping_incomplete']$old$)>0 returning call_sql into cmd;
 if cmd is null then raise exception 'University evidence cadence changed'; end if;
end $cadence$;
insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,note)
select 'page-moved-daily',null,'select security.page_moved_sweep_v1()',md5('select security.page_moved_sweep_v1()'),schedule,rollup_group,priority+1,true,mode,expected_ms,
 'Queue old official course addresses in the configured provider order' from pipeline.rollup_targets where target_code='calendar-gap-daily';
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
 values('page-moved-daily','Platform upkeep',25,'Repair moved course links','Recheck confirmed old-edition course addresses against owned map and signed course evidence.',6,true,null);
select security.page_moved_sweep_v1();
