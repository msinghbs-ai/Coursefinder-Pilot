-- CF-247 s1699, COORD-283. Hourly AU field coverage and signed Admin reads for Streams and Onboarding.
-- Replaces: security.workflow_requalify_pin_v1, security.workflow_requalify_stage_v1 and security.engine_module_qualify_v1.
-- Retires: nothing.

create table pipeline.brain_streams_hourly (
  hour timestamptz primary key,
  reporting_year integer not null check (reporting_year between 2000 and 2200),
  types jsonb not null check (jsonb_typeof(types)='array'),
  observed_at timestamptz not null
);
comment on table pipeline.brain_streams_hourly is 'Hourly AU course coverage grouped by registry provider type. Each denominator is the active course cohort for that provider type.';
alter table pipeline.brain_streams_hourly enable row level security;
revoke all on pipeline.brain_streams_hourly from public,anon,authenticated,service_role;

create function security.brain_streams_capture_v1(p_at timestamptz default now()) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  bucket timestamptz:=date_trunc('hour',p_at,'UTC');
  reporting_year integer:=extract(year from p_at at time zone 'Australia/Sydney')::int
     + security.pipeline_num_v1('gates.fee_year_ahead',1)::int;
  from_date date:=make_date(reporting_year,1,1);
  to_date date:=make_date(reporting_year+1,1,1);
  coverage jsonb;
begin
  if not pg_try_advisory_xact_lock(hashtext('brain-streams-hourly')) then return jsonb_build_object('busy',true); end if;
  with active_courses as materialized (
    select c.id,p.id as provider_id,coalesce(t.code,'unclassified') as provider_type
    from catalogue.courses c join catalogue.providers p on p.id=c.provider_id
    join ref.countries country on country.id=p.country_id and country.iso_alpha2='AU'
    left join ref.provider_types t on t.id=p.provider_type_id
    where c.lifecycle_status='active'
  ), fee_courses as (
    select distinct f.course_id from active_courses a join catalogue.course_fees f on f.course_id=a.id
    where f.status='active' and f.audience='international' and f.fee_year=reporting_year and f.amount is not null
  ), dated_courses as (
    select distinct i.course_id from active_courses a join catalogue.course_intakes i on i.course_id=a.id
    where i.status='active' and i.intake_year=reporting_year and i.start_date>=from_date and i.start_date<to_date
  ), admitted as (
    select g.course_id,
      bool_or(g.attribute='academic_entry') as entry,
      bool_or(g.attribute='official_url') as links,
      bool_or(g.attribute='english') as english,
      bool_or(g.attribute='description') as description
    from active_courses a join pipeline.course_attribute_coverage g on g.course_id=a.id and g.provider_id=a.provider_id
    where g.state='admitted' and g.attribute in ('academic_entry','official_url','english','description')
    group by g.course_id
  ), counts as (
    select a.provider_type,count(distinct a.provider_id) providers,count(*) courses,
      count(f.course_id) fees,count(i.course_id) intakes,count(*) filter(where c.entry) entry,
      count(*) filter(where c.links) links,count(*) filter(where c.english) english,
      count(*) filter(where c.description) description
    from active_courses a left join fee_courses f on f.course_id=a.id
    left join dated_courses i on i.course_id=a.id left join admitted c on c.course_id=a.id
    group by a.provider_type
  )
  select coalesce(jsonb_agg(jsonb_build_object('provider_type',r.provider_type,'providers',r.providers,'courses',r.courses,
    'fields',jsonb_build_object('fees',r.fees,'intakes',r.intakes,'entry',r.entry,'links',r.links,
      'english',r.english,'description',r.description)) order by r.provider_type),'[]') into coverage from counts r;

  insert into pipeline.brain_streams_hourly as dst(hour,reporting_year,types,observed_at)
  values(bucket,reporting_year,coverage,p_at)
  on conflict(hour) do update
  set reporting_year=excluded.reporting_year,types=excluded.types,observed_at=excluded.observed_at
  where dst.observed_at<=excluded.observed_at;
  return jsonb_build_object('hour',bucket,'provider_types',jsonb_array_length(coverage));
end $fn$;
revoke all on function security.brain_streams_capture_v1(timestamptz) from public,anon,authenticated,service_role;

create function public.admin_brain_streams_v1() returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare snapshot pipeline.brain_streams_hourly;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(),0)<6 then
    raise exception 'Signed Platform Admin required' using errcode='42501';
  end if;
  select * into snapshot from pipeline.brain_streams_hourly order by hour desc limit 1;
  return jsonb_build_object('country','AU','hour',snapshot.hour,'observed_at',snapshot.observed_at,
    'reporting_year',snapshot.reporting_year,'provider_types',coalesce(snapshot.types,'[]'));
end $fn$;
revoke all on function public.admin_brain_streams_v1() from public,anon,authenticated,service_role;
grant execute on function public.admin_brain_streams_v1() to authenticated;

create function public.admin_brain_onboarding_v1() returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare
  data jsonb;
  providers jsonb;
  inductions jsonb;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(),0)<6 then
    raise exception 'Signed Platform Admin required' using errcode='42501';
  end if;
  with latest as (
    select distinct on (template_key) template_key,version,label
    from pipeline.workflow_templates
    where state='active' and template_key in ('university.standard','university.requalify','provider.small')
    order by template_key,version desc
  ), rollup as (
    select t.template_key,t.version,t.label,count(r.id) filter(where r.state not in ('done','failed','refused') and r.next_at is not null) due,
      count(r.id) filter(where r.state not in ('done','failed','refused') and r.next_at is null and r.report ? 'held') held,
      count(r.id) filter(where r.state='done' and r.ended_at>=now()-interval '24 hours') done_24h
    from latest t left join pipeline.university_runs r on (r.template_key,r.template_version)=(t.template_key,t.version)
       and (r.ended_at is null or r.ended_at>=now()-interval '24 hours')
    group by t.template_key,t.version,t.label
  )
  select coalesce(jsonb_agg(to_jsonb(r) order by r.template_key),'[]') into data from rollup r;
  select coalesce(jsonb_agg(to_jsonb(p) order by p.country_code,p.status),'[]') into providers
  from (
    select c.iso_alpha2 as country_code,o.status,count(*) total
    from pipeline.provider_onboarding o join catalogue.providers p on p.id=o.provider_id
    join ref.countries c on c.id=p.country_id
    where o.finished_at is null or o.finished_at>=now()-interval '24 hours'
    group by c.iso_alpha2,o.status
  ) p;
  select coalesce(jsonb_agg(to_jsonb(i) order by i.country_code,i.status),'[]') into inductions
  from (
    select d.country_code,d.status,count(*) total from pipeline.layer1_source_inductions d
    where d.status in ('draft','dry_run','review') or d.updated_at>=now()-interval '24 hours'
    group by d.country_code,d.status
  ) i;
  return jsonb_build_object('workflows',data,'providers',providers,'source_inductions',inductions,'observed_at',now());
end $fn$;
revoke all on function public.admin_brain_onboarding_v1() from public,anon,authenticated,service_role;
grant execute on function public.admin_brain_onboarding_v1() to authenticated;

-- Stream B may treat a write as read back only when its latest D57 outcome
-- is valid and the canonical target still belongs to the enrolled provider.
create function security.brain_small_provider_readback_v1(p_run uuid,p_receipts bigint[]) returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare
  scoped_run pipeline.university_runs;
  results jsonb;
  verified integer;
begin
  select u.* into scoped_run from pipeline.university_runs u
  join catalogue.providers p on p.id=u.provider_id
  join ref.countries c on c.id=p.country_id and c.iso_alpha2='AU'
  left join ref.provider_types t on t.id=p.provider_type_id
  where u.id=p_run and u.template_key='provider.small' and not u.sandbox
    and coalesce(t.code,'') not in ('university','university_college');
  if not found then return jsonb_build_object('passed',false,'reason','PROVIDER_SMALL_OUT_OF_SCOPE'); end if;
  if coalesce(cardinality(p_receipts),0) not between 1 and 1000
    or cardinality(p_receipts)<>(select count(distinct receipt) from unnest(p_receipts) receipt) then
    return jsonb_build_object('passed',false,'reason','EXACT_DISTINCT_RECEIPTS_REQUIRED');
  end if;

  with evidence as (
    select wanted.receipt, e.id as event_id,v.id as outcome_id,v.state,v.reason,v.target_table,
      case when v.target_row ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then v.target_row::uuid end as row_id
    from unnest(p_receipts) wanted(receipt)
    left join pipeline.admin_control_events e on e.id=wanted.receipt and e.created_at>=scoped_run.started_at
      and (e.action='pilot_write_v1' or e.detail->>'contract'='pilot_write_v1')
    left join lateral (
      select result.id,result.state,result.reason,result.target_table,result.target_row
      from pipeline.pilot_write_outcomes result where result.receipt_event_id=e.id order by result.id desc limit 1
    ) v on true
  ), bindings as (
    select e.*,case e.target_table
      when 'catalogue.courses' then e.row_id
      when 'catalogue.course_fees' then (select f.course_id from catalogue.course_fees f where f.id=e.row_id)
      when 'catalogue.course_intakes' then (select i.course_id from catalogue.course_intakes i where i.id=e.row_id)
      when 'catalogue.course_entry_requirements' then (select a.course_id from catalogue.course_entry_requirements a where a.id=e.row_id)
      when 'catalogue.course_english_requirements' then (select l.course_id from catalogue.course_english_requirements l where l.id=e.row_id)
    end as course_id
    from evidence e
  ), dispositions as (
    select b.receipt,b.outcome_id,b.reason as validator_reason,
      case
        when b.event_id is null then 'D57_RECEIPT_REQUIRED'
        when b.outcome_id is null then 'D57_VALIDATION_PENDING'
        when b.state<>'valid' then 'D57_VALIDATION_HELD'
        when exists(select from catalogue.courses c where c.id=b.course_id and c.provider_id=scoped_run.provider_id
          and c.lifecycle_status='active') then 'verified'
        else 'D57_TARGET_OUT_OF_SCOPE'
      end as status
    from bindings b
  )
  select jsonb_agg(to_jsonb(d) order by d.receipt),count(*) filter(where d.status='verified')
    into results,verified from dispositions d;
  return jsonb_build_object('passed',verified=cardinality(p_receipts),'verified',verified,
    'receipt_count',cardinality(p_receipts),'results',results);
end $fn$;
revoke all on function security.brain_small_provider_readback_v1(uuid,bigint[]) from public,anon,authenticated,service_role;

-- Build stages pass the exact write-event IDs for their field in stage_state.
create function security.brain_small_provider_validate_stage_v1(p_run uuid,p_kind text,p_config jsonb) returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare
  batch jsonb;
  receipts bigint[];
  proof jsonb;
begin
  if p_kind is distinct from 'small_provider_validate_receipts' then
    return jsonb_build_object('status','held','reason','D57_STAGE_KIND_MISMATCH');
  end if;
  select stage_state->'d57_receipts' into batch from pipeline.university_runs where id=p_run;
  if jsonb_typeof(batch) is distinct from 'array' then
    return jsonb_build_object('status','held','reason','D57_EXACT_BATCH_REQUIRED');
  end if;
  if jsonb_array_length(batch) not between 1 and 1000
    or exists(select from jsonb_array_elements_text(batch) id where id is null or id !~ '^[1-9][0-9]{0,17}$') then
    return jsonb_build_object('status','held','reason','D57_EXACT_BATCH_REQUIRED');
  end if;
  select array_agg(id::bigint) into receipts from jsonb_array_elements_text(batch) id;
  proof:=security.brain_small_provider_readback_v1(p_run,receipts);
  if proof->'passed'='true'::jsonb then
    return jsonb_build_object('status','done','n_out',proof->'verified','detail',proof);
  elsif proof->'results' @> '[{"status":"D57_VALIDATION_PENDING"}]'::jsonb and not exists (
    select from jsonb_array_elements(proof->'results') r
    where r->>'status' not in ('verified','D57_VALIDATION_PENDING')
  ) then
    return jsonb_build_object('status','wait','reason','D57_VALIDATION_PENDING');
  end if;
  return jsonb_build_object('status','held','reason',coalesce(proof->>'reason','D57_BATCH_READBACK_HELD'),'detail',proof);
end $fn$;
revoke all on function security.brain_small_provider_validate_stage_v1(uuid,text,jsonb) from public,anon,authenticated,service_role;

insert into pipeline.workflow_engine_kinds(kind,step,handler,description)
values('small_provider_validate_receipts','validate','security.brain_small_provider_validate_stage_v1(uuid,text,jsonb)'::regprocedure,
  'Check the exact Stage B D57 receipt list against the latest validator outcome and provider scope before publishing.');

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('brain-streams',null,'select security.brain_streams_capture_v1()',md5('select security.brain_streams_capture_v1()'),
  '43 * * * *','A',4,true,'live',10000,interval '3 hours','COORD-283 hourly AU coverage by provider type and field.');
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('brain-streams','Platform upkeep',27,'Record AU Streams coverage',
  'Captures hourly AU course field coverage and denominators for each registered provider type.',6,true,null);

-- Some provider-owned policy pages predate the generic provider metadata.
-- Accept the missing header only when the queued job and all stored source items prove the same owner.
do $pre$
begin
  if md5(pg_get_functiondef('security.workflow_requalify_pin_v1(uuid,uuid,integer,text)'::regprocedure))
       is distinct from '8aa7516ea353180ba714cee1b6c8968f'
    or md5(pg_get_functiondef('security.workflow_requalify_stage_v1(uuid,text,jsonb)'::regprocedure))
       is distinct from '4487eb581356085ebeb7fc2d1f2913be' then
    raise exception 's1699: P0 requalify baseline changed';
  end if;
end $pre$;

create or replace function security.workflow_requalify_pin_v1(p_job uuid,p_provider uuid,p_version int,p_sha256 text)
returns void language plpgsql security definer set search_path='' as $fn$
declare
  pinned pipeline.uni_adapter_mapping_versions;
  manifest pipeline.reader_job_manifests;
  queued_settings jsonb;
  exact_slot boolean;
begin
  select * into pinned from pipeline.uni_adapter_mapping_versions v where (v.provider_id,v.version)=(p_provider,p_version)
    and encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex')=p_sha256;
  if not found then raise exception using errcode='PZ057',message='Qualification mapping hash did not match the requesting draft'; end if;
  select * into manifest from pipeline.reader_job_manifests where job_id=p_job and pilot_tag='module-qualification' for update;
  if not found then raise exception using errcode='PZ057',message='Qualification job did not record a manifest'; end if;

  exact_slot:=jsonb_array_length(manifest.mappings)=1 and manifest.mappings->0->>'provider_id'=p_provider::text
    and manifest.mappings->0->>'mapping_sha256'=p_sha256;
  if exact_slot is not true then
    select d.body->'settings' into queued_settings from pipeline.reader_dispatch_queue d where d.job_id=p_job;
    if jsonb_array_length(manifest.mappings) is distinct from 0 or manifest.route is distinct from 'page_text_v1'
      or manifest.items_count is distinct from jsonb_array_length(manifest.items) or manifest.items_count=0
      or queued_settings->'mapping' is distinct from pinned.mapping
      or encode(sha256(convert_to(queued_settings::text,'UTF8')),'hex') is distinct from manifest.settings_json_sha256
      or exists (
        select from jsonb_array_elements(manifest.items) item where not exists (
          select from pipeline.evidence_artifacts e
          cross join lateral (select pipeline.evidence_provider_v1(e.entity_id,e.metadata,e.id) as provider_id) resolved
          where e.id::text=item->>'evidence_id' and e.content_hash=item->>'sha256' and e.storage_path is not null
            and (resolved.provider_id=p_provider or (resolved.provider_id is null
              and e.source_url ~ '^https?://[A-Za-z0-9.-]+([/?#]|$)'
              and security.provider_page_host_v1(p_provider,e.source_url)='own'
              and (e.entity_id=p_provider or exists (
                select from pipeline.current_module_comparison_cases c
                where c.provider_id=p_provider and c.evidence_id=e.id and c.evidence_sha256=e.content_hash
                  and c.module in ('english','entry','scholarships')
              ))))
        )
      ) then raise exception using errcode='PZ057',message='Qualification job did not prove the exact provider and manifest'; end if;
  end if;

  update pipeline.reader_job_manifests m
  set mappings=jsonb_build_array(coalesce(m.mappings->0,'{}')||jsonb_build_object('provider_id',p_provider,
    'mapping_version',p_version,'mapping_state',pinned.state,'mapping_sha256',p_sha256))
  where m.job_id=p_job;
end $fn$;

do $typed$
declare d text:=pg_get_functiondef('security.workflow_requalify_stage_v1(uuid,text,jsonb)'::regprocedure);
  submit_start constant text:=$a$  if work.job_id is null then
    if work.module$a$;
  submit_end constant text:=$a$    perform security.workflow_requalify_pin_v1(job,work.provider_id,work.draft_version,work.mapping_sha256);
    update pipeline.workflow_requalifications$a$;
begin
  if strpos(d,submit_start)=0 or strpos(d,submit_end)=0 then raise exception 's1699: requalify submission baseline changed'; end if;
  d:=replace(d,submit_start,$a$  if work.job_id is null then
    begin
    if work.module$a$);
  d:=replace(d,submit_end,$a$    perform security.workflow_requalify_pin_v1(job,work.provider_id,work.draft_version,work.mapping_sha256);
    exception when sqlstate 'PZ057' then
      return security.workflow_requalify_hold_v1(p_run,'READER_MANIFEST_UNPROVEN',jsonb_build_object('reason',sqlerrm));
    end;
    update pipeline.workflow_requalifications$a$);
  if strpos(d,$a$answer:=public.svc_ondemand_submit_v1(work.provider_id,'fields_v1',sample,'module-qualification',draft.mapping,null,v_reason);$a$)=0
    then raise exception 's1699: fields reader submission baseline changed'; end if;
  d:=replace(d,$a$answer:=public.svc_ondemand_submit_v1(work.provider_id,'fields_v1',sample,'module-qualification',draft.mapping,null,v_reason);$a$,
    $a$answer:=public.svc_ondemand_submit_v1(work.provider_id,'fields_v1',sample,'module-qualification',draft.mapping,null,v_reason,
      'fields-v1-requal-'||p_run);$a$);
  execute d;
end $typed$;

-- A failed manifest guard rolled back the first submission. Resume just that class of held runs.
update pipeline.university_runs u set next_at=now(),lease_until=null,
  report=(u.report-'held')||jsonb_build_object('manifest_retry',u.report->'held','manifest_retry_at',now())
from pipeline.workflow_requalifications q
where q.run_id=u.id and q.job_id is null and q.finished_at is null and u.template_key='university.requalify'
  and u.state not in ('done','failed','refused') and u.next_at is null
  and u.report#>>'{held,reason}'='STAGE_ERROR: Qualification job lacks the exact provider and mapping manifest';

-- The compared English result can pass before the qualified-copy lookup encounters an ambiguous local name.
do $qualify$
declare d text:=pg_get_functiondef('security.engine_module_qualify_v1(uuid,integer,uuid,text,text)'::regprocedure);
begin
  if md5(d) is distinct from '3de5ff9bb83fde812cbebbbbfa1833fd' then
    raise exception 's1699: compared-module qualification baseline changed'; end if;
  d:=replace(d,'saved integer; reason text;','saved integer; v_source_reason text;');
  d:=replace(d,'    reason:=','    v_source_reason:=');
  d:=replace(d,'source_ref=reason and mapping=m.mapping','source_ref=v_source_reason and mapping=m.mapping');
  d:=replace(d,',p_reason,reason)->>',',p_reason,v_source_reason)->>');
  execute d;
end $qualify$;

update pipeline.university_runs u set next_at=now(),lease_until=null,
  report=(u.report-'held')||jsonb_build_object('qualification_retry',u.report->'held','qualification_retry_at',now())
from pipeline.workflow_requalifications q
where q.run_id=u.id and q.job_id is not null and q.finished_at is null and u.template_key='university.requalify'
  and u.state not in ('done','failed','refused') and u.next_at is null
  and u.report#>>'{held,reason}'='STAGE_ERROR: column reference "reason" is ambiguous';

-- The standard reader deliberately reuses identical results. The passed qualification
-- must instead point to fresh results from its own job, so retry just the proven reuse cases once.
with reused as materialized (
  select q.run_id,q.job_id from pipeline.workflow_requalifications q
  join pipeline.university_runs u on u.id=q.run_id and u.state='refused' and u.template_key='university.requalify'
  where q.result->>'hold'='PINNED_READER_EVIDENCE_INCOMPLETE' and q.module in ('fees','intakes')
    and not q.result ? 'fresh_read_retry' and q.qualified_version is null
    and exists(select from pipeline.reader_job_items i where i.job_id=q.job_id and i.outcome='reused' and i.status='ok')
    and not exists(select from pipeline.workflow_requalifications other
      where (other.provider_id,other.module)=(q.provider_id,q.module) and other.run_id<>q.run_id
        and (other.finished_at is null or other.draft_version>q.draft_version))
), restarted as (
  update pipeline.workflow_requalifications q
  set job_id=null,finished_at=null,
    result=(q.result-'hold'-'hold_evidence')||jsonb_build_object(
      'fresh_read_retry',jsonb_build_object('prior_job_id',reused.job_id,'reason',q.result->>'hold','at',now()))
  from reused where q.run_id=reused.run_id returning q.run_id
)
update pipeline.university_runs u set state='mapping',ended_at=null,next_at=now(),lease_until=null,
  report=(u.report-'held')||jsonb_build_object('fresh_read_retry',u.report->'held')
from restarted where u.id=restarted.run_id;

insert into pipeline.release_records(release,migration_version,functions)
select 's1699','20261213135250',jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure)))
from unnest(array['security.brain_streams_capture_v1(timestamptz)','public.admin_brain_streams_v1()','public.admin_brain_onboarding_v1()','security.brain_small_provider_readback_v1(uuid,bigint[])',
  'security.brain_small_provider_validate_stage_v1(uuid,text,jsonb)','security.workflow_requalify_pin_v1(uuid,uuid,integer,text)',
  'security.workflow_requalify_stage_v1(uuid,text,jsonb)','security.engine_module_qualify_v1(uuid,integer,uuid,text,text)']) f;
