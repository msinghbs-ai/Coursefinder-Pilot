-- Rolled-back proof of newest-draft selection, strict E3 boundary and D63 gap reuse.
do $test$
declare
  provider uuid;
  old_draft integer;
  latest_draft integer;
  plan_gap bigint;
  hold_low bigint;
  hold_high bigint;
  fixture_key text:='s1697-'||gen_random_uuid();
begin
  if (select count(*) from pipeline.brain_playbook_steps s where (s.class_key,s.version) in
      (('missing_website',2),('fee_list_missing',1),('pdf_layout_unproven',1),('policy_level_unspecified',1))
      and not s.enabled)<>9
    or not exists(select from pipeline.brain_playbook_steps where class_key='policy_level_unspecified'
      and position=2 and success_test='c91_all_courses_or_named_level_proven')
    or not exists(select from pipeline.brain_playbook_steps where class_key='pdf_layout_unproven'
      and position=1 and action_kind='pdf_layout_check') then
    raise exception 's1697: small-provider drafts do not preserve proof gates';
  end if;

  select id into strict provider from catalogue.providers order by id limit 1;
  select coalesce(max(version),0)+1 into old_draft from pipeline.uni_adapter_mapping_versions where provider_id=provider;
  latest_draft:=old_draft+1;

  insert into pipeline.uni_adapter_mapping_versions(provider_id,version,mapping,state,reason,source_ref,created_by,created_at)
  values
    (provider,old_draft,jsonb_build_object('english',jsonb_build_object('fixture',fixture_key)), 'draft',
      's1697 fixture',fixture_key,'s1697-fixture',now()-interval '3 hours'),
    (provider,latest_draft,jsonb_build_object('english',jsonb_build_object('fixture',fixture_key||'-new')), 'draft',
      's1697 fixture',fixture_key,'s1697-fixture',now()-interval '1 hour');

  if exists(select from security.brain_module_inputs_v1() where provider_id=provider and module='english'
    and source_key in ('draft:'||old_draft,'draft:'||latest_draft)) then
    raise exception 's1697: a newer draft within its wait window must suppress the old draft';
  end if;

  update pipeline.uni_adapter_mapping_versions set created_at=now()-interval '2 hours'
  where provider_id=provider and version=latest_draft;
  if not exists(select from security.brain_module_inputs_v1() where provider_id=provider and module='english'
    and source_key='draft:'||latest_draft and class_key='qualification_dispatch_blocked') then
    raise exception 's1697: exact two-hour module draft did not surface';
  end if;

  insert into pipeline.admin_control_events(area,action,target,detail)
  values('english','hold','s1697-fixture','{}') returning id into hold_low;
  insert into pipeline.admin_control_events(area,action,target,detail)
  values('english','hold','s1697-fixture','{}') returning id into hold_high;
  insert into pipeline.rule_candidates(hold_event_id,provider_id,area,action_code,reason_code,cohort_holds,cohort_events)
  values (hold_low,provider,'english','hold',fixture_key||'-low',3,60),
         (hold_high,provider,'english','hold',fixture_key||'-high',4,60);

  if exists(select from security.brain_module_inputs_v1() where reason_code=fixture_key||'-low')
    or not exists(select from security.brain_module_inputs_v1() where reason_code=fixture_key||'-high'
      and class_key='hold_rate' and evidence->>'cohort_events'='60') then
    raise exception 's1697: E3 cohort must be strictly above five per cent';
  end if;

  plan_gap:=security.engine_gap_open_v1('bound_link_outside_url_pattern','university',provider::text,provider,
    'fees',jsonb_build_object('fixture',fixture_key),'plan_gate',fixture_key);
  if not exists(select from security.brain_module_inputs_v1() where existing_gap=plan_gap and class_key='plan_gate_failure')
    or security.brain_d63_adopted_v1(plan_gap) then
    raise exception 's1697: plan-gate source must keep its D63 identity and lack an adoption proof';
  end if;

  perform security.brain_module_ingest_v1(200);
  perform security.brain_module_ingest_v1(200);
  if (select count(*) from pipeline.brain_gap_progress where gap_id=plan_gap and class_key='plan_gate_failure')<>1
    or not exists(select from pipeline.gap_register g join pipeline.brain_gap_progress p on p.gap_id=g.id
      where g.provider_id=provider and g.module='english' and g.source_key='draft:'||latest_draft
        and p.class_key='qualification_dispatch_blocked') then
    raise exception 's1697: scoped intake is incomplete or duplicated';
  end if;
end $test$;
do $controls$
declare
  admin_id uuid;
  provider uuid;
  sample_gap bigint;
  sample_flag bigint;
  class text:='s1697-admin-'||gen_random_uuid();
  sample jsonb;
  overview jsonb;
  review_job uuid;
  decision_id bigint;
  receipt bigint;
  identity_key jsonb;
  proposal jsonb;
begin
  perform set_config('request.jwt.claims','{}',true);
  perform set_config('request.jwt.claim.sub','',true);
  begin
    perform public.admin_brain_digest_delivery_v1('push');
    raise exception 's1697: an unsigned digest preference was accepted';
  exception when insufficient_privilege then null;
  end;
  if has_function_privilege('anon','public.admin_brain_exception_decide_v1(bigint,text,text)','execute')
    or has_function_privilege('service_role','public.admin_brain_digest_delivery_v1(text)','execute')
    or has_function_privilege('authenticated','security.brain_adopt_step_switch_v1(text,integer,integer,boolean,text)','execute') then
    raise exception 's1697: an unauthorised grant is present';
  end if;

  select distinct u.user_id into strict admin_id from security.user_roles u
    join security.roles r on r.code=u.role_code where coalesce(r.access_rank,r.rank)>=6 and r.status='active'
      and (u.expires_at is null or u.expires_at>now()) order by u.user_id limit 1;
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',admin_id,'role','authenticated')::text,true);
  delete from pipeline.brain_digest_preferences where actor=admin_id;
  sample:=public.admin_brain_digest_delivery_v1('push');
  if sample->>'channel' is distinct from 'push'
    or public.admin_brain_digest_delivery_v1('push') is distinct from sample then
    raise exception 's1697: digest preference replay was not stable';
  end if;
  sample:=public.admin_brain_digest_delivery_v1('email');
  if sample->>'channel' is distinct from 'email' then raise exception 's1697: digest preference was not replaced'; end if;

  select id into strict provider from catalogue.providers order by id limit 1;
  sample_gap:=security.engine_gap_open_v1('unresolved_hold','university',provider::text,provider,
    'fees',jsonb_build_object('fixture',class),'s1697-fixture',class);
  insert into pipeline.brain_roadblock_classes(class_key,label,detector,scope_kind,escalation,lesson_reason_codes)
    values(class,'s1697 Admin fixture','test','module','exhausted',array['fixture_evidence']);
  insert into pipeline.brain_playbooks(class_key,version,active) values(class,1,true);
  insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,
      estimated_usd,success_test,max_attempts,enabled) values
    (class,1,1,'observe_dispatcher','pipeline',0,'dispatch_progress',2,true),
    (class,1,2,'official_source_lookup','pipeline',0,'alternate_official_source_verified',1,false);
  insert into pipeline.enrichment_flags(entity,entity_key,provider_id,field,reason_code,reason,source,kind)
    values('plan_gate_gap',sample_gap::text,provider,'fees','fixt_s1697','Fixture','brain-detector','soft') returning id into sample_flag;
  insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version,state,finished_at)
    values(sample_gap,sample_flag,class,1,'exception',now());
  sample:=public.admin_brain_exception_decide_v1(sample_gap,'dismiss','Evidence retained for audit');
  if sample is distinct from public.admin_brain_exception_decide_v1(sample_gap,'dismiss','Evidence retained for audit')
    or (select count(*) from pipeline.admin_control_events where area='brain' and action='exception_decide' and target=sample_gap::text)<>1
    or not exists(select from pipeline.brain_gap_progress where gap_id=sample_gap and state='exception' and version=1)
    or exists(select from jsonb_array_elements(public.admin_brain_exceptions_v1()) e where e->>'gap_id'=sample_gap::text) then
    raise exception 's1697: exception disposition did not preserve underlying state and a single audit event';
  end if;

  begin
    perform public.admin_brain_playbook_step_switch_v1(gen_random_uuid(),1,class,1,1,false,'Fixture reason');
    raise exception 's1697: the UI bypassed the E3 candidate';
  exception when raise_exception then
    if sqlerrm not like 'INVALID_INPUT: unknown approval batch%' then raise; end if;
  end;
  begin
    perform security.brain_adopt_step_switch_v1(class,1,2,true,'fixture_evidence');
    raise exception 's1697: a pending action gate was bypassed';
  exception when raise_exception then
    if sqlerrm not like 'INVALID_INPUT: the step still needs%' then raise; end if;
  end;
  for i in 1..ceil(security.pipeline_num_v1('rules.promote_after',3))::integer loop
    insert into pipeline.admin_control_events(area,action,target,detail)
      values('english','hold',class,'{}') returning id into receipt;
    insert into pipeline.rule_candidates(hold_event_id,provider_id,area,action_code,reason_code,cohort_holds,cohort_events)
      values(receipt,provider,'english','hold','fixture_evidence',4,60);
    insert into pipeline.admin_control_events(area,action,target,detail) values('english','mapping_fix',class,
      jsonb_build_object('follow_up_of',receipt,'method',class,'field','english','before',0,'after',1,'evidence','rolled-back fixture'));
  end loop;
  select to_jsonb(p) into strict proposal from pipeline.lesson_rule_proposals p where p.method=class;
  identity_key:=proposal-array['resolved_holds','hold_events','fix_events'];
  insert into pipeline.admin_jobs(kind,lane,state,title,requested_by,reason)
    values('lesson_rule_approval','lessons','paused','s1697 fixture',admin_id,'E3 fixture') returning id into review_job;
  insert into pipeline.lesson_rule_decisions(candidate_key,candidate_digest,evidence,job_id)
    values(identity_key,encode(sha256(convert_to(identity_key::text,'UTF8')),'hex'),
      jsonb_build_object('resolved_holds',proposal->'resolved_holds','hold_events',proposal->'hold_events','fix_events',proposal->'fix_events'),review_job)
    returning id into decision_id;
  sample:=public.admin_brain_playbook_step_switch_v1(review_job,decision_id,class,1,1,false,'Signed E3 fixture');
  if sample->>'remaining' is distinct from '0' or not exists(select from pipeline.lesson_rule_decisions d
    where d.id=decision_id and d.actor=admin_id and d.decision='approved' and d.reason='Signed E3 fixture') then
    raise exception 's1697: signed step switch did not make one audited E3 decision';
  end if;
  sample:=sample->'step';
  if sample->>'version' is distinct from '2' or sample->'enabled' is distinct from 'false'::jsonb
    or not exists(select from pipeline.brain_playbook_steps s where s.class_key=class and s.version=1 and s.position=1 and s.enabled)
    or not exists(select from pipeline.brain_playbook_steps s where s.class_key=class and s.version=2 and s.position=1 and not s.enabled) then
    raise exception 's1697: the approved switch did not publish an immutable new version';
  end if;

  overview:=public.admin_brain_overview_v1();
  if not (overview ?& array['classes','coverage_au','runs_by_state','spend_today','engine_writes','stalls_found','open_exceptions'])
    or overview->>'digest_delivery' is distinct from 'email' then
    raise exception 's1697: signed overview omitted an existing or requested contract field';
  end if;
end $controls$;
do $route$
declare
  provider uuid;
  version integer;
  fixture_run uuid;
  fixture_gap bigint;
  fixture_flag bigint;
  fixture_key text:='s1697-observe-'||gen_random_uuid();
  spec constant jsonb:='{"english":{"fixture":"observe only"}}';
begin
  select p.id into strict provider from catalogue.providers p join ref.provider_types t on t.id=p.provider_type_id
    where t.code='university' order by p.id limit 1;
  select coalesce(max(m.version),0)+1 into version from pipeline.uni_adapter_mapping_versions m where m.provider_id=provider;
  insert into pipeline.uni_adapter_mapping_versions(provider_id,version,mapping,state,reason,source_ref,created_by)
    values(provider,version,spec,'draft','s1697 evidence fixture',fixture_key,'fixture');
  fixture_gap:=security.engine_gap_open_v1('d68_roadblock','university',provider::text,provider,'english',
    jsonb_build_object('class_key','qualification_dispatch_blocked','version',version),'brain-detector',fixture_key);
  if security.brain_qualification_receipt_v1(fixture_gap,false)->>'status' is distinct from 'wait' then
    raise exception 's1697: an absent D60 ticket should wait';
  end if;
  insert into pipeline.university_runs(provider_id,trigger,reason,requested_by,template_key,template_version,
    scope_kind,scope_id,stage_seq,sandbox,mapping_versions)
  values(provider,'scheduled','s1697 rollback','fixture','university.requalify',1,
    'university',provider,1,true,jsonb_build_object('english',version)) returning id into fixture_run;
  insert into pipeline.workflow_requalifications(provider_id,draft_version,module,mapping_sha256,run_id,
    qualified_version,result,finished_at)
  values(provider,version,'english',encode(sha256(convert_to(spec::text,'UTF8')),'hex'),fixture_run,version,
    jsonb_build_object('d56',jsonb_build_object('activated',true,'version',version+1)),now());
  if security.brain_qualification_receipt_v1(fixture_gap,false)->>'status' is distinct from 'advance'
    or security.brain_qualification_receipt_v1(fixture_gap,true)->>'status' is distinct from 'failed' then
    raise exception 's1697: a different D56 version solved an exact qualification gap';
  end if;
  update pipeline.workflow_requalifications q set result=jsonb_build_object('d56',jsonb_build_object('activated',true,'version',version))
    where q.run_id=fixture_run;
  insert into pipeline.enrichment_flags(entity,entity_key,provider_id,field,reason_code,reason,source,kind)
    values('module_draft',fixture_gap::text,provider,'english','fixt_s1697_route','Fixture','brain-detector','soft') returning id into fixture_flag;
  insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version,next_at)
    values(fixture_gap,fixture_flag,'qualification_dispatch_blocked',1,'-infinity');
  perform security.brain_governed_work_v1(1);
  update pipeline.brain_gap_progress set next_at='-infinity' where gap_id=fixture_gap;
  perform security.brain_governed_work_v1(1);
  if not exists(select from pipeline.brain_gap_progress p where p.gap_id=fixture_gap and p.state='solved')
    or (select count(*) from pipeline.recovery_actions e where e.rule_key='brain_stall_observe'
      and e.scope_key=fixture_gap::text and e.result->>'outcome' in ('advance','solved'))<>2 then
    raise exception 's1697: exact D60 and D56 stages did not advance in order';
  end if;
end $route$;
do $done$ begin raise exception 'CF-DBTEST-PASSED s1697 (detectors, signed controls, E3 gate, exact D56 action)'; end $done$;
