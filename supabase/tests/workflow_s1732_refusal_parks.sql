create function security.workflow_s1732_fixture_v1(p_run uuid,p_stage text,p_config jsonb) returns jsonb
language sql set search_path='' as $fixture$
  select jsonb_build_object('status',coalesce(r.stage_state->>'status','held'),
    'reason',r.stage_state->>'reason','detail',jsonb_build_object('fixture',r.id))
  from pipeline.university_runs r where r.id=p_run
$fixture$;

do $test$
declare
  provider constant uuid:='0e1532b8-de30-4761-87fe-460684608633';
  fixture_scope uuid:=gen_random_uuid();
  first_run uuid;
  second_run uuid;
  unrelated_run uuid;
  parked jsonb;
  gap bigint;
  prior_input jsonb:='{"author":"first","fee":{"pattern":"year"},"english":{"pattern":"score"},"page_view":{"type":"query"}}';
  different_reader_input jsonb:='{"author":"second","fee":{"pattern":"year"},"english":{"pattern":"score two"},"page_view":{"type":"query"}}';
begin
  if security.workflow_requalify_input_sha_v1(prior_input,'fees',5)
    is distinct from security.workflow_requalify_input_sha_v1(different_reader_input,'fees',5)
    or security.workflow_requalify_input_sha_v1(prior_input,'english',5)
    is not distinct from security.workflow_requalify_input_sha_v1(different_reader_input,'english',5)
    or security.workflow_requalify_input_sha_v1(prior_input,'fees',5)
    is not distinct from security.workflow_requalify_input_sha_v1(prior_input,'fees',6) then
    raise exception 'D-3: identical relevant inputs and changed module/base inputs were not distinguished';
  end if;
  insert into pipeline.workflow_templates(template_key,version,scope_kind,state,label,reason)
  values('workflow.d3.fixture',1,'university','active','D-3 fixture','Rolled-back rehearsal');
  insert into pipeline.workflow_engine_kinds(kind,step,handler,description)
  values('d3_fixture_refusal','validate','security.workflow_s1732_fixture_v1(uuid,text,jsonb)'::regprocedure,'D-3 fixture');
  insert into pipeline.workflow_stages(template_key,version,seq,stage_kind,engine_kind)
  values('workflow.d3.fixture',1,1,'validate','d3_fixture_refusal');

  insert into pipeline.university_runs(provider_id,trigger,reason,requested_by,template_key,template_version,
    scope_kind,scope_id,stage_seq,stage_state,next_at,sandbox)
  values(provider,'on_demand','D-3 test','s1732','workflow.d3.fixture',1,'university',fixture_scope,1,
    '{"reason":"D3_TEST_EXACT_REFUSAL"}',now(),false) returning id into first_run;
  if security.workflow_advance_v1(first_run)#>'{answer,refusal_park}' is not null then
    raise exception 'D-3: one refusal must not open a park'; end if;

  insert into pipeline.university_runs(provider_id,trigger,reason,requested_by,template_key,template_version,
    scope_kind,scope_id,stage_seq,stage_state,next_at,sandbox)
  values(provider,'on_demand','D-3 test','s1732','workflow.d3.fixture',1,'university',gen_random_uuid(),1,
    '{"reason":"D3_TEST_EXACT_REFUSAL"}',now(),false) returning id into unrelated_run;
  if security.workflow_advance_v1(unrelated_run)#>'{answer,refusal_park}' is not null then
    raise exception 'D-3: another scope must not count towards the first refusal'; end if;

  insert into pipeline.university_runs(provider_id,trigger,reason,requested_by,template_key,template_version,
    scope_kind,scope_id,stage_seq,stage_state,next_at,sandbox)
  values(provider,'on_demand','D-3 test','s1732','workflow.d3.fixture',1,'university',fixture_scope,1,
    '{"reason":"D3_TEST_EXACT_REFUSAL"}',now(),false) returning id into second_run;
  parked:=security.workflow_advance_v1(second_run)#>'{answer,refusal_park}';
  gap:=(parked->>'gap_id')::bigint;
  if gap is null or parked->>'attempts'<>'2' or not exists(
    select from pipeline.gap_register g
    join pipeline.workflow_refusal_parks p on p.gap_id=g.id
    join pipeline.brain_gap_progress b on b.gap_id=g.id and b.class_key='stall' and b.state='queued'
    join pipeline.university_runs u on u.id=p.run_id and u.state='refused' and u.next_at is null
      and u.lease_until is null and u.ended_at is not null
    where g.id=gap and p.run_id=second_run and g.evidence#>>'{attempts,1,run_id}'=first_run::text
      and g.evidence#>>'{attempts,0,run_id}'=second_run::text
  ) then raise exception 'D-3: repeat did not park this exact scope and open a durable brain gap: %',parked; end if;
  if security.workflow_park_refusal_v1(second_run,1,'d3_fixture_refusal','D3_TEST_EXACT_REFUSAL')->>'gap_id'
    is distinct from gap::text
    or (select count(*) from pipeline.workflow_refusal_parks where run_id=second_run)<>1
    or has_function_privilege('authenticated','security.workflow_park_refusal_v1(uuid,integer,text,text)','execute') then
    raise exception 'D-3: repeated read-back created a duplicate gap or widened the API'; end if;

  raise exception 'CF-DBTEST-PASSED s1732 two exact stage refusals parked once and opened the matching durable D68 gap: %',parked;
end $test$;
