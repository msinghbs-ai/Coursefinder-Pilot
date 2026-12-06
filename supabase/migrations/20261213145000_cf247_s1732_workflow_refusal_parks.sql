-- CF-247 s1732 (D74 D-3, COORD-20261207-309): park a repeated typed refusal and open its D68 gap.
-- Replaces: the repeated start of a parked requalification with identical inputs.
-- Retires: none.

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values ('pipeline','workflow.same_refusal_attempts','Repeated workflow refusal limit',
  'Consecutive refusals with the same stage and reason before parking that scope and opening its roadblock.',
  'number','2',2,2,'attempts',3611,'Workflow','security.workflow_park_refusal_v1','COORD-20261207-309');

create table pipeline.workflow_refusal_parks (
  roadblock_key text primary key check(roadblock_key ~ '^[0-9a-f]{64}$'),
  provider_id uuid not null references catalogue.providers(id),
  run_id uuid not null references pipeline.university_runs(id),
  template_key text not null,
  template_version integer not null,
  stage_seq integer not null,
  stage_kind text not null,
  workflow_module text not null,
  refusal_reason text not null,
  input_sha256 text check(input_sha256 ~ '^[0-9a-f]{64}$'),
  gap_id bigint not null references pipeline.gap_register(id),
  parked_at timestamptz not null default now()
);
comment on table pipeline.workflow_refusal_parks is 'Records a scoped consecutive-refusal park and its D68 gap, preserving the exact requalification inputs when available.';
create index workflow_refusal_parks_requalify_idx on pipeline.workflow_refusal_parks(provider_id,workflow_module,input_sha256)
  where template_key='university.requalify' and input_sha256 is not null;
alter table pipeline.workflow_refusal_parks enable row level security;
revoke all on pipeline.workflow_refusal_parks from public,anon,authenticated,service_role;

create function security.workflow_requalify_input_sha_v1(p_mapping jsonb,p_module text,p_base integer) returns text
language sql immutable set search_path='' as $fn$
  select encode(sha256(convert_to(jsonb_build_array(
    p_module,p_base,
    p_mapping-array['author','fi_delivery_fixtures','fee','fee_schedule','intakes','calendar','windows',
      'intake_block_re','intake_windows','schedule_intakes','entry','entry_requirements','english','scholarships'],
    security.workflow_requalify_block_v1(p_mapping,p_module),
    case p_module when 'fees' then p_mapping->'fee_schedule' when 'intakes' then p_mapping->'schedule_intakes' end
  )::text,'UTF8')),'hex')
$fn$;
revoke all on function security.workflow_requalify_input_sha_v1(jsonb,text,integer) from public,anon,authenticated,service_role;

create function security.workflow_park_refusal_v1(p_run uuid,p_seq integer,p_stage text,p_reason text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  run pipeline.university_runs;
  work pipeline.workflow_requalifications;
  max_attempts integer:=security.pipeline_num_v1('workflow.same_refusal_attempts',2)::integer;
  since_at timestamptz:=now()-make_interval(hours=>security.pipeline_num_v1('workflow.requalify_lookback_hours',72)::integer);
  recorded_attempts jsonb;
  same_reason boolean;
  selected_class text;
  selected_version integer;
  selected_active boolean;
  producer_module text;
  evidence jsonb;
  input_sha text;
  park_key text;
  gap bigint;
  flag jsonb;
begin
  if nullif(btrim(p_reason),'') is null then return null; end if;
  select * into strict run from pipeline.university_runs u where u.id=p_run;
  select * into work from pipeline.workflow_requalifications q where q.run_id=p_run;
  if run.sandbox and work.run_id is null then return null; end if;
  producer_module:=coalesce(work.module,p_stage);
  with recent as (
    select s.id,s.run_id,s.at,s.credits,s.detail
    from pipeline.university_run_steps s join pipeline.university_runs u on u.id=s.run_id
    left join pipeline.workflow_requalifications q on q.run_id=u.id
    where (u.provider_id,u.template_key,u.template_version)=(run.provider_id,run.template_key,run.template_version)
      and u.scope_kind is not distinct from run.scope_kind and u.scope_id is not distinct from run.scope_id
      and q.module is not distinct from work.module
      and s.at>=since_at and s.detail->>'stage_kind'=p_stage and s.detail->>'seq'=p_seq::text
      and s.detail->>'status' in ('held','refused','done')
    order by s.at desc,s.id desc limit max_attempts
  )
  select jsonb_agg(jsonb_build_object('step_id',r.id,'run_id',r.run_id,'at',r.at,'credits',r.credits,
      'reason',r.detail->>'reason','answer',r.detail->>'answer') order by r.at desc,r.id desc),
    bool_and(r.detail->>'status' in ('held','refused') and (r.detail->>'reason') is not distinct from p_reason)
  into recorded_attempts,same_reason from recent r;
  if same_reason is distinct from true or coalesce(jsonb_array_length(recorded_attempts),0)<max_attempts
    or recorded_attempts#>>'{0,run_id}' is distinct from p_run::text then return null; end if;

  if work.run_id is not null then
    select security.workflow_requalify_input_sha_v1(v.mapping,work.module,work.base_version) into input_sha
    from pipeline.uni_adapter_mapping_versions v where (v.provider_id,v.version)=(work.provider_id,work.draft_version);
  end if;
  selected_class:=case
    when lower(p_reason) in ('fee_year_missing','fee_schedule_source_missing','fee_list_missing','challenge_page')
      then lower(p_reason)
    when p_reason='NO_COURSE_PAGE_PATTERN' or p_stage='plan' or p_stage='ai_plan' then 'plan_gate_failure'
    when work.run_id is not null then 'qualification_dispatch_blocked'
    else 'stall' end;
  select p.version,p.active into strict selected_version,selected_active
  from pipeline.brain_playbooks p where p.class_key=selected_class order by p.active desc,p.version desc limit 1;
  park_key:=encode(sha256(convert_to(jsonb_build_array(run.provider_id,run.template_key,run.template_version,
    run.scope_kind,run.scope_id,p_seq,p_stage,producer_module,p_reason,input_sha)::text,'UTF8')),'hex');
  perform pg_advisory_xact_lock(hashtextextended(park_key,0));
  select p.gap_id into gap from pipeline.workflow_refusal_parks p where p.roadblock_key=park_key;
  if gap is null then
    evidence:=jsonb_strip_nulls(jsonb_build_object('class_key',selected_class,'run_id',p_run,'seq',p_seq,
      'stage',p_stage,'reason',p_reason,'attempts',recorded_attempts,'draft_version',work.draft_version,
      'module',producer_module,'job_id',work.job_id,'input_sha256',input_sha,'hold_evidence',work.result->'hold_evidence'));
    flag:=security.flag_raise_v1('workflow_run',p_run::text,run.provider_id,producer_module,'workflow_refusal_parked',
      p_reason,'hard','workflow-retry','auto',evidence,park_key,null);
    gap:=security.engine_gap_open_v1('unresolved_hold','university',run.provider_id::text,run.provider_id,
      producer_module,evidence||jsonb_build_object('flag_id',flag->'id'),'workflow-refusal-park',park_key);
    insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version,state,finished_at)
    values(gap,(flag->>'id')::bigint,selected_class,selected_version,
      case when selected_active then 'queued' else 'exception' end,case when not selected_active then now() end)
    on conflict(gap_id) do nothing;
    insert into pipeline.workflow_refusal_parks(roadblock_key,provider_id,run_id,template_key,template_version,
      stage_seq,stage_kind,workflow_module,refusal_reason,input_sha256,gap_id)
    values(park_key,run.provider_id,p_run,run.template_key,run.template_version,
      p_seq,p_stage,producer_module,p_reason,input_sha,gap);
  end if;
  update pipeline.university_runs u set next_at=null,lease_until=null,state='refused',ended_at=coalesce(u.ended_at,now()),
    report=coalesce(u.report,'{}')||jsonb_build_object('refusal_park',
      jsonb_build_object('gap_id',gap,'class_key',selected_class,'attempts',jsonb_array_length(recorded_attempts),'reason',p_reason))
  where u.id=p_run;
  if work.run_id is not null then
    update pipeline.workflow_requalifications q set finished_at=coalesce(q.finished_at,now()),
      result=q.result||jsonb_build_object('refusal_gap_id',gap,'hold',p_reason)
    where q.run_id=p_run;
  end if;
  return jsonb_build_object('gap_id',gap,'class_key',selected_class,'attempts',jsonb_array_length(recorded_attempts));
end $fn$;
revoke all on function security.workflow_park_refusal_v1(uuid,integer,text,text) from public,anon,authenticated,service_role;

do $advance$
declare
  d text:=pg_get_functiondef('security.workflow_advance_v1(uuid)'::regprocedure);
  anchor text:=$old$  return jsonb_build_object('run', p_run, 'stage', coalesce(s.engine_kind,s.stage_kind), 'seq', s.seq, 'answer', a - 'detail');$old$;
begin
  if md5(d)<>'5dde25810010d576fccb33fe1b245a35'
    or (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
    raise exception 's1732: workflow advance changed';
  end if;
  execute replace(d,anchor,$new$  if a->>'status' in ('held','refused') then
    a:=a||jsonb_strip_nulls(jsonb_build_object(
      'refusal_park',security.workflow_park_refusal_v1(p_run,s.seq,coalesce(s.engine_kind,s.stage_kind),a->>'reason')));
  end if;
$new$||anchor);
end $advance$;

do $starter$
declare
  d text:=pg_get_functiondef('security.workflow_requalify_start_v1()'::regprocedure);
  anchor text:=$old$        and draft.mapping is distinct from base.mapping$old$;
begin
  if md5(d)<>'6721d44898cd608077ab4440720d8c4e'
    or (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
    raise exception 's1732: workflow requalification starter changed';
  end if;
  execute replace(d,anchor,anchor||$new$
        and not exists (
          select from pipeline.workflow_refusal_parks parked
          join pipeline.gap_register gap on gap.id=parked.gap_id and gap.state='open'
          join pipeline.brain_gap_progress progress on progress.gap_id=gap.id and progress.state<>'solved'
          where (parked.provider_id,parked.workflow_module)=(draft.provider_id,m.module)
            and parked.template_key='university.requalify'
            and parked.input_sha256=security.workflow_requalify_input_sha_v1(draft.mapping,m.module,st.active_version)
        )$new$);
end $starter$;
