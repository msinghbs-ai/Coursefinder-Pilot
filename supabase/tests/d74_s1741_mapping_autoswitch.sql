do $proof$
declare
  p uuid;
  proof text;
  after_switch jsonb;
  cycle_id uuid;
  fixture_attempt bigint;
  all_receipts bigint[]:='{}';
  native_cycle uuid;
  native_job uuid:=gen_random_uuid();
  native_rows jsonb;
  outcome jsonb;
begin
  select provider_id into strict p from pipeline.workflow_requalifications where run_id='8321f673-a61c-49f4-a660-605bd61c86e6';
  update pipeline.mapping_module_state set active_version=6 where provider_id=p and module='intakes';
  select qualification_key into strict proof from security.mapping_autoswitch_candidates_v1(2000)
  where provider_id=p and module='intakes' and version=13;
  after_switch:=security.mapping_autoswitch_apply_v1(p,'intakes',13,proof);
  if after_switch->'activated' is distinct from 'true'::jsonb then
    raise exception 'DEVC: the passing intakes version failed the real D56 service: %',after_switch; end if;
  select id into strict fixture_attempt from pipeline.mapping_autoswitch_attempts where provider_id=p and module='intakes' and version=13;
  if security.mapping_autoswitch_apply_v1(p,'intakes',13,proof)->>'deferred' is distinct from 'activation_already_decided'
    or not exists(select from pipeline.mapping_module_activations a join pipeline.mapping_autoswitch_attempts s on s.activation_id=a.id
      where s.id=fixture_attempt and a.actor_label='autoswitch' and a.previous_version=6 and a.version=13) then
    raise exception 'DEVC: an activation was repeated or not explicitly attributed'; end if;
  if has_function_privilege('authenticated','security.mapping_autoswitch_apply_v1(uuid,text,integer,text)','execute')
    or position('mapping_module_activate_service_v1(' in pg_get_functiondef('security.workflow_requalify_stage_v1(uuid,text,jsonb)'::regprocedure))>0 then
    raise exception 'DEVC: an activation path escaped the scheduler boundary'; end if;
  if security.mapping_autoswitch_apply_v1(p,'scholarships',13,'fixture:module-without-producer')->>'reason'
      is distinct from 'FIRST_CYCLE_PRODUCER_NOT_DEPLOYED'
     or security.mapping_autoswitch_apply_v1(p,'scholarships',13,'fixture:module-without-producer')->>'deferred'
      is distinct from 'activation_already_decided' then
    raise exception 'DEVC: an uninstrumented module did not record one stable refusal';
  end if;

  insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id,started_at,ended_at,state,mapping_versions)
    values(p,'scheduled','DEVC first-cycle rollback','university.standard',1,'university',p,now(),now(),'done','{"intakes":13}')
    returning id into cycle_id;
  if security.mapping_autoswitch_cycle_evidence_v1(fixture_attempt)->>'status' is distinct from 'first_cycle_receipt_attribution_missing' then
    raise exception 'DEVC: an unattributed course cycle was treated as proof'; end if;
  select jsonb_agg(jsonb_build_object('outcome','admitted','course_id',selected.course_id,'intake_id',selected.id,
    'first_cycle_after',selected.expected) order by selected.id)
  into native_rows from (
    select i.id,i.course_id,jsonb_build_object('course_id',i.course_id,'intake_year',i.intake_year,'intake_label',i.intake_label,
      'start_date',case when row_number() over(order by i.id)=1 then i.start_date+1 else i.start_date end,
      'campus_id',i.campus_id,'status',i.status,'source_id',i.source_id,'evidence_id',i.evidence_id) expected
    from catalogue.course_intakes i join catalogue.courses c on c.id=i.course_id and c.provider_id=p
    join pipeline.evidence_artifacts e on e.id=i.evidence_id and e.content_hash is not null
    where i.status='active' and i.start_date is not null order by i.id limit 20
  ) selected;
  if jsonb_array_length(native_rows) is distinct from 20 then raise exception 'DEVC: missing retained intake sample'; end if;
  insert into pipeline.reader_jobs(id,route,reader_version,slot,items_total,state,requested_by,reason)
    values(native_job,'fields_v1','DEVC-autoswitch-fixture','reader-01',20,'done','fixture','DEVC autoswitch fixture');
  insert into pipeline.reader_job_manifests(job_id,route,domains,reader_version,mappings,items,items_count,settings_json_sha256)
    values(native_job,'fields_v1',array['intakes'],'DEVC-autoswitch-fixture',
      jsonb_build_array(jsonb_build_object('provider_id',p,'mapping_version',13,'mapping_state','active')),'[]',20,repeat('a',64));
  insert into pipeline.mdg_cycles(country_id,provider_ids,domains,jobs,reason,requested_by,job_domains,state)
    select pr.country_id,array[p],array['intakes'],jsonb_build_array(native_job),'DEVC native first cycle','workflow:'||cycle_id,
      jsonb_build_object(native_job::text,'intakes'),'ended' from catalogue.providers pr where pr.id=p returning id into native_cycle;
  update pipeline.university_runs set stage_state=jsonb_build_object('cycle',native_cycle) where id=cycle_id;
  perform security.mapping_autoswitch_capture_mdg_v1(native_cycle,native_job,'intakes','[]');
  outcome:=security.mapping_autoswitch_cycle_evidence_v1(fixture_attempt);
  if outcome->>'status' is distinct from 'first_cycle_zero_writes_confirmed' then
    raise exception 'DEVC: a complete observed no-write cycle did not close its evidence scope: %',outcome; end if;
  if security.mapping_autoswitch_capture_mdg_v1(native_cycle,native_job,'intakes',native_rows||jsonb_build_array(native_rows->0))<>20
    or security.mapping_autoswitch_capture_mdg_v1(native_cycle,native_job,'intakes',native_rows)<>0 then
    raise exception 'DEVC: the native first-cycle receipt link was incomplete or duplicated'; end if;
  select array_agg(r.receipt_id order by r.receipt_id) into all_receipts
  from pipeline.mapping_autoswitch_cycle_receipts r where r.attempt_id=fixture_attempt and r.workflow_id=cycle_id;
  outcome:=security.pilot_write_validate_v1(all_receipts[1],0,false);
  if outcome->>'state' is distinct from 'invalid' or not coalesce((outcome->'mismatched_keys') ? 'start_date',false) then
    raise exception 'DEVC: D57 missed the independently supplied intake date disagreement: %',outcome;
  end if;
  for i in 1..20 loop
    insert into pipeline.pilot_write_outcomes(receipt_event_id,state,reason,area,action,validator_version)
      values(all_receipts[i],case i when 1 then 'invalid' when 2 then 'cannot_validate' else 'valid' end,
        'DEVC fixture','intakes','pilot_write_v1','DEVC fixture');
  end loop;
  outcome:=security.mapping_autoswitch_rollback_v1(fixture_attempt);
  if outcome->'rolled_back' is distinct from 'false'::jsonb or (outcome#>>'{evidence,pct_invalid}')::numeric<>5
    or (outcome#>>'{evidence,settled}')::integer<>19 then
    raise exception 'DEVC: exactly five per cent was rolled back or incorrectly measured: %',outcome; end if;

  insert into pipeline.pilot_write_outcomes(receipt_event_id,state,reason,area,action,validator_version)
    values(all_receipts[2],'invalid','DEVC fixture','intakes','pilot_write_v1','DEVC fixture');
  outcome:=security.mapping_autoswitch_rollback_v1(fixture_attempt);
  if outcome->'rolled_back' is distinct from 'true'::jsonb or outcome->>'to_version' is distinct from '6'
    or not exists(select from pipeline.mapping_module_state where provider_id=p and module='intakes' and active_version=6)
    or not exists(select from pipeline.enrichment_flags f
      join pipeline.gap_register g on g.id::text=f.evidence->>'gap_id'
      join pipeline.brain_gap_progress progress on progress.gap_id=g.id
      where f.provider_id=p and f.reason_code='autoswitch_first_cycle_invalid'
        and g.gap_kind='d68_roadblock' and progress.class_key='hold_rate') then
    raise exception 'DEVC: the attributed over-budget first cycle did not roll back exactly once: %',outcome;
  end if;
end $proof$;

do $first_activation$
declare
  provider uuid:='22657140-1cb0-4fa7-91df-90518ea8b35b';
  proof text;
  workflow uuid;
  fixture_attempt bigint;
  fixture_receipt bigint;
  result jsonb;
begin
  update pipeline.mapping_module_state set active_version=null where provider_id=provider and module='intakes';
  select qualification_key into strict proof from security.mapping_autoswitch_candidates_v1(2000)
    where provider_id=provider and module='intakes' and version=9;
  result:=security.mapping_autoswitch_apply_v1(provider,'intakes',9,proof);
  if result->'activated' is distinct from 'true'::jsonb then
    raise exception 'DEVC: the initial approved activation refused: %',result; end if;
  select a.id into strict fixture_attempt from pipeline.mapping_autoswitch_attempts a
    where a.provider_id=provider and a.module='intakes' and a.version=9 and a.previous_version is null;
  insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id,started_at,ended_at,state,mapping_versions)
    values(provider,'scheduled','DEVC initial activation rollback','university.standard',1,'university',provider,now(),now(),'done','{"intakes":9}')
    returning id into workflow;
  insert into pipeline.admin_control_events(area,action,target,detail)
    select 'intakes','pilot_write_v1',i.id::text,jsonb_build_object('contract','pilot_write_v1','provider_id',provider,
      'batch',workflow,'mapping_version',9,'table','catalogue.course_intakes','row_id',i.id)
    from catalogue.course_intakes i join catalogue.courses c on c.id=i.course_id and c.provider_id=provider
    where i.status='active' order by i.id limit 1 returning id into fixture_receipt;
  update pipeline.university_runs set stage_state=jsonb_build_object('d57_receipts',jsonb_build_array(fixture_receipt)) where id=workflow;
  insert into pipeline.pilot_write_outcomes(receipt_event_id,state,reason,area,action,validator_version)
    values(fixture_receipt,'invalid','DEVC initial activation fixture','intakes','pilot_write_v1','DEVC fixture');
  result:=security.mapping_autoswitch_rollback_v1(fixture_attempt);
  if result->'rolled_back' is distinct from 'true'::jsonb or result->'to_version' is distinct from 'null'::jsonb
    or not exists(select from pipeline.mapping_module_state m where m.provider_id=provider and m.module='intakes'
      and m.active_version is null) then
    raise exception 'DEVC: a first activation did not return to no active version: %',result; end if;
end $first_activation$;

do $first_tick$
declare
  call record;
  received jsonb;
  attempts_before integer;
begin
  select target.call_sql,target.call_md5 into strict call from pipeline.rollup_targets target
    where target.target_code='mapping-autoswitch' and target.enabled;
  if md5(call.call_sql) is distinct from call.call_md5 then
    raise exception 'DEVC: the dispatcher target did not retain its call integrity'; end if;
  if security.pipeline_num_v1('autoswitch.on',0)<>1 then
    raise exception 'DEVC: the approved scheduled switch is not live on deploy'; end if;
  update pipeline.platform_toolset_settings set value='0'::jsonb
    where toolset_key='pipeline' and key='autoswitch.on';
  execute call.call_sql into received;
  if received->'off' is distinct from 'true'::jsonb then
    raise exception 'DEVC: turning the switch off did not prevent scheduled activation'; end if;
  update pipeline.platform_toolset_settings set value='1'::jsonb
    where toolset_key='pipeline' and key in ('autoswitch.on','autoswitch.batch_size');
  select count(*) into attempts_before from pipeline.mapping_autoswitch_attempts;
  execute call.call_sql into received;
  if not received ?& array['switched_on','refused','rolled_back']
    or not exists(select from pipeline.mapping_autoswitch_clock where singleton and next_at=now()+interval '15 minutes')
    or (select count(*) from pipeline.mapping_autoswitch_attempts)>attempts_before+1 then
    raise exception 'DEVC: the first registered tick did not report a bounded activation pass: %',received;
  end if;
  execute call.call_sql into received;
  if received->'not_due' is distinct from 'true'::jsonb then
    raise exception 'DEVC: the same 15-minute slot was executed twice'; end if;
end $first_tick$;

do $done$ begin raise exception 'CF-DBTEST-PASSED DEVC autoswitch (real D56 gate, separate qualification, actor, strict five per cent and verified rollback)'; end $done$;
