-- CF-247 s1698, COORD-285 and COORD-286. Queue AU university drafts and send pinned qualifications through D56.
-- Replaces: nothing.
-- Retires: nothing.

create table pipeline.workflow_requalifications (
  provider_id uuid not null,
  draft_version integer not null,
  module text not null references pipeline.module_registry(module),
  mapping_sha256 text not null check (mapping_sha256 ~ '^[0-9a-f]{64}$'),
  base_version integer,
  run_id uuid not null unique references pipeline.university_runs(id),
  job_id uuid unique,
  qualified_version integer,
  result jsonb not null default '{}',
  finished_at timestamptz,
  primary key (provider_id,draft_version,module),
  foreign key (provider_id,draft_version) references pipeline.uni_adapter_mapping_versions(provider_id,version)
);
comment on table pipeline.workflow_requalifications is 'One governed university workflow receipt per exact draft and module, including the pinned job, qualification, D56 outcome and terminal reason.';
revoke all on pipeline.workflow_requalifications from public,anon,authenticated,service_role;
create unique index workflow_requalifications_open_module_idx on pipeline.workflow_requalifications(provider_id,module)
  where finished_at is null;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
  ('pipeline','workflow.requalify_starts_per_tick','University draft qualification starts','Maximum provider and module pairs opened on one scheduler tick.',
    'number','48',1,100,'runs',3548,'Job sizes','security.workflow_requalify_start_v1','COORD-285 P0'),
  ('pipeline','workflow.requalify_lookback_hours','University draft lookback','Hours of university drafts eligible for automatic qualification.',
    'number','72',1,720,'hours',3549,'Job sizes','security.workflow_requalify_start_v1','COORD-285 P0'),
  ('pipeline','workflow.requalify_wait_minutes','University reader wait','Maximum minutes to await the existing reader queue before recording a typed qualification hold.',
    'number','60',15,240,'minutes',3550,'Job sizes','security.workflow_requalify_stage_v1','COORD-285 P0');

create function security.workflow_requalify_block_v1(p_mapping jsonb,p_module text) returns jsonb
language sql immutable set search_path='' as $fn$
  select case p_module
    when 'fees' then p_mapping->'fee'
    when 'intakes' then (
      select nullif(jsonb_object_agg(k.key,k.value),'{}'::jsonb)
      from jsonb_each(p_mapping) k
      where k.key in ('intakes','calendar','windows','intake_block_re','intake_windows') and k.value not in ('null','{}','[]','""')
    )
    when 'english' then p_mapping->'english'
    when 'entry' then coalesce(p_mapping->'entry',p_mapping->'entry_requirements')
    when 'scholarships' then p_mapping->'scholarships'
  end
$fn$;
revoke all on function security.workflow_requalify_block_v1(jsonb,text) from public,anon,authenticated,service_role;

-- The general reader manifest may resolve identical JSON to a different stored version.
-- The scoped workflow replaces that version only after checking the exact provider and hash.
create function security.workflow_requalify_pin_v1(p_job uuid,p_provider uuid,p_version int,p_sha256 text)
returns void language plpgsql security definer set search_path='' as $fn$
declare pinned_state text;
begin
  select v.state into pinned_state from pipeline.uni_adapter_mapping_versions v
  where (v.provider_id,v.version)=(p_provider,p_version)
    and encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex')=p_sha256;
  if not found then raise exception 'Requalification mapping does not match the pinned hash'; end if;

  update pipeline.reader_job_manifests m
  set mappings=jsonb_build_array(m.mappings->0||jsonb_build_object('mapping_version',p_version,'mapping_state',pinned_state))
  where m.job_id=p_job and m.pilot_tag='module-qualification'
    and m.mappings->0->>'provider_id'=p_provider::text and m.mappings->0->>'mapping_sha256'=p_sha256
    and jsonb_array_length(m.mappings)=1;
  if not found then raise exception 'Qualification job lacks the exact provider and mapping manifest'; end if;
end $fn$;
revoke all on function security.workflow_requalify_pin_v1(uuid,uuid,integer,text) from public,anon,authenticated,service_role;

create function security.workflow_requalify_hold_v1(p_run uuid,p_reason text,p_evidence jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $fn$
begin
  update pipeline.workflow_requalifications set finished_at=now(),
    result=result||jsonb_build_object('hold',p_reason,'hold_evidence',coalesce(p_evidence,'{}'))
  where run_id=p_run and finished_at is null;
  update pipeline.university_runs set state='refused',ended_at=now() where id=p_run;
  return jsonb_build_object('status','held','reason',p_reason);
end $fn$;
revoke all on function security.workflow_requalify_hold_v1(uuid,text,jsonb) from public,anon,authenticated,service_role;

create function security.workflow_requalify_stage_v1(p_run uuid,p_kind text,p_config jsonb)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare
  work pipeline.workflow_requalifications;
  run pipeline.university_runs;
  draft pipeline.uni_adapter_mapping_versions;
  manifest pipeline.reader_job_manifests;
  reader pipeline.reader_jobs;
  sample uuid[];
  answer jsonb;
  job uuid;
  saved integer;
  current_version integer;
  v_reason text := 'COORD-285 university draft qualification '||p_run;
begin
  select * into strict run from pipeline.university_runs where id=p_run and template_key='university.requalify' and sandbox;
  select * into strict work from pipeline.workflow_requalifications where run_id=p_run and provider_id=run.provider_id for update;
  if p_kind<>'requalify' then raise exception 'Wrong handler for university qualification'; end if;
  if work.finished_at is not null then return jsonb_build_object('status','done'); end if;

  if now()-run.started_at>=interval '15 minutes' and not work.result ? 'deadline_missed_at' then
    update pipeline.workflow_requalifications set result=result||jsonb_build_object('deadline_missed_at',now())
    where run_id=p_run;
  end if;

  perform pg_advisory_xact_lock(hashtext('uni_mapping:'||work.provider_id));
  select * into strict draft from pipeline.uni_adapter_mapping_versions
  where (provider_id,version)=(work.provider_id,work.draft_version);
  if draft.state<>'draft' or encode(sha256(convert_to(draft.mapping::text,'UTF8')),'hex')<>work.mapping_sha256 then
    return security.workflow_requalify_hold_v1(p_run,'DRAFT_CHANGED');
  end if;

  if work.job_id is null then
    if work.module in ('english','entry','scholarships') then
      answer:=public.svc_module_compare_submit_v1(work.provider_id,work.draft_version,work.module,v_reason);
    else
      if nullif(btrim(draft.mapping->>'url_pattern'),'') is null then
        return security.workflow_requalify_hold_v1(p_run,'NO_COURSE_PAGE_PATTERN');
      end if;
      select array_agg(page.id order by page.ordinality) into sample
      from (
        select v.value::uuid id,v.ordinality
        from jsonb_array_elements_text(security.mapping_qualify_pages_v2(work.provider_id,work.draft_version)->'pages')
          with ordinality as v(value,ordinality)
        limit least(ceil(security.pipeline_num_v1('mapping.qualify_sample_pages',20))::int,
          floor(security.pipeline_num_v1('cloudflare_reader.job_items_max',2000))::int)
      ) page;
      if sample is null then return security.workflow_requalify_hold_v1(p_run,'NO_OWNED_COURSE_EVIDENCE'); end if;
      answer:=public.svc_ondemand_submit_v1(work.provider_id,'fields_v1',sample,'module-qualification',draft.mapping,null,v_reason);
    end if;
    if jsonb_typeof(answer->'jobs') is distinct from 'array' or jsonb_array_length(answer->'jobs') is distinct from 1 then
      return security.workflow_requalify_hold_v1(p_run,'READER_SUBMISSION_REFUSED',answer);
    end if;
    job:=(answer#>>'{jobs,0}')::uuid;
    perform security.workflow_requalify_pin_v1(job,work.provider_id,work.draft_version,work.mapping_sha256);
    update pipeline.workflow_requalifications set job_id=job,result=result||jsonb_build_object('submitted_at',now(),'job',job)
    where run_id=p_run;
    return jsonb_build_object('status','wait','reason','Awaiting pinned reader job');
  end if;

  select * into reader from pipeline.reader_jobs where id=work.job_id;
  if reader.id is null or reader.state in ('open','running') then
    if exists (select from pipeline.reader_dispatch_queue d where d.job_id=work.job_id and d.state in ('refused','failed')) then
      return security.workflow_requalify_hold_v1(p_run,'READER_DISPATCH_FAILED');
    end if;
    if now()-run.started_at>=make_interval(mins=>security.pipeline_num_v1('workflow.requalify_wait_minutes',60)::int) then
      return security.workflow_requalify_hold_v1(p_run,'READER_WAIT_EXPIRED');
    end if;
    return jsonb_build_object('status','wait','reason','Awaiting pinned reader job');
  end if;
  if reader.state<>'done' then return security.workflow_requalify_hold_v1(p_run,'READER_JOB_FAILED'); end if;

  saved:=work.qualified_version;
  if saved is null then
    if work.module in ('english','entry','scholarships') then
      answer:=security.engine_module_qualify_v1(work.provider_id,work.draft_version,work.job_id,work.module,v_reason);
    else
      select * into strict manifest from pipeline.reader_job_manifests where job_id=work.job_id;
      if coalesce(reader.reader_build,'') !~ '^[0-9a-f]{12}$'
        or manifest.items_count is distinct from jsonb_array_length(manifest.items) or manifest.items_count=0
        or exists (
          select from jsonb_array_elements(manifest.items) item where not exists (
            select from pipeline.reader_job_item_results r join pipeline.reader_job_items i using(job_id,evidence_id,route)
            join pipeline.evidence_artifacts e on e.id=r.evidence_id and e.content_hash=r.evidence_sha256
            where r.job_id=work.job_id and r.status='ok' and r.outcome='new' and r.stored_by_job=work.job_id and i.fenced
              and r.reader_build=reader.reader_build and r.evidence_id::text=item->>'evidence_id'
              and r.evidence_sha256=item->>'sha256'
          )
        ) then return security.workflow_requalify_hold_v1(p_run,'PINNED_READER_EVIDENCE_INCOMPLETE'); end if;
      answer:=security.uni_adapter_mapping_qualify_v2(work.provider_id,work.draft_version,work.job_id,v_reason,
        case when work.module='intakes' then 'admitted_subset' else 'admitted' end);
    end if;
    saved:=nullif(answer#>>'{saved,version}','')::int;
    if saved is null or coalesce(answer->'modules_passed' ? work.module,false) is not true then
      return security.workflow_requalify_hold_v1(p_run,'MODULE_DID_NOT_QUALIFY',answer-'details'-'sample');
    end if;
    update pipeline.workflow_requalifications set qualified_version=saved,
      result=result||jsonb_build_object('qualification',answer-'details'-'sample','qualified_at',now())
    where run_id=p_run;
  end if;

  -- Protect the D56 handoff against concurrent manual or engine activation.
  begin
    lock table pipeline.mapping_module_state in share row exclusive mode nowait;
  exception when lock_not_available then
    return jsonb_build_object('status','wait','reason','D56 admission lock busy');
  end;
  select active_version into current_version from pipeline.mapping_module_state
  where (provider_id,module)=(work.provider_id,work.module);
  if current_version is distinct from work.base_version or exists (
    select from pipeline.uni_adapter_mapping_versions newer
    where newer.provider_id=work.provider_id and newer.state='draft' and newer.version>work.draft_version
      and nullif(security.workflow_requalify_block_v1(newer.mapping,work.module),'{}') is not null
      and security.workflow_requalify_block_v1(newer.mapping,work.module)
        is distinct from security.workflow_requalify_block_v1(draft.mapping,work.module)
  ) then return security.workflow_requalify_hold_v1(p_run,'D56_BASE_OR_DRAFT_CHANGED'); end if;
  answer:=security.mapping_module_activate_service_v1(work.provider_id,work.module,saved,v_reason);
  if answer->'activated' is distinct from 'true'::jsonb then
    return security.workflow_requalify_hold_v1(p_run,'D56_ACTIVATION_REFUSED',answer);
  end if;
  update pipeline.workflow_requalifications set finished_at=now(),
    result=result||jsonb_build_object('d56',answer,'activated_at',now())
  where run_id=p_run;
  return jsonb_build_object('status','done','n_out',1,
    'detail',jsonb_build_object('job',work.job_id,'qualified_version',saved,'module',work.module,'d56',answer));
end $fn$;
revoke all on function security.workflow_requalify_stage_v1(uuid,text,jsonb) from public,anon,authenticated,service_role;

insert into pipeline.workflow_templates(template_key,version,scope_kind,state,label,reason)
values ('university.requalify',1,'university','active','Requalify a university mapping draft','COORD-285 pinned qualification and D56 activation');
insert into pipeline.workflow_engine_kinds(kind,step,handler,description)
values ('requalify','validate','security.workflow_requalify_stage_v1(uuid,text,jsonb)'::regprocedure,
  'Pinned reader submission, exact module qualification, and D56 handoff.');
insert into pipeline.workflow_stages(template_key,version,seq,stage_kind,engine_kind,max_age)
values ('university.requalify',1,1,'validate','requalify',interval '15 minutes');

create function security.workflow_requalify_start_v1() returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  recent_since timestamptz:=now()-make_interval(hours=>security.pipeline_num_v1('workflow.requalify_lookback_hours',72)::int);
  batch_size int:=security.pipeline_num_v1('workflow.requalify_starts_per_tick',48)::int;
  work record;
  run uuid;
  started int:=0;
begin
  if not pg_try_advisory_xact_lock(hashtext('workflow-requalify-start')) then return jsonb_build_object('busy',true); end if;
  for work in
    select * from (
      select distinct on (draft.provider_id,m.module)
        draft.provider_id,draft.version,draft.mapping,m.module,st.active_version,draft.created_at
      from pipeline.uni_adapter_mapping_versions draft
      join catalogue.providers p on p.id=draft.provider_id
      join ref.countries c on c.id=p.country_id and c.iso_alpha2='AU'
      join ref.provider_types pt on pt.id=p.provider_type_id and pt.code in ('university','university_college')
      join pipeline.module_registry m on m.state='active'
      left join pipeline.mapping_module_state st on (st.provider_id,st.module)=(draft.provider_id,m.module)
      left join pipeline.uni_adapter_mapping_versions base on (base.provider_id,base.version)=(st.provider_id,st.active_version)
      cross join lateral (select security.workflow_requalify_block_v1(draft.mapping,m.module) block) d
      where draft.state='draft' and draft.created_at>=recent_since and draft.created_at>coalesce(base.created_at,'-infinity'::timestamptz)
        and d.block is not null and d.block not in ('null','{}','[]','""')
        and draft.mapping is distinct from base.mapping
        and not exists (
          select from pipeline.workflow_requalifications q
          where (q.provider_id,q.module)=(draft.provider_id,m.module)
            and (q.finished_at is null or q.draft_version>=draft.version)
        )
      order by draft.provider_id,m.module,draft.version desc
    ) newest
    order by newest.created_at,newest.provider_id,newest.module
    limit batch_size
  loop
    insert into pipeline.university_runs(provider_id,trigger,reason,requested_by,template_key,template_version,
      scope_kind,scope_id,stage_seq,next_at,sandbox,mapping_versions)
    values(work.provider_id,'scheduled','COORD-285 university draft qualification','workflow-requalify-start',
      'university.requalify',1,'university',work.provider_id,1,now(),true,jsonb_build_object(work.module,work.version))
    returning id into run;
    insert into pipeline.workflow_requalifications(provider_id,draft_version,module,mapping_sha256,base_version,run_id)
    values (work.provider_id,work.version,work.module,encode(sha256(convert_to(work.mapping::text,'UTF8')),'hex'),work.active_version,run);
    started:=started+1;
  end loop;
  return jsonb_build_object('started',started);
end $fn$;
revoke all on function security.workflow_requalify_start_v1() from public,anon,authenticated,service_role;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('workflow-requalify-start',null,'select security.workflow_requalify_start_v1()',md5('select security.workflow_requalify_start_v1()'),
  '*/2 * * * *','A',3,true,'live',5000,interval '15 minutes','COORD-285 queue AU university drafts for pinned qualification.');
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('workflow-requalify-start','Platform upkeep',26,'Queue university draft qualification',
  'Queues versioned module drafts; the existing workflow dispatcher reads and qualifies them before D56.',6,true,null);
update pipeline.brain_action_routes
set target='security.workflow_requalify_stage_v1(uuid,text,jsonb)'::regprocedure,execution_mode='registered_service',
    required_gate='AU university module drafts progress through the pinned reader, module qualification and the existing D56 gate.'
where action_kind='requalify';

insert into pipeline.release_records(release,migration_version,functions)
select 's1698','20261213135000',jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure)))
from unnest(array['security.workflow_requalify_block_v1(jsonb,text)','security.workflow_requalify_pin_v1(uuid,uuid,integer,text)',
  'security.workflow_requalify_hold_v1(uuid,text,jsonb)','security.workflow_requalify_stage_v1(uuid,text,jsonb)',
  'security.workflow_requalify_start_v1()']) f;
