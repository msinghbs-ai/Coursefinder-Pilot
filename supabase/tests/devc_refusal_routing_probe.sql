-- COORD-293 and COORD-295. Rehearse the bounded owner worklist without publishing mailbox messages.
create table pipeline.brain_requalify_fee_intake_owners (
  provider_id uuid primary key references catalogue.providers(id),
  owner_code text not null check (owner_code in ('FI','FIB','MAP1','MAP2','MAP3')),
  source_ref text not null
);
alter table pipeline.brain_requalify_fee_intake_owners enable row level security;
revoke all on pipeline.brain_requalify_fee_intake_owners from public,anon,authenticated,service_role;
insert into pipeline.brain_requalify_fee_intake_owners(provider_id,owner_code,source_ref) values
  ('9109fe0c-9f44-4e2d-a136-eb00dec24701', 'FI', 'COORD-20261206-240'),
  ('bac82321-ded7-4e10-a71d-b18f3ae4d1c7', 'FI', 'COORD-20261206-240'),
  ('68022bdf-43e8-44b3-ac14-e9eed9f71e83', 'FI', 'COORD-20261206-240'),
  ('188103a5-1aba-4f99-bd3e-0416659086d3', 'FI', 'COORD-20261206-240'),
  ('0a42da16-8df1-4439-a929-4dfdd04b6d83', 'FI', 'COORD-20261206-240'),
  ('1822b40a-8b13-44dc-8c37-106ae31bb447', 'FI', 'COORD-20261206-240'),
  ('62e61a02-9fcb-4c5e-bb11-1c43bed6eee6', 'FI', 'COORD-20261206-240'),
  ('543b87b8-f0dd-4bc7-80d6-76252cfaabec', 'FI', 'COORD-20261206-240'),
  ('e55396d2-869a-46ef-9d17-841c7eab1313', 'FI', 'COORD-20261206-240'),
  ('c5c5d225-3d4c-4e41-8275-78eddd261073', 'FI', 'COORD-20261206-240'),
  ('e47a940d-186f-4a17-bb22-2b794b73248c', 'FI', 'COORD-20261206-240'),
  ('982fb12f-41ed-4358-9d1b-d7422b3089dd', 'FI', 'COORD-20261206-240'),
  ('9d22a19e-c3f7-4012-b738-17bc0b481e7f', 'FI', 'COORD-20261206-240'),
  ('349da14b-66b1-4c57-9dfd-6f9c36412432', 'FI', 'COORD-20261206-240'),
  ('fbe38fea-5f2c-4946-9097-1de27ea0940f', 'FI', 'COORD-20261206-240'),
  ('de2201a1-69ee-40ff-b6aa-0e54e535e6c0', 'FI', 'COORD-20261206-240'),
  ('2c4f515c-c146-4e90-ba8a-294130aa1f40', 'FI', 'COORD-20261206-240'),
  ('0e1532b8-de30-4761-87fe-460684608633', 'FI', 'COORD-20261206-295'),
  ('fe6af182-f5ca-4a3c-bfb4-b0773ff1b113', 'FI', 'COORD-20261206-295'),
  ('551383f9-7732-4588-a843-dd2b97c13f6f', 'FI', 'COORD-20261206-295'),
  ('f30cd2cd-01fc-458e-a061-b7aa5faa8a00', 'FIB', 'COORD-20261206-240'),
  ('f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6', 'FIB', 'COORD-20261206-240'),
  ('dce54a01-39c1-4bdf-877d-b67da3afc81e', 'FIB', 'COORD-20261206-240'),
  ('719403bc-6957-4d21-af69-2b3b102df578', 'FIB', 'COORD-20261206-240'),
  ('f34fae5e-b5b9-4c82-a6ca-44bf0803020e', 'FIB', 'COORD-20261206-240'),
  ('22657140-1cb0-4fa7-91df-90518ea8b35b', 'MAP1', 'COORD-20261206-240'),
  ('de6d32b0-f91b-4dd0-a3da-a542f1aba5f2', 'MAP1', 'COORD-20261206-240'),
  ('8e1adb6c-e069-43db-9584-bd054255e702', 'MAP1', 'COORD-20261206-240'),
  ('36086f5e-9fe0-4878-aa40-1897a7d8cb24', 'MAP1', 'COORD-20261206-240'),
  ('4f86e09a-557c-4544-a0a3-3eb5dc8468a9', 'MAP1', 'COORD-20261206-295'),
  ('fac03540-a412-4c76-a5ab-cd338d7760db', 'MAP1', 'COORD-20261206-295'),
  ('1719c3ba-1ddf-483e-935e-c750124ba99c', 'MAP2', 'COORD-20261206-240'),
  ('fec52f92-a8a3-4de8-a862-06f355e4e2f7', 'MAP2', 'COORD-20261206-240'),
  ('739948f6-6338-4ee9-8d0c-a8c8e953c29d', 'MAP2', 'COORD-20261206-240'),
  ('9cc8ef21-52ec-4c18-849a-598ba1072459', 'MAP2', 'COORD-20261206-240'),
  ('030992c3-72c6-452d-8a3b-10ceb0fd77f2', 'MAP2', 'COORD-20261206-240'),
  ('6f5cb7f7-7c70-4c06-970f-f368c3a786e2', 'MAP3', 'COORD-20261206-240'),
  ('42ea5eb7-d243-4e4d-a780-22858a090377', 'MAP3', 'COORD-20261206-240'),
  ('fa0e0d13-838a-42ff-b6a3-9cea84bd80b2', 'MAP3', 'COORD-20261206-240'),
  ('fd815678-46ec-49f1-bcc4-ac9b5880d76c', 'MAP3', 'COORD-20261206-240'),
  ('95a1f220-4617-4ea1-81e5-b50debd72404', 'MAP3', 'COORD-20261206-240'),
  ('f4ed3151-b81e-46d9-8a6c-d7e302ab63ae', 'MAP3', 'COORD-20261206-240'),
  ('0f5373c8-d724-4303-9267-739530a5ce53', 'MAP3', 'COORD-20261206-240'),
  ('4d6daad6-d58d-43b3-ad22-9a5571aa4048', 'MAP3', 'COORD-20261206-240'),
  ('cb666a5e-3874-45b9-9e77-588cd9f750ab', 'MAP3', 'COORD-20261206-295'),
  ('141c895b-9fd5-4c10-9427-bf457593de37', 'MAP3', 'COORD-20261206-295'),
  ('c537423d-028a-4b06-b135-003f2c6c393d', 'MAP3', 'COORD-20261206-295'),
  ('11e427cd-da7a-4f6f-b18a-99426b4d3b25', 'MAP3', 'COORD-20261206-295'),
  ('ac672bf2-086b-4d9f-8aa6-6f3057f58a51', 'MAP3', 'COORD-20261206-295'),
  ('ec5e44d4-33c9-4d0f-89b1-02fce066d591', 'MAP3', 'COORD-20261206-295'),
  ('58238b5c-07df-4140-b90f-0280f925f0c7', 'MAP3', 'COORD-20261206-295'),
  ('a2a42020-d3ed-495d-8bb6-7418253260af', 'MAP3', 'COORD-20261206-295'),
  ('ba4385a8-3d29-49ed-a779-ba30cb4b469f', 'MAP3', 'COORD-20261206-295');

create table pipeline.brain_requalify_entry_owners (
  provider_id uuid primary key references catalogue.providers(id),
  owner_code text not null check (owner_code in ('AER','AER2')),
  source_ref text not null
);
alter table pipeline.brain_requalify_entry_owners enable row level security;
revoke all on pipeline.brain_requalify_entry_owners from public,anon,authenticated,service_role;

create table pipeline.brain_requalify_refusal_records (
  run_id uuid primary key references pipeline.university_runs(id),
  gap_id bigint not null references pipeline.gap_register(id),
  owner_code text,
  evidence jsonb not null,
  recorded_at timestamptz not null default now()
);
alter table pipeline.brain_requalify_refusal_records enable row level security;
revoke all on pipeline.brain_requalify_refusal_records from public,anon,authenticated,service_role;

create table pipeline.brain_requalify_owner_queue (
  provider_id uuid not null references catalogue.providers(id),
  module text not null references pipeline.module_registry(module),
  draft_version integer not null,
  owner_code text,
  gap_id bigint not null references pipeline.gap_register(id),
  run_id uuid not null references pipeline.university_runs(id),
  evidence jsonb not null,
  updated_at timestamptz not null default now(),
  resolved_by_run uuid references pipeline.university_runs(id),
  resolved_at timestamptz,
  primary key(provider_id,module),
  foreign key(provider_id,draft_version) references pipeline.uni_adapter_mapping_versions(provider_id,version)
);
alter table pipeline.brain_requalify_owner_queue enable row level security;
revoke all on pipeline.brain_requalify_owner_queue from public,anon,authenticated,service_role;

create function security.brain_requalify_owner_v1(p_provider uuid,p_module text) returns text
language sql stable security definer set search_path='' as $fn$
select case p_module
  when 'fees' then fee.owner_code
  when 'intakes' then fee.owner_code
  when 'english' then 'ENG'
  when 'entry' then entry.owner_code
  when 'scholarships' then case when lower(regexp_replace(p.display_name,'^The[ ]+','','i')) ~ '^[m-z]' then 'SCH2' else 'S4-SCH' end
end
from catalogue.providers p left join pipeline.brain_requalify_fee_intake_owners fee on fee.provider_id=p.id
left join pipeline.brain_requalify_entry_owners entry on entry.provider_id=p.id where p.id=p_provider
$fn$;
revoke all on function security.brain_requalify_owner_v1(uuid,text) from public,anon,authenticated,service_role;

create function security.brain_requalify_refusal_evidence_v1(p_run uuid) returns jsonb
language sql stable security definer set search_path='' as $fn$
  select jsonb_build_object(
    'class_key','qualification_dispatch_blocked','run_id',q.run_id,'provider_id',q.provider_id,
    'module',q.module,'version',q.draft_version,'job_id',q.job_id,
    'reason',coalesce(q.result->>'hold',u.report#>>'{held,reason}'),
    'reason_evidence',q.result->'hold_evidence',
    'disagreeing_cases',coalesce(comparison.cases,
      q.result#>array['hold_evidence','refusal_cases',q.module],'[]'),
    'cases_available',comparison.cases is not null
      or q.result#>array['hold_evidence','refusal_cases',q.module] is not null,
    'manifest_items',manifest.items_count
  )
  from pipeline.workflow_requalifications q join pipeline.university_runs u on u.id=q.run_id and u.template_key='university.requalify'
      and u.trigger='scheduled' and u.requested_by='workflow-requalify-start'
  left join pipeline.reader_job_manifests manifest on manifest.job_id=q.job_id
  left join lateral (
    select jsonb_agg(jsonb_build_object('case_id',c.id,
      'course_id',c.expected->'course_id','expected',c.expected,'observed',item->'observed',
      'receipt',c.receipt_id,'evidence_id',c.evidence_id,'sha256',c.evidence_sha256,
      'comparison',item->'comparison') order by c.id) cases
    from pipeline.module_comparison_results r
    cross join lateral jsonb_array_elements(case when jsonb_typeof(r.result->'details')='array'
      then r.result->'details' else '[]'::jsonb end) item
    join pipeline.module_comparison_cases c on c.id=case when pg_input_is_valid(item->>'case_id','bigint') then (item->>'case_id')::bigint end
      and (c.provider_id,c.module)=(q.provider_id,q.module)
    where (r.provider_id,r.module,r.version,r.job_id)=(q.provider_id,q.module,q.draft_version,q.job_id)
      and item#>>'{comparison,verdict}' is distinct from 'agree'
  ) comparison on true
  where q.run_id=p_run and ((q.finished_at is not null and u.state='refused' and q.result ? 'hold')
     or (q.finished_at is null and u.next_at is null and u.state not in ('done','failed','refused')
       and u.report#>>'{held,reason}' like 'STAGE_ERROR:%'));
$fn$;
revoke all on function security.brain_requalify_refusal_evidence_v1(uuid) from public,anon,authenticated,service_role;

create function security.brain_requalify_refusal_ingest_v1(p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  item record;
  evidence jsonb;
  gap bigint;
  flag bigint;
  book_version integer;
  counted integer:=0;
  resolved integer:=0;
begin
  if coalesce(p_limit,0)<1 then return jsonb_build_object('opened',0); end if;
  if not pg_try_advisory_xact_lock(hashtext('brain-requalify-refusal-ingest')) then return jsonb_build_object('busy',true); end if;
  select version into book_version from pipeline.brain_playbooks
    where class_key='qualification_dispatch_blocked' and active;
  if book_version is null then return jsonb_build_object('blocked','qualification_playbook_missing'); end if;
  for item in
    select q.provider_id,q.module,q.draft_version,q.run_id
    from pipeline.workflow_requalifications q join pipeline.university_runs u on u.id=q.run_id and u.template_key='university.requalify'
      and u.trigger='scheduled' and u.requested_by='workflow-requalify-start'
    where u.started_at>=now()-make_interval(hours=>security.pipeline_num_v1('workflow.requalify_lookback_hours',72)::integer)
      and ((q.finished_at is not null and u.state='refused' and q.result ? 'hold')
       or (q.finished_at is null and u.next_at is null and u.state not in ('done','failed','refused')
         and u.report#>>'{held,reason}' like 'STAGE_ERROR:%'))
      and not exists(select from pipeline.brain_requalify_refusal_records r where r.run_id=q.run_id)
    order by u.started_at,q.provider_id,q.module,q.draft_version limit least(p_limit,200)
  loop
    evidence:=security.brain_requalify_refusal_evidence_v1(item.run_id);
    if evidence is null then continue; end if;
    gap:=security.engine_gap_open_v1('d68_roadblock','university',item.provider_id::text,item.provider_id,item.module,
      evidence,'brain-detector','draft:'||item.draft_version);
    insert into pipeline.enrichment_flags(entity,entity_key,provider_id,field,reason_code,reason,source,kind,evidence)
      values('module_draft',gap::text,item.provider_id,item.module,'qualification_dispatch_blocked',
        'Typed D60 refusal','brain-detector','soft',jsonb_build_object('gap_id',gap,'run_id',item.run_id))
      on conflict(entity,entity_key,field,reason_code) do nothing returning id into flag;
    if flag is null then select id into strict flag from pipeline.enrichment_flags where
      (entity,entity_key,field,reason_code)=('module_draft',gap::text,item.module,'qualification_dispatch_blocked'); end if;
    insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version,next_at)
      values(gap,flag,'qualification_dispatch_blocked',book_version,now()) on conflict(gap_id) do nothing;
    insert into pipeline.brain_requalify_refusal_records(run_id,gap_id,owner_code,evidence)
      values(item.run_id,gap,security.brain_requalify_owner_v1(item.provider_id,item.module),evidence);
    insert into pipeline.brain_requalify_owner_queue as next_item(provider_id,module,draft_version,owner_code,gap_id,run_id,evidence)
      values(item.provider_id,item.module,item.draft_version,security.brain_requalify_owner_v1(item.provider_id,item.module),
        gap,item.run_id,evidence)
      on conflict(provider_id,module) do update set draft_version=excluded.draft_version,owner_code=excluded.owner_code,
        gap_id=excluded.gap_id,run_id=excluded.run_id,evidence=excluded.evidence,updated_at=now(),
        resolved_by_run=null,resolved_at=null
      where next_item.draft_version<excluded.draft_version;
    counted:=counted+1;
  end loop;
  with passing as (
    select distinct on(q.provider_id,q.module) q.provider_id,q.module,q.draft_version,q.run_id,q.finished_at
    from pipeline.workflow_requalifications q join pipeline.university_runs u on u.id=q.run_id
      and u.template_key='university.requalify' and u.requested_by='workflow-requalify-start' and u.trigger='scheduled'
    where u.state='done' and q.finished_at is not null and q.qualified_version is not null
      and q.result#>'{qualification,passed}'='true'::jsonb
    order by q.provider_id,q.module,q.draft_version desc
  )
  update pipeline.brain_requalify_owner_queue queued
    set resolved_by_run=p.run_id,resolved_at=p.finished_at
  from passing p where (queued.provider_id,queued.module)=(p.provider_id,p.module)
    and queued.resolved_at is null and queued.draft_version<=p.draft_version;
  get diagnostics resolved=row_count;
  return jsonb_build_object('opened',counted,'resolved',resolved);
end $fn$;
revoke all on function security.brain_requalify_refusal_ingest_v1(integer) from public,anon,authenticated,service_role;

-- Project one current, addressable item per university and module for a governed relay consumer.
create function security.brain_requalify_owner_items_v1(p_limit integer,p_after text default null)
returns table(msg_id text,recipient text,reply_to text,subject text,body jsonb)
language sql stable security definer set search_path='' as $fn$
  select key.msg_id,q.owner_code,
    'COORD-20261206-293','Requalification refusal: '||q.module,
    jsonb_build_object('provider',p.display_name,'provider_id',q.provider_id,'module',q.module,'draft',q.draft_version,
      'run',q.run_id,'roadblock',q.gap_id,'refusal',q.evidence)
  from pipeline.brain_requalify_owner_queue q join catalogue.providers p on p.id=q.provider_id
  cross join lateral (select 'BRAIN-D60-'||q.provider_id||'-'||q.module||'-'||q.draft_version msg_id) key
  where q.owner_code is not null and q.resolved_at is null and (p_after is null or key.msg_id>p_after)
  order by key.msg_id
  limit least(200,greatest(0,coalesce(p_limit,0)))
$fn$;
revoke all on function security.brain_requalify_owner_items_v1(integer,text) from public,anon,authenticated,service_role;

-- Reuse the existing roadblock tick and the same per-draft identity as the age detector.
do $brain_ingest$
declare
  d text:=pg_get_functiondef('security.brain_tick_v1()'::regprocedure);
  anchor text:=$old$  opened_count := opened_count
    + security.brain_module_ingest_v1(ceil((batch_size - opened_count) / 2.0)::integer);$old$;
begin
  if md5(d)<>'f2299dba9cfa728a9caf762e74804c73'
     or (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
    raise exception 'DEVC: brain refusal ingestion baseline changed';
  end if;
  execute replace(d,anchor,$new$  opened_count := opened_count + coalesce(
    (security.brain_requalify_refusal_ingest_v1(least(20,greatest(1,batch_size/4),batch_size-opened_count))->>'opened')::integer,0);
$new$||anchor);
end $brain_ingest$;

-- Capture the field disagreements at qualification time, against the exact baseline and reader result.
do $field_refusals$
declare
  d text:=pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure);
  intake_anchor text:=$old$  i as (select f.evidence_id,$old$;
  cohort_anchor text:=$old$                              and not exists (select 1 from jsonb_array_elements(f0.pv->'intakes') z0 where nullif(z0->>'year', '') is not null)) pm from f f0) f)
  select jsonb_build_object($old$;
  report_anchor text:=$old$    'intake_basis', case when v_tp is null and v_tpn is null then 'whole_set' else 'teaching_periods' end,$old$;
begin
  if md5(d)<>'32f47a71ac5259f43e5bb2515886c098'
    or (length(d)-length(replace(d,intake_anchor,'')))/length(intake_anchor)<>1
    or (length(d)-length(replace(d,cohort_anchor,'')))/length(cohort_anchor)<>1
    or (length(d)-length(replace(d,report_anchor,'')))/length(report_anchor)<>1 then
    raise exception 'DEVC: native field comparison baseline changed';
  end if;
  d:=replace(d,intake_anchor,intake_anchor||' f.course_id,');
  d:=replace(d,cohort_anchor,replace(cohort_anchor,E'\n  select jsonb_build_object(',$new$,
  fee_cases as (
    select f.course_id,f.evidence_id,f.pv->'fee' as expected,f.o->'fee' as observed,
      case
        when f.ca is null then 'fee_missing'
        when f.pa<>f.ca and not ((f.pb='total' and f.cp='year' and f.fy is not null and abs(f.pa - f.ca*f.fy)<=greatest(f.fy,1))
                              or (f.pb='year' and f.cp='total' and f.fy is not null and abs(f.ca - f.pa*f.fy)<=greatest(f.fy,1)))
          then 'fee_value_differs'
        when f.pa=f.ca and f.pb is not null and f.cp is not null and f.pb<>f.cp
             and not (f.fy is not null and f.fy<1 and f.pb in ('year','total') and f.cp in ('year','total'))
          then 'fee_period_differs'
      end reason
    from f where f.pa is not null and coalesce(f.py,v_year)=v_year
  ), intake_subset as (
    select f.course_id,f.evidence_id,
      array(select distinct z->>'date' from jsonb_array_elements(coalesce(f.pv->'intakes','[]'::jsonb)) z
        where nullif(z->>'date','') is not null and extract(year from (z->>'date')::date)=v_year
        and not (lower(coalesce(z->>'location',''))=any(v_skip)) order by 1) expected,
      array(select distinct z->>'date' from jsonb_array_elements(coalesce(f.o->'intakes','[]'::jsonb)) z
        where z->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and (z->>'year')::int=v_year order by 1) observed
    from f where p_baseline='admitted_subset'
  ), intake_cases as (
    select s.course_id,s.evidence_id,to_jsonb(s.expected) expected,to_jsonb(s.observed) observed,
      'missing_admitted_dates' reason from intake_subset s where not s.expected<@s.observed
    union all
    select i.course_id,i.evidence_id,to_jsonb(i.pi),to_jsonb(i.ci),'intake_set_differs'
    from i where p_baseline<>'admitted_subset' and i.pi<>i.ci
      and ((v_tp is null and v_tpn is null) or cardinality(i.pi)>0)
  )
  select jsonb_build_object($new$));
  execute replace(d,report_anchor,$new$    'refusal_cases',jsonb_build_object(
      'fees',(select coalesce(jsonb_agg(jsonb_build_object('course_id',c.course_id,'evidence_id',e.id,
        'sha256',e.content_hash,'expected',c.expected,'observed',c.observed,'reason',c.reason)
        order by c.course_id,c.evidence_id,c.reason),'[]') from fee_cases c
        join pipeline.evidence_artifacts e on e.id=c.evidence_id where c.reason is not null),
      'intakes',(select coalesce(jsonb_agg(jsonb_build_object('course_id',c.course_id,'evidence_id',e.id,
        'sha256',e.content_hash,'expected',c.expected,'observed',c.observed,'reason',c.reason)
        order by c.course_id,c.evidence_id,c.reason),'[]') from intake_cases c
        join pipeline.evidence_artifacts e on e.id=c.evidence_id)),
$new$||report_anchor);
end $field_refusals$;

-- The version number is not an input. Changing an unrelated module does not warrant a second paid read.
create function security.workflow_requalify_input_fingerprint_v1(p_provider uuid,p_module text,p_mapping jsonb,p_sample uuid[])
returns text language plpgsql stable security definer set search_path='' as $fn$
declare
  baseline text;
  artifact_set text;
  comparator text;
  effective_context jsonb;
begin
  if p_module in ('english','entry','scholarships') then
    baseline:=security.reviewed_module_cohort_v1(p_provider,p_module);
    comparator:=md5(pg_get_functiondef('security.engine_module_observation_v1(pipeline.module_comparison_cases,jsonb,jsonb,text)'::regprocedure)
      ||pg_get_functiondef('security.engine_module_qualify_v1(uuid,integer,uuid,text,text)'::regprocedure));
    if p_module='english' then
      comparator:=comparator||md5(pg_get_functiondef('security.engine_english_policy_observation_v1(text,text,text)'::regprocedure));
    end if;
  elsif p_module in ('fees','intakes') then
    comparator:=md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure));
    select md5(coalesce(string_agg(e.id::text||':'||e.content_hash,',' order by e.id),''))
      into artifact_set from pipeline.evidence_artifacts e where e.id=any(p_sample);
    effective_context:=jsonb_build_object('url_pattern',p_mapping->'url_pattern');
    if p_module='fees' then
      select md5(coalesce(jsonb_agg(jsonb_build_array(f.id,f.course_id,f.amount,f.currency_code,f.fee_year,f.basis,f.fee_type,f.evidence_id)
        order by f.id)::text,'[]')) into baseline
      from catalogue.course_fees f join catalogue.courses c on c.id=f.course_id and c.provider_id=p_provider
      where c.lifecycle_status='active' and f.status='active' and f.audience='international';
    else
      select md5(coalesce(jsonb_agg(jsonb_build_array(i.id,i.course_id,i.start_date,i.intake_year,i.evidence_id)
        order by i.id)::text,'[]')) into baseline
      from catalogue.course_intakes i join catalogue.courses c on c.id=i.course_id and c.provider_id=p_provider
      where c.lifecycle_status='active' and i.status='active';
    end if;
  end if;
  return encode(sha256(convert_to(jsonb_build_array(p_provider,p_module,security.workflow_requalify_block_v1(p_mapping,p_module),
    effective_context,baseline,artifact_set,comparator,
    (select s.value from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='cycle.intended_reader_build'))::text,'UTF8')),'hex');
end $fn$;
revoke all on function security.workflow_requalify_input_fingerprint_v1(uuid,text,jsonb,uuid[]) from public,anon,authenticated,service_role;

create function security.workflow_requalify_unchanged_refusal_v1(p_run uuid,p_mapping jsonb,p_sample uuid[]) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  work pipeline.workflow_requalifications;
  fingerprint text;
  earlier uuid;
begin
  select * into strict work from pipeline.workflow_requalifications where run_id=p_run and finished_at is null and job_id is null;
  fingerprint:=security.workflow_requalify_input_fingerprint_v1(work.provider_id,work.module,p_mapping,p_sample);
  update pipeline.workflow_requalifications set result=result||jsonb_build_object('input_fingerprint',fingerprint) where run_id=p_run;
  select q.run_id into earlier from pipeline.workflow_requalifications q
    where (q.provider_id,q.module)=(work.provider_id,work.module) and q.draft_version<work.draft_version
      and q.finished_at is not null and q.result->>'input_fingerprint'=fingerprint
      and (q.result->>'hold'='MODULE_DID_NOT_QUALIFY' or (q.result->>'hold'='READER_SUBMISSION_REFUSED'
        and q.result#>>'{hold_evidence,refused}'='No reviewed baseline receipts'))
    order by q.draft_version desc limit 1;
  if earlier is null then return null; end if;
  return security.workflow_requalify_hold_v1(p_run,'UNCHANGED_EVIDENCE_REFUSAL',
    jsonb_build_object('earlier_run_id',earlier,'input_fingerprint',fingerprint));
end $fn$;
revoke all on function security.workflow_requalify_unchanged_refusal_v1(uuid,jsonb,uuid[]) from public,anon,authenticated,service_role;

do $stage$
declare
  d text:=pg_get_functiondef('security.workflow_requalify_stage_v1(uuid,text,jsonb)'::regprocedure);
  compare_anchor text:=$old$      answer:=public.svc_module_compare_submit_v1(work.provider_id,work.draft_version,work.module,v_reason);$old$;
  field_anchor text:=$old$      if sample is null then return security.workflow_requalify_hold_v1(p_run,'NO_OWNED_COURSE_EVIDENCE'); end if;$old$;
begin
  if md5(d)<>'001451288e921a90e2cf9d7574ce1eeb'
    or (length(d)-length(replace(d,compare_anchor,'')))/length(compare_anchor)<>1
    or (length(d)-length(replace(d,field_anchor,'')))/length(field_anchor)<>1 then
    raise exception 'DEVC: D60 repeated refusal baseline changed'; end if;
  d:=replace(d,compare_anchor,$new$      answer:=security.workflow_requalify_unchanged_refusal_v1(p_run,draft.mapping,null);
      if answer is not null then return answer; end if;
$new$||compare_anchor);
  execute replace(d,field_anchor,field_anchor||$new$
      answer:=security.workflow_requalify_unchanged_refusal_v1(p_run,draft.mapping,sample);
      if answer is not null then return answer; end if;$new$);
end $stage$;

do $proof$
declare
  sydney uuid:='68022bdf-43e8-44b3-ac14-e9eed9f71e83';
  earlier uuid:='f82c6695-961e-4685-bb42-97c42b47ad97';
  intake_run uuid:='83f33fe2-40fa-46bf-9b8a-01ab1979302f';
  fee_run uuid:='74bc35df-7685-4eb9-ba5a-50d652030148';
  stored_case record;
  mapping jsonb;
  fingerprint text;
  next_version integer;
  next_run uuid;
  evidence jsonb;
  outcome jsonb;
  gap_count integer;
begin
  if (select count(*) from pipeline.brain_requalify_fee_intake_owners)<>53
    or security.brain_requalify_owner_v1('0e1532b8-de30-4761-87fe-460684608633','fees') is distinct from 'FI'
    or security.brain_requalify_owner_v1('fac03540-a412-4c76-a5ab-cd338d7760db','intakes') is distinct from 'MAP1'
    or security.brain_requalify_owner_v1('1719c3ba-1ddf-483e-935e-c750124ba99c','fees') is distinct from 'MAP2'
    or security.brain_requalify_owner_v1(sydney,'english') is distinct from 'ENG'
    or security.brain_requalify_owner_v1(sydney,'entry') is not null then
    raise exception 'DEVC: the fixed owner list lost a COORD-295 override or guessed the entry assignment';
  end if;
  evidence:=security.brain_requalify_refusal_evidence_v1(earlier);
  if evidence->>'version' is distinct from '13' or jsonb_array_length(evidence->'disagreeing_cases')<>8
    or not exists(select from jsonb_array_elements(evidence->'disagreeing_cases') c
      where c ?& array['course_id','expected','observed','evidence_id','sha256']) then
    raise exception 'DEVC: exact refused Sydney comparison evidence was omitted';
  end if;
  for stored_case in select q.* from pipeline.workflow_requalifications q where q.run_id in (intake_run,fee_run)
  loop
    outcome:=security.uni_adapter_mapping_qualify_v2(stored_case.provider_id,stored_case.draft_version,stored_case.job_id,
      'DEVC rolled-back comparison evidence',stored_case.result#>>'{hold_evidence,baseline}');
    if not exists(select from jsonb_array_elements(outcome#>array['refusal_cases',stored_case.module]) c
      join pipeline.evidence_artifacts e on e.id::text=c->>'evidence_id' and e.content_hash=c->>'sha256'
      join catalogue.courses course on course.id::text=c->>'course_id' and course.provider_id=stored_case.provider_id
      where c->>'reason'=case stored_case.module when 'fees' then 'fee_period_differs' else 'missing_admitted_dates' end
        and c->'expected' is distinct from c->'observed') then
      raise exception 'DEVC: missing exact current evidence for % refusal %: %',stored_case.module,stored_case.run_id,outcome;
    end if;
    update pipeline.workflow_requalifications set result=jsonb_set(result,'{hold_evidence}',outcome)
      where run_id=stored_case.run_id;
    if security.brain_requalify_refusal_evidence_v1(stored_case.run_id)->'disagreeing_cases'
        is distinct from outcome#>array['refusal_cases',stored_case.module] then
      raise exception 'DEVC: the queue did not retain exact field qualification output';
    end if;
  end loop;
  if position('security.brain_requalify_refusal_ingest_v1(' in
     pg_get_functiondef('security.brain_tick_v1()'::regprocedure))=0 then
    raise exception 'DEVC: the existing D68 target does not call the refusal detector';
  end if;
  loop
    exit when coalesce((security.brain_requalify_refusal_ingest_v1(200)->>'opened')::integer,0)=0;
  end loop;
  select count(*) into gap_count from pipeline.brain_requalify_refusal_records;
  perform security.brain_requalify_refusal_ingest_v1(200);
  if (select count(*) from pipeline.brain_requalify_refusal_records)<>gap_count
    or not exists(select from pipeline.brain_requalify_refusal_records r
      join pipeline.brain_gap_progress p on p.gap_id=r.gap_id where r.run_id=earlier and r.owner_code='ENG')
    or not exists(select from pipeline.brain_requalify_owner_queue q where q.provider_id=sydney and q.module='english'
      and q.draft_version>=13 and q.owner_code='ENG') then
    raise exception 'DEVC: the detector duplicated a version or lost the owning queue';
  end if;
  if not exists(select from pipeline.brain_requalify_owner_queue q
    where q.provider_id='551383f9-7732-4588-a843-dd2b97c13f6f' and q.module='intakes'
      and q.draft_version=2 and q.resolved_by_run='0477459c-c640-4935-bfec-6b9df76ab313' and q.resolved_at is not null) then
    raise exception 'DEVC: UniSQ intake v3 passed, but the owning queue still asks for the old refused case';
  end if;
  if not exists(select from security.brain_requalify_owner_items_v1(200) q where q.recipient='ENG'
    and q.body->>'provider_id'=sydney::text and q.body->>'module'='english'
    and q.msg_id='BRAIN-D60-'||sydney||'-english-'||(q.body->>'draft'))
    or exists(select from security.brain_requalify_owner_items_v1(200) q
    where q.body->>'provider_id'='551383f9-7732-4588-a843-dd2b97c13f6f' and q.body->>'module'='intakes')
    or has_function_privilege('authenticated','security.brain_requalify_owner_items_v1(integer,text)','execute') then
    raise exception 'DEVC: pending relay projection misrouted, repeated resolved work, or widened access';
  end if;
  if exists(select from security.brain_requalify_owner_items_v1(1) a
    cross join lateral security.brain_requalify_owner_items_v1(1,a.msg_id) b where b.msg_id<=a.msg_id) then
    raise exception 'DEVC: owner relay pages did not advance through unique message IDs';
  end if;

  select v.mapping into strict mapping from pipeline.uni_adapter_mapping_versions v
    where v.provider_id=sydney and v.version=13;
  fingerprint:=security.workflow_requalify_input_fingerprint_v1(sydney,'english',mapping,null);
  if security.workflow_requalify_input_fingerprint_v1(sydney,'english',mapping||'{"fee":{"changed":true}}',null) is distinct from fingerprint
    or security.workflow_requalify_input_fingerprint_v1(sydney,'english',jsonb_set(mapping,'{english,candidate_revision}','1'),null) is not distinct from fingerprint then
    raise exception 'DEVC: deduplication ignores module changes or reacts to an unrelated field';
  end if;
  update pipeline.workflow_requalifications set result=result||jsonb_build_object('input_fingerprint',fingerprint) where run_id=earlier;
  select max(v.version)+1 into strict next_version from pipeline.uni_adapter_mapping_versions v where v.provider_id=sydney;
  insert into pipeline.uni_adapter_mapping_versions(provider_id,version,mapping,state,reason,source_ref,created_by)
    values(sydney,next_version,mapping,'draft','Requalify duplicate refusal fixture','DEVC rollback fixture','fixture');
  insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id)
    values(sydney,'scheduled','DEVC refusal fixture','university.requalify',1,'university',sydney) returning id into next_run;
  insert into pipeline.workflow_requalifications(provider_id,draft_version,module,mapping_sha256,run_id)
    values(sydney,next_version,'english',encode(sha256(convert_to(mapping::text,'UTF8')),'hex'),next_run);
  outcome:=security.workflow_requalify_unchanged_refusal_v1(next_run,mapping,null);
  if outcome->>'reason' is distinct from 'UNCHANGED_EVIDENCE_REFUSAL'
    or exists(select from pipeline.workflow_requalifications q where q.run_id=next_run and q.job_id is not null) then
    raise exception 'DEVC: an unchanged refused mapping submitted another reader job';
  end if;
end $proof$;

do $done$ begin raise exception 'CF-DBTEST-PASSED DEVC refusal routing (exact cases, C295 owners, one work item, unchanged evidence held)'; end $done$;
