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
do $done$ begin raise exception 'CF-DBTEST-PASSED s1697 (D63 reuse, exact draft wait and E3 cohort threshold)'; end $done$;
