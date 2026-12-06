-- COORD-291. Rolled-back signed playbook read to the existing E3 switch operation.
create or replace function public.admin_brain_playbooks_v1() returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare
  playbooks jsonb:=security.brain_admin_read_v1('playbooks');
begin
  return (with shown as materialized (
    select r.row_data,r.position from jsonb_array_elements(playbooks) with ordinality r(row_data,position)
  ), eligible_classes as (
    select distinct row_data->>'class_key' class_key from shown where row_data->'active'='true'::jsonb
  ), candidates as materialized (
    select c.class_key,d.id,d.job_id,d.candidate_key->>'reason_code' reason_code,
      (d.candidate_key->>'provider_id')::uuid provider_id,p.resolved_holds
    from eligible_classes a join pipeline.brain_roadblock_classes c using(class_key)
    join pipeline.lesson_rule_decisions d on d.decision='pending' and d.candidate_key->>'reason_code'=any(c.lesson_reason_codes)
    join pipeline.admin_jobs j on j.id=d.job_id and j.kind='lesson_rule_approval' and j.state='paused'
    join pipeline.lesson_rule_proposals p on to_jsonb(p)-array['resolved_holds','hold_events','fix_events']=d.candidate_key
      and p.hold_events @> array(select jsonb_array_elements_text(d.evidence->'hold_events')::bigint)
  )
  select coalesce(jsonb_agg(s.row_data||jsonb_build_object('e3_candidates',coalesce(eligible.rows,'[]')) order by s.position),'[]')
  from shown s left join lateral (
    select jsonb_agg(jsonb_build_object('candidate_id',x.id,'job_id',x.job_id,'provider_id',x.provider_id,
      'provider_name',x.provider_name,'reason_code',x.reason_code,'resolved_holds',x.resolved_holds)
      order by x.resolved_holds desc,x.id) rows from (
      select c.*,p.display_name provider_name from candidates c join catalogue.providers p on p.id=c.provider_id
      where c.class_key=s.row_data->>'class_key' order by c.resolved_holds desc,c.id
      limit security.pipeline_num_v1('rules.review_batch_max',20)::int
    ) x
    where s.row_data->'active'='true'::jsonb and s.row_data->>'position' is not null and
      (s.row_data->'enabled'='true'::jsonb or exists(select from pipeline.brain_action_routes r
        where (r.action_kind,r.toolset_key)=(s.row_data->>'action_kind',s.row_data->>'toolset_key')
          and r.execution_mode<>'pending_gate' and r.target is not null and
          (r.action_kind,s.row_data->>'success_test') in (
            ('observe_dispatcher','dispatch_progress'),('observe_plan_gate','d63_qualified_adoption_receipt'),
            ('stored_read','owned_course_artifact_read'),('requalify','pinned_draft_passes_module_qualification'),
            ('mapping_activation_handoff','d56_activation_gate_receipt'))))
  ) eligible on true);
end $fn$;

do $proof$
declare
  actor_id uuid;
  provider uuid;
  class text:='!devc-playbook-read-'||gen_random_uuid();
  action_reason text:='e3-playbook-proof-'||gen_random_uuid();
  receipt bigint;
  review_job uuid;
  decision_id bigint;
  candidate jsonb;
  identity_key jsonb;
  report jsonb;
  step_result jsonb;
begin
  perform set_config('request.jwt.claim.sub','',true);
  perform set_config('request.jwt.claims','{}',true);
  begin
    perform public.admin_brain_playbooks_v1();
    raise exception 'DEVC: the playbook candidate read lost its signed gate';
  exception when insufficient_privilege then null;
  end;
  select distinct u.user_id into strict actor_id from security.user_roles u join security.roles r on r.code=u.role_code
    where coalesce(r.access_rank,r.rank)>=6 and r.status='active' and (u.expires_at is null or u.expires_at>now())
    order by u.user_id limit 1;
  perform set_config('request.jwt.claim.sub',actor_id::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',actor_id,'role','authenticated')::text,true);
  select id into strict provider from catalogue.providers order by id limit 1;
  insert into pipeline.brain_roadblock_classes(class_key,label,detector,scope_kind,escalation,lesson_reason_codes)
    values(class,'DEVC playbook read fixture','test','module','exhausted',array[action_reason]);
  insert into pipeline.brain_playbooks(class_key,version,active) values(class,1,true);
  insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,success_test,max_attempts,enabled) values
    (class,1,1,'observe_dispatcher','pipeline',0,'dispatch_progress',2,true),
    (class,1,2,'official_source_lookup','pipeline',0,'alternate_official_source_verified',1,false);

  for i in 1..ceil(security.pipeline_num_v1('rules.promote_after',3))::integer loop
    insert into pipeline.admin_control_events(area,action,target,detail)
      values('english','hold',class,'{}') returning id into receipt;
    insert into pipeline.rule_candidates(hold_event_id,provider_id,area,action_code,reason_code,cohort_holds,cohort_events)
      values(receipt,provider,'english','hold',action_reason,4,60);
    insert into pipeline.admin_control_events(area,action,target,detail) values('english','mapping_fix',class,
      jsonb_build_object('follow_up_of',receipt,'method',class,'field','english','before',0,'after',1,'evidence','rolled-back fixture'));
  end loop;
  select to_jsonb(p) into strict candidate from pipeline.lesson_rule_proposals p where p.method=class;
  identity_key:=candidate-array['resolved_holds','hold_events','fix_events'];
  insert into pipeline.admin_jobs(kind,lane,state,title,requested_by,reason)
    values('lesson_rule_approval','lessons','paused','DEVC fixture',actor_id,'E3 fixture') returning id into review_job;
  insert into pipeline.lesson_rule_decisions(candidate_key,candidate_digest,evidence,job_id)
    values(identity_key,encode(sha256(convert_to(identity_key::text,'UTF8')),'hex'),
      jsonb_build_object('resolved_holds',candidate->'resolved_holds','hold_events','[-1]'::jsonb,'fix_events',candidate->'fix_events'),review_job)
    returning id into decision_id;

  report:=public.admin_brain_playbooks_v1();
  if (select r->'e3_candidates' from jsonb_array_elements(report) r where r->>'class_key'=class and r->>'position'='1') is distinct from '[]'::jsonb then
    raise exception 'DEVC: invalid frozen E3 evidence was displayed'; end if;
  update pipeline.lesson_rule_decisions set evidence=jsonb_set(evidence,'{hold_events}',candidate->'hold_events') where id=decision_id;
  report:=public.admin_brain_playbooks_v1();
  select r#>'{e3_candidates,0}' into strict candidate from jsonb_array_elements(report) r where r->>'class_key'=class and r->>'position'='1';
  if candidate->>'candidate_id' is distinct from decision_id::text or candidate->>'job_id' is distinct from review_job::text
    or (select r->'e3_candidates' from jsonb_array_elements(report) r where r->>'class_key'=class and r->>'position'='2') is distinct from '[]'::jsonb then
    raise exception 'DEVC: the UI did not receive the exact ready E3 item and only its available control'; end if;
  step_result:=public.admin_brain_playbook_step_switch_v1((candidate->>'job_id')::uuid,(candidate->>'candidate_id')::bigint,
    class,1,1,false,'Approved from signed playbook fixture');
  if step_result#>>'{step,version}' is distinct from '2'
    or exists(select from jsonb_array_elements(public.admin_brain_playbooks_v1()) r where r->>'class_key'=class and r->'e3_candidates'<>'[]'::jsonb) then
    raise exception 'DEVC: the E3 decision did not publish a new version and clear its candidate'; end if;
end $proof$;

do $done$ begin raise exception 'CF-DBTEST-PASSED DEVC playbook E3 IDs (signed, current evidence, gated step, actual E3 switch)'; end $done$;
