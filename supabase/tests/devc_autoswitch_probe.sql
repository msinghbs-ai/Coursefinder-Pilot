-- COORD-296. Roll back the separate D56 activation and audit.
create table pipeline.mapping_autoswitch_attempts (
  id bigint generated always as identity primary key,
  provider_id uuid not null references catalogue.providers(id),
  module text not null references pipeline.module_registry(module),
  version integer not null,
  qualification_key text not null,
  attempted_at timestamptz not null default now(),
  actor_label text not null default 'autoswitch' check (actor_label='autoswitch'),
  previous_version integer,
  activation_id bigint unique references pipeline.mapping_module_activations(id),
  activation jsonb not null,
  first_cycle_id uuid references pipeline.university_runs(id),
  first_cycle_receipts bigint[],
  first_cycle_checked_at timestamptz,
  last_budget_watch_at timestamptz,
  rollback_id bigint unique references pipeline.mapping_module_activations(id),
  rolled_back_at timestamptz,
  rollback jsonb,
  unique(provider_id,module,version,qualification_key),
  foreign key(provider_id,version) references pipeline.uni_adapter_mapping_versions(provider_id,version)
);
alter table pipeline.mapping_autoswitch_attempts enable row level security;
revoke all on pipeline.mapping_autoswitch_attempts from public,anon,authenticated,service_role;

create function security.mapping_autoswitch_candidates_v1(p_limit integer)
returns table(provider_id uuid,module text,version integer,qualification_key text)
language sql stable security definer set search_path='' as $fn$
  with comparison as (
    select distinct on (r.provider_id,r.module,r.version) r.provider_id,r.module,r.version,
      'comparison:'||r.id||':'||extract(epoch from r.saved_at) as proof,r.result
    from pipeline.module_comparison_results r
    join pipeline.uni_adapter_mapping_versions v on (v.provider_id,v.version)=(r.provider_id,r.version)
      and v.state in ('qualified','active') and r.mapping_sha256=encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex')
    where r.module in ('english','entry','scholarships')
    order by r.provider_id,r.module,r.version,r.saved_at desc,r.id desc
  ), fields as (
    select v.provider_id,m.module,v.version,
      case when r.saved_at>coalesce(v.qualified_at,'-infinity'::timestamptz)
        then 'fields:'||r.id||':'||extract(epoch from r.saved_at)
        else 'mapping:'||v.version||':'||extract(epoch from v.qualified_at)||':'||md5(result.value::text) end proof,
      result.value result
    from pipeline.uni_adapter_mapping_versions v cross join (values('fees'),('intakes')) m(module)
    left join lateral (
      select f.* from pipeline.mapping_module_qualifications f
      where (f.provider_id,f.module,f.version)=(v.provider_id,m.module,v.version) order by f.saved_at desc,f.id desc limit 1
    ) r on true
    cross join lateral (select case when r.saved_at>coalesce(v.qualified_at,'-infinity'::timestamptz) then r.result
      else coalesce(v.qualification->'against_admitted',v.qualification->'against_pilot') end value) result
    where v.state in ('qualified','active') and security.workflow_requalify_block_v1(v.mapping,m.module) is not null
  ), qualified as (
    select c.provider_id,c.module,c.version,c.proof from comparison c where c.result->'passed'='true'::jsonb
    union all
    select f.provider_id,f.module,f.version,f.proof from fields f where f.result->'passed'='true'::jsonb
      and f.result->'modules_passed' ? f.module and f.proof is not null
  ), latest as (
    select distinct on (x.provider_id,x.module) x.* from qualified x order by x.provider_id,x.module,x.version desc
  )
  select l.provider_id,l.module,l.version,l.proof from latest l
  left join pipeline.mapping_module_state active on (active.provider_id,active.module)=(l.provider_id,l.module)
  where (active.active_version is null or active.active_version<l.version)
    and not exists(select from pipeline.mapping_autoswitch_attempts a where
      (a.provider_id,a.module,a.version,a.qualification_key)=(l.provider_id,l.module,l.version,l.proof))
    and not exists(select from pipeline.mapping_autoswitch_attempts a where
      (a.provider_id,a.module,a.version)=(l.provider_id,l.module,active.active_version)
      and a.activation_id is not null and a.rollback_id is null and a.first_cycle_checked_at is null)
  order by l.provider_id,l.module limit greatest(coalesce(p_limit,0),0)
$fn$;
revoke all on function security.mapping_autoswitch_candidates_v1(integer) from public,anon,authenticated,service_role;

-- Preserve the original service signature and write the actor on the immutable event at insert.
do $activation$
declare
  d text:=pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure);
  signature text:=$old$p_version integer, p_reason text)$old$;
  actor_check text:=$old$  if p_module is null or p_module not in ('fees','intakes','english','entry','scholarships') then$old$;
begin
  if md5(d)<>'877368ff10dbd42b9ced657953e40660'
    or (length(d)-length(replace(d,signature,'')))/length(signature)<>1
    or (length(d)-length(replace(d,actor_check,'')))/length(actor_check)<>1 then
    raise exception 'DEVC: D56 activation baseline changed'; end if;
  d:=replace(d,signature,'p_version integer, p_reason text, p_actor_label text)');
  d:=replace(d,actor_check,$new$  if coalesce(p_actor_label,'') not in ('coordination','autoswitch') then
    raise exception 'INVALID_INPUT: unknown activation actor' using errcode='22023'; end if;
$new$||actor_check);
  d:=replace(d,$old$'actor', 'coordination'$old$,$new$'actor', p_actor_label$new$);
  d:=replace(d,$old$null, 'coordination', btrim(p_reason)$old$,$new$null, p_actor_label, btrim(p_reason)$new$);
  d:=replace(d,$old$' (coordination): '$old$,$new$' (' || p_actor_label || '): '$new$);
  execute d;
end $activation$;
revoke all on function security.mapping_module_activate_service_v1(uuid,text,integer,text,text) from public,anon,authenticated,service_role;
create or replace function security.mapping_module_activate_service_v1(p_provider uuid,p_module text,p_version integer,p_reason text) returns jsonb
language sql security definer set search_path='' as $fn$
  select security.mapping_module_activate_service_v1(p_provider,p_module,p_version,p_reason,'coordination')
$fn$;

create function security.mapping_autoswitch_apply_v1(p_provider uuid,p_module text,p_version integer,p_proof text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  last_version integer;
  event_id bigint;
  result jsonb;
  switch_reason text:='COORD-296 autoswitch '||gen_random_uuid();
begin
  begin
    perform 1 from pipeline.uni_adapter_mapping_versions where provider_id=p_provider and version=p_version for update nowait;
    perform 1 from catalogue.providers where id=p_provider for update nowait;
  exception when lock_not_available then return jsonb_build_object('deferred','activation_lock_busy');
  end;
  select active_version into last_version from pipeline.mapping_module_state where provider_id=p_provider and module=p_module for update;
  if last_version>=p_version or exists(select from pipeline.mapping_autoswitch_attempts a where
    (a.provider_id,a.module,a.version,a.qualification_key)=(p_provider,p_module,p_version,p_proof)) then
    return jsonb_build_object('deferred','activation_already_decided');
  end if;
  if p_module in ('fees','intakes') then
    result:=security.mapping_module_activate_service_v1(p_provider,p_module,p_version,switch_reason,'autoswitch');
  else
    result:=jsonb_build_object('activated',false,'reason','FIRST_CYCLE_PRODUCER_NOT_DEPLOYED',
      'module',p_module,'version',p_version);
  end if;
  if result->'activated'='true'::jsonb then
    select id into strict event_id from pipeline.mapping_module_activations where provider_id=p_provider and module=p_module
      and action='activate' and version=p_version and reason=switch_reason;
  end if;
  insert into pipeline.mapping_autoswitch_attempts(provider_id,module,version,qualification_key,previous_version,activation_id,activation)
    values(p_provider,p_module,p_version,p_proof,last_version,event_id,result);
  return result;
end $fn$;
revoke all on function security.mapping_autoswitch_apply_v1(uuid,text,integer,text) from public,anon,authenticated,service_role;

create table pipeline.mapping_autoswitch_cycle_receipts (
  attempt_id bigint not null references pipeline.mapping_autoswitch_attempts(id),
  workflow_id uuid not null references pipeline.university_runs(id),
  native_cycle_id uuid not null references pipeline.mdg_cycles(id),
  native_job_id uuid not null references pipeline.reader_jobs(id),
  row_id uuid not null,
  receipt_id bigint unique not null references pipeline.admin_control_events(id),
  primary key(attempt_id,workflow_id,row_id)
);
alter table pipeline.mapping_autoswitch_cycle_receipts enable row level security;
revoke all on pipeline.mapping_autoswitch_cycle_receipts from public,anon,authenticated,service_role;

create table pipeline.mapping_autoswitch_mdg_watches (
  attempt_id bigint not null references pipeline.mapping_autoswitch_attempts(id),
  workflow_id uuid not null references pipeline.university_runs(id),
  native_job_id uuid not null references pipeline.reader_jobs(id),
  primary key(attempt_id,workflow_id,native_job_id)
);
alter table pipeline.mapping_autoswitch_mdg_watches enable row level security;
revoke all on pipeline.mapping_autoswitch_mdg_watches from public,anon,authenticated,service_role;

create function security.mapping_autoswitch_capture_mdg_v1(p_cycle uuid,p_job uuid,p_module text,p_rows jsonb) returns integer
language plpgsql security definer set search_path='' as $fn$
declare
  scoped record;
  target regclass;
  item record;
  artifact pipeline.evidence_artifacts;
  receipt bigint;
  captured integer:=0;
begin
  target:=case p_module when 'fees' then 'catalogue.course_fees'::regclass
    when 'intakes' then 'catalogue.course_intakes'::regclass end;
  if target is null or jsonb_typeof(p_rows) is distinct from 'array' then return 0; end if;
  select a.id attempt_id,a.provider_id,a.version,u.id workflow_id into scoped
  from pipeline.mdg_cycles cy join pipeline.university_runs u on cy.requested_by='workflow:'||u.id
    and u.stage_state->>'cycle'=cy.id::text and u.template_key='university.standard' and not u.sandbox
  join pipeline.mapping_autoswitch_attempts a on a.provider_id=u.provider_id and a.module=p_module
    and a.activation_id is not null and a.rollback_id is null and a.attempted_at<=u.started_at
    and u.mapping_versions->>p_module=a.version::text
  join pipeline.mapping_module_state state on (state.provider_id,state.module,state.active_version)=(a.provider_id,a.module,a.version)
  join pipeline.reader_job_manifests manifest on manifest.job_id=p_job
  where cy.id=p_cycle and cy.jobs ? p_job::text
    and coalesce(cy.job_domains->>p_job::text,'both') in (p_module,'both')
    and exists(select from jsonb_array_elements(case when jsonb_typeof(manifest.mappings)='array'
      then manifest.mappings else '[]'::jsonb end) m
      where m->>'provider_id'=a.provider_id::text and m->>'mapping_version'=a.version::text)
    and not exists(select from pipeline.university_runs earlier where earlier.provider_id=u.provider_id and not earlier.sandbox
      and earlier.template_key=u.template_key and earlier.mapping_versions->>p_module=a.version::text
      and earlier.started_at>=a.attempted_at and (earlier.started_at,earlier.id)<(u.started_at,u.id))
  order by a.attempted_at desc,a.id desc limit 1;
  if not found then return 0; end if;
  insert into pipeline.mapping_autoswitch_mdg_watches values(scoped.attempt_id,scoped.workflow_id,p_job)
    on conflict do nothing;
  for item in
    with written as (
      select case when p_module='fees' then result->>'fee_id' else result->>'intake_id' end row_key,
        result->>'course_id' course_key,result->'first_cycle_after' after_write,position
      from jsonb_array_elements(p_rows) with ordinality r(result,position) where result->>'outcome'='admitted'
    )
    select distinct on (w.row_key) w.row_key::uuid row_id,w.course_key::uuid course_id,w.after_write from written w
    join catalogue.courses c on c.id::text=w.course_key and c.provider_id=scoped.provider_id
    where pg_input_is_valid(w.row_key,'uuid') and pg_input_is_valid(w.course_key,'uuid')
      and not exists(select from pipeline.mapping_autoswitch_cycle_receipts e where e.attempt_id=scoped.attempt_id
        and e.workflow_id=scoped.workflow_id and e.row_id::text=w.row_key)
    order by w.row_key,w.position desc
  loop
    if jsonb_typeof(item.after_write) is distinct from 'object'
       or item.after_write->>'course_id' is distinct from item.course_id::text then
      raise exception 'D56: admitted write lacked native expected values for %',item.row_id;
    end if;
    select * into artifact from pipeline.evidence_artifacts e where e.id::text=item.after_write->>'evidence_id';
    insert into pipeline.admin_control_events(area,action,target,detail)
      values(p_module,'autoswitch_first_cycle_write',item.row_id::text,
        jsonb_build_object('contract','pilot_write_v1','by','autoswitch','write','insert','table',target::text,
          'row_id',item.row_id,'course_id',item.course_id,'provider_id',scoped.provider_id,'source_id',item.after_write->'source_id',
          'batch',scoped.workflow_id,'cycle_id',p_cycle,'reader_job_id',p_job,'mapping_version',scoped.version,
          'after',item.after_write,'evidence',jsonb_build_object('id',artifact.id,'sha256',artifact.content_hash,'storage_path',artifact.storage_path)))
      returning id into receipt;
    insert into pipeline.mapping_autoswitch_cycle_receipts values
      (scoped.attempt_id,scoped.workflow_id,p_cycle,p_job,item.row_id,receipt);
    captured:=captured+1;
  end loop;
  return captured;
end $fn$;
revoke all on function security.mapping_autoswitch_capture_mdg_v1(uuid,uuid,text,jsonb) from public,anon,authenticated,service_role;

-- Pass expected values from the admitted input so the checker independently reads the target.
do $native_expectations$
declare
  fees text:=pg_get_functiondef('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure);
  intakes text:=pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure);
  fee_anchor text:=$old$v_res := jsonb_build_object('outcome', 'admitted', 'fee_id', v_id);$old$;
  intake_anchor text:=$old$v_res := jsonb_build_object('outcome', 'admitted', 'intake_id', v_id);$old$;
begin
  if md5(fees)<>'e8b4ff39277884f055102eecd02adaab' or md5(intakes)<>'7d5b02313b3fe028f2c76c7f19e3bb57'
     or (length(fees)-length(replace(fees,fee_anchor,'')))/length(fee_anchor)<>1
     or (length(intakes)-length(replace(intakes,intake_anchor,'')))/length(intake_anchor)<>1 then
    raise exception 'DEVC: native writer expected values baseline changed';
  end if;
  execute replace(fees,fee_anchor,$new$v_res := jsonb_build_object('outcome', 'admitted', 'fee_id', v_id);
    if p_owner like 'reader_job:%' then
      v_res := v_res || jsonb_build_object('first_cycle_after',jsonb_build_object(
        'course_id',r->>'course_id','fee_year',(r->>'fee_year')::integer,'audience',coalesce(r->>'audience','international'),
        'fee_type',coalesce(r->>'fee_type','provider_current_tuition'),'amount',(a->>'amount')::numeric,
        'currency_code',coalesce(r->>'currency_code','AUD'),'basis',a->>'basis','status','active',
        'source_id',r->>'source_id','evidence_id',r->>'evidence_id'));
    end if;$new$);
  execute replace(intakes,intake_anchor,$new$v_res := jsonb_build_object('outcome', 'admitted', 'intake_id', v_id,
    'first_cycle_after',jsonb_build_object('course_id',r.course_id,'intake_year',r.y,
      'intake_label',coalesce(r.period,to_char(r.d,'FMMonth')),'start_date',r.d,'campus_id',v_campus,
      'status','active','source_id',security.coverage_sweep_source(r.provider_id),'evidence_id',r.evidence_id));$new$);
end $native_expectations$;

do $capture$
declare
  d text:=pg_get_functiondef('security.mdg_cycle_admit_v1(uuid)'::regprocedure);
  anchor text:=$old$    v_i := case when v_dom in ('intakes', 'both') then security.reader_job_admit_intakes_governed_v1(jb::uuid, 'mdg_cycle:' || p_cycle) end;$old$;
begin
  if md5(d)<>'d253da6f2f06caeb4d751a7c30c53afe' or (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
    raise exception 'DEVC: native admission writer integration baseline changed'; end if;
  execute replace(d,anchor,anchor||$new$
    perform security.mapping_autoswitch_capture_mdg_v1(p_cycle,jb::uuid,'fees',
      case when v_f->>'note'='no fee readings' then '[]'::jsonb else v_f#>'{admit,rows}' end);
    perform security.mapping_autoswitch_capture_mdg_v1(p_cycle,jb::uuid,'intakes',
      case when v_i->>'note'='no intake readings' then '[]'::jsonb else v_i#>'{admit,rows}' end);$new$);
end $capture$;

create function security.mapping_autoswitch_cycle_evidence_v1(p_attempt bigint) returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare
  switched pipeline.mapping_autoswitch_attempts;
  cycle pipeline.university_runs;
  ids bigint[];
  captured integer;
  invalid integer;
  measured integer;
  settled integer;
begin
  select * into switched from pipeline.mapping_autoswitch_attempts where id=p_attempt and activation_id is not null;
  if not found then return jsonb_build_object('status','no_activation'); end if;
  select u.* into cycle from pipeline.university_runs u where u.provider_id=switched.provider_id and not u.sandbox
    and u.template_key in ('university.standard','provider.small') and u.started_at>=switched.attempted_at
    and u.mapping_versions->>switched.module=switched.version::text
    and (switched.first_cycle_id is null or u.id=switched.first_cycle_id)
    order by u.started_at,u.id limit 1;
  if not found or cycle.state<>'done' or cycle.ended_at is null then
    return jsonb_build_object('status','first_cycle_pending','cycle',cycle.id);
  end if;
  select array_agg(x.receipt_id order by x.receipt_id) into ids from pipeline.mapping_autoswitch_cycle_receipts x
    where x.attempt_id=p_attempt and x.workflow_id=cycle.id;
  if ids is null and switched.module in ('fees','intakes') and exists (
    select from pipeline.mdg_cycles cy
    cross join lateral (
      select count(*) jobs,count(w.native_job_id) checked
      from jsonb_array_elements_text(cy.jobs) x(job)
      join pipeline.reader_job_manifests j on j.job_id::text=x.job
      left join pipeline.mapping_autoswitch_mdg_watches w on w.attempt_id=p_attempt
        and w.workflow_id=cycle.id and w.native_job_id=j.job_id
      where coalesce(cy.job_domains->>x.job,'both') in (switched.module,'both')
        and exists(select from jsonb_array_elements(j.mappings) m
          where m->>'provider_id'=switched.provider_id::text and m->>'mapping_version'=switched.version::text)
    ) work
    where cy.id::text=cycle.stage_state->>'cycle' and cy.requested_by='workflow:'||cycle.id
      and cy.state='ended' and work.jobs>0 and work.jobs=work.checked
  ) then
    return jsonb_build_object('status','first_cycle_zero_writes_confirmed','cycle',cycle.id,'writes',0);
  end if;
  if ids is null then
  if jsonb_typeof(cycle.stage_state->'d57_receipts') is distinct from 'array'
    or exists(select from jsonb_array_elements_text(
      case when jsonb_typeof(cycle.stage_state->'d57_receipts')='array'
        then cycle.stage_state->'d57_receipts' else '[]'::jsonb end) x where not pg_input_is_valid(x,'bigint')) then
    return jsonb_build_object('status','first_cycle_receipt_attribution_missing','cycle',cycle.id);
  end if;
  select array_agg(distinct e.id order by e.id) into ids
  from jsonb_array_elements_text(cycle.stage_state->'d57_receipts') x
  join pipeline.admin_control_events e on e.id=x::bigint and e.created_at between cycle.started_at and cycle.ended_at
    and e.detail->>'contract'='pilot_write_v1' and e.detail->>'provider_id'=switched.provider_id::text
    and e.detail->>'batch'=cycle.id::text and e.detail->>'mapping_version'=switched.version::text
  where (switched.module,e.detail->>'table') in (('fees','catalogue.course_fees'),('intakes','catalogue.course_intakes'),
    ('entry','catalogue.course_entry_requirements'),('entry','catalogue.provider_entry_matrix'),
    ('english','catalogue.course_english_requirements'),('scholarships','scholarship.scholarships'));
  end if;
  if ids is null then return jsonb_build_object('status','first_cycle_no_attributed_writes','cycle',cycle.id); end if;
  select count(*),count(v.id),count(*) filter(where v.state='invalid'),
    count(*) filter(where v.state in ('valid','invalid')) into captured,measured,invalid,settled from unnest(ids) x
  left join lateral(select o.id,o.state from pipeline.pilot_write_outcomes o where o.receipt_event_id=x order by o.id desc limit 1) v on true;
  return jsonb_build_object('status','measured','cycle',cycle.id,'receipts',ids,
    'writes',captured,'measured',measured,'settled',settled,'invalid',invalid,'pct_invalid',100.0*invalid/nullif(captured,0));
end $fn$;
revoke all on function security.mapping_autoswitch_cycle_evidence_v1(bigint) from public,anon,authenticated,service_role;

-- Only the scheduler's own current activation can pass this private error-budget route.
create function security.mapping_autoswitch_rollback_v1(p_attempt bigint) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  switched pipeline.mapping_autoswitch_attempts;
  evidence jsonb;
  current_version integer;
  latest_activation bigint;
  rollback_event bigint;
  cause text;
  result jsonb;
  gap bigint;
  flag bigint;
begin
  select * into switched from pipeline.mapping_autoswitch_attempts where id=p_attempt and activation_id is not null for update;
  if not found or switched.rollback_id is not null then return jsonb_build_object('rolled_back',false,'reason','no_open_auto_activation'); end if;
  if not exists(select from pipeline.mapping_module_state m
      where (m.provider_id,m.module,m.active_version)=(switched.provider_id,switched.module,switched.version))
      or switched.activation_id is distinct from (select max(a.id) from pipeline.mapping_module_activations a
        where (a.provider_id,a.module)=(switched.provider_id,switched.module)) then
    return jsonb_build_object('rolled_back',false,'reason','a_newer_activation_or_rollback_exists');
  end if;
  evidence:=security.mapping_autoswitch_cycle_evidence_v1(p_attempt);
  if evidence->>'status' is distinct from 'measured' then return jsonb_build_object('rolled_back',false,'evidence',evidence); end if;
  if (evidence->>'pct_invalid')::numeric<=security.pipeline_num_v1('autoswitch.first_cycle_invalid_pct',5) then
    return jsonb_build_object('rolled_back',false,'evidence',evidence);
  end if;

  perform 1 from catalogue.providers where id=switched.provider_id for update;
  select active_version into current_version from pipeline.mapping_module_state
    where provider_id=switched.provider_id and module=switched.module for update;
  select id into latest_activation from pipeline.mapping_module_activations
    where provider_id=switched.provider_id and module=switched.module order by id desc limit 1;
  if current_version is distinct from switched.version or latest_activation is distinct from switched.activation_id then
    return jsonb_build_object('rolled_back',false,'reason','a_newer_activation_or_rollback_exists','evidence',evidence);
  end if;
  cause:='COORD-296 autoswitch first-cycle invalid budget: '||(evidence->>'invalid')||'/'||(evidence->>'writes');
  update pipeline.mapping_module_state set active_version=switched.previous_version,updated_at=now()
    where provider_id=switched.provider_id and module=switched.module;
  insert into pipeline.mapping_module_activations(provider_id,module,action,version,previous_version,actor,actor_label,reason)
    values(switched.provider_id,switched.module,'rollback',switched.previous_version,switched.version,null,'autoswitch',cause)
    returning id into rollback_event;
  result:=jsonb_build_object('rolled_back',true,'activation',switched.activation_id,'rollback',rollback_event,
    'from_version',switched.version,'to_version',switched.previous_version,
    'mapping_version',security.mapping_module_sync_v1(switched.provider_id),'evidence',evidence);
  gap:=security.engine_gap_open_v1('d68_roadblock','university',switched.provider_id::text,switched.provider_id,
    switched.module,result||jsonb_build_object('class_key','hold_rate','reason',cause),
    'brain-detector','activation:'||switched.activation_id);
  insert into pipeline.enrichment_flags(entity,entity_key,provider_id,field,reason_code,reason,source,kind,evidence)
    values('module_activation',switched.activation_id::text,switched.provider_id,switched.module,
      'autoswitch_first_cycle_invalid',cause,'autoswitch','hard',jsonb_build_object('gap_id',gap))
    returning id into flag;
  insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version,state,finished_at)
    select gap,flag,p.class_key,p.version,'exception',now()
    from pipeline.brain_playbooks p where p.class_key='hold_rate' order by p.active desc,p.version desc limit 1;
  update pipeline.mapping_autoswitch_attempts set rollback_id=rollback_event,rolled_back_at=now(),
    rollback=result,first_cycle_id=(evidence->>'cycle')::uuid,
    first_cycle_receipts=array(select value::bigint from jsonb_array_elements_text(evidence->'receipts'))
    where id=p_attempt;
  return result;
end $fn$;
revoke all on function security.mapping_autoswitch_rollback_v1(bigint) from public,anon,authenticated,service_role;

create table pipeline.mapping_autoswitch_clock (
  singleton boolean primary key check(singleton),
  next_at timestamptz not null
);
alter table pipeline.mapping_autoswitch_clock enable row level security;
revoke all on pipeline.mapping_autoswitch_clock from public,anon,authenticated,service_role;
insert into pipeline.mapping_autoswitch_clock values(true,now());
insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','autoswitch.on','Automatic D56 switch-on','Permit the separate scheduled D56 switch-on and first-cycle error budget.',
  'number','0',0,1,'switch',3556,'D56','security.mapping_autoswitch_tick_v1','COORD-296'),
('pipeline','autoswitch.interval_minutes','Minutes between D56 runs','Minimum interval between actual D56 dispatch runs.',
  'number','15',1,1440,'minutes',3557,'D56','security.mapping_autoswitch_tick_v1','COORD-296'),
('pipeline','autoswitch.first_cycle_invalid_pct','First-cycle D56 invalid limit','Rollback the exact activation when invalid receipts exceed this share of all its first-cycle writes.',
  'number','5',0,100,'percent',3558,'D56','security.mapping_autoswitch_rollback_v1','COORD-296'),
('pipeline','autoswitch.batch_size','D56 work per scheduled firing','Maximum activation candidates and error-budget watches evaluated in each firing.',
  'number','40',1,200,'items',3559,'D56','security.mapping_autoswitch_tick_v1','COORD-296');

do $handoff$
declare
  d text:=pg_get_functiondef('security.workflow_requalify_stage_v1(uuid,text,jsonb)'::regprocedure);
  anchor text:=$old$  -- Protect the D56 handoff against concurrent manual or engine activation.$old$;
  tail text:=$new$  update pipeline.workflow_requalifications set finished_at=now(),
    result=result||jsonb_build_object('d56_pending',true)
  where run_id=p_run;
  return jsonb_build_object('status','done','n_out',1,
    'detail',jsonb_build_object('job',work.job_id,'qualified_version',saved,'module',work.module,'d56_pending',true));
end $function$$new$;
begin
  if md5(d)<>'001451288e921a90e2cf9d7574ce1eeb' or (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
    raise exception 'DEVC: D60 handoff baseline changed'; end if;
  execute left(d,strpos(d,anchor)-1)||tail;
end $handoff$;

create function security.mapping_autoswitch_tick_v1() returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  row_data record;
  result jsonb;
  done_count integer:=0;
  refused_count integer:=0;
  rollback_count integer:=0;
  batch_size integer:=security.pipeline_num_v1('autoswitch.batch_size',40)::integer;
begin
  if security.pipeline_num_v1('autoswitch.on',0)<>1 then return jsonb_build_object('off',true); end if;
  if not pg_try_advisory_xact_lock(hashtext('mapping-autoswitch-tick')) then
    return jsonb_build_object('busy',true);
  end if;
  update pipeline.mapping_autoswitch_clock
    set next_at=now()+make_interval(mins=>security.pipeline_num_v1('autoswitch.interval_minutes',15)::integer)
  where singleton and next_at<=now();
  if not found then return jsonb_build_object('not_due',true); end if;
  for row_data in select a.id from pipeline.mapping_autoswitch_attempts a where a.activation_id is not null
    and a.rollback_id is null and a.first_cycle_checked_at is null
    order by a.last_budget_watch_at nulls first,a.id limit batch_size
  loop
    result:=security.mapping_autoswitch_rollback_v1(row_data.id);
    update pipeline.mapping_autoswitch_attempts set last_budget_watch_at=now() where id=row_data.id;
    if result->'rolled_back'='true'::jsonb then
      rollback_count:=rollback_count+1;
    elsif result->>'reason'='a_newer_activation_or_rollback_exists'
      or result#>>'{evidence,status}'='first_cycle_zero_writes_confirmed'
      or (result#>>'{evidence,status}'='measured' and result#>>'{evidence,settled}'=result#>>'{evidence,writes}') then
      update pipeline.mapping_autoswitch_attempts set first_cycle_checked_at=now(),rollback=result,
        first_cycle_id=(result#>>'{evidence,cycle}')::uuid,
        first_cycle_receipts=array(select value::bigint from jsonb_array_elements_text(result#>'{evidence,receipts}'))
        where id=row_data.id;
    end if;
  end loop;
  for row_data in select * from security.mapping_autoswitch_candidates_v1(batch_size) loop
    result:=security.mapping_autoswitch_apply_v1(row_data.provider_id,row_data.module,row_data.version,row_data.qualification_key);
    done_count:=done_count+case when result->'activated'='true'::jsonb then 1 else 0 end;
    refused_count:=refused_count+case when result->'activated'='false'::jsonb then 1 else 0 end;
  end loop;
  return jsonb_build_object('switched_on',done_count,'refused',refused_count,'rolled_back',rollback_count);
end $fn$;
revoke all on function security.mapping_autoswitch_tick_v1() from public,anon,authenticated,service_role;

-- The target checks a durable due time against the setting. No separate cron entry.
insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('mapping-autoswitch',null,'select security.mapping_autoswitch_tick_v1()',md5('select security.mapping_autoswitch_tick_v1()'),
 '* * * * *','A',4,true,'live',30000,interval '20 minutes','Explicit D56 switch-on, default 15 minutes; the setting governs work due time.');
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('mapping-autoswitch','Platform upkeep',24,'Automatic D56 switch-on',
 'Activates the latest evidenced per-module version. Evaluates exact first-cycle writes and records a bounded rollback.',6,true,null);

alter table pipeline.brain_hourly_digest add column switched_on integer not null default 0,
  add column switch_refused integer not null default 0,add column switch_rolled_back integer not null default 0;
do $digest$
declare
  d text:=pg_get_functiondef('security.brain_tick_v1()'::regprocedure);
  anchor text:=$old$  return jsonb_build_object('opened',opened_count,'checked',checked_count,'hour',bucket);$old$;
begin
  if (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then raise exception 'DEVC: brain digest baseline changed'; end if;
  execute replace(d,anchor,$new$  update pipeline.brain_hourly_digest set
    switched_on=(select count(*) from pipeline.mapping_autoswitch_attempts a where a.attempted_at>=bucket and a.activation_id is not null),
    switch_refused=(select count(*) from pipeline.mapping_autoswitch_attempts a where a.attempted_at>=bucket and a.activation_id is null),
    switch_rolled_back=(select count(*) from pipeline.mapping_autoswitch_attempts a where a.rolled_back_at>=bucket)
  where hour=bucket;
$new$||anchor);
end $digest$;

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
  execute call.call_sql into received;
  if received->'off' is distinct from 'true'::jsonb then
    raise exception 'DEVC: bootstrap switch did not prevent scheduled activation'; end if;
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
