-- CF-247 s1737 (D74 D-8, COORD-321 and Charter 10.3): resume exact official link holds and retain downstream intent.
-- Replaces: admission and stored course captures with no explicit downstream record.
-- Retires: none. The existing enrichment planner and readers still own the work.

create table pipeline.d74_downstream_requests (
  id bigint generated always as identity primary key,
  provider_id uuid not null references catalogue.providers(id),
  course_id uuid not null references catalogue.courses(id),
  domain text not null check(domain in ('description','academic_entry','intakes','scholarships')),
  evidence_id uuid references pipeline.evidence_artifacts(id),
  receipt_event_id bigint references pipeline.admin_control_events(id),
  input_key text not null,
  plan_id uuid references pipeline.enrich_plan_runs(id),
  queued_at timestamptz not null default now(),
  unique(course_id,domain,input_key),
  check(evidence_id is not null or receipt_event_id is not null)
);
comment on table pipeline.d74_downstream_requests is 'One scoped downstream request per course, domain and approved admission or retained capture. The existing enrichment planner records its hand-off.';
create index d74_downstream_requests_pending_idx on pipeline.d74_downstream_requests(provider_id,queued_at) where plan_id is null;
alter table pipeline.d74_downstream_requests enable row level security;
revoke all on pipeline.d74_downstream_requests from public,anon,authenticated,service_role;

create function security.d74_queue_downstream_v1(p_course uuid,p_evidence uuid,p_receipt bigint,p_key text)
returns void language sql security definer set search_path='' as $fn$
  insert into pipeline.d74_downstream_requests(provider_id,course_id,domain,evidence_id,receipt_event_id,input_key)
  select c.provider_id,c.id,d.domain,p_evidence,p_receipt,p_key
  from catalogue.courses c cross join (values ('description'),('academic_entry'),('intakes'),('scholarships')) d(domain)
  where c.id=p_course and c.lifecycle_status='active'
  on conflict(course_id,domain,input_key) do nothing
$fn$;
revoke all on function security.d74_queue_downstream_v1(uuid,uuid,bigint,text) from public,anon,authenticated,service_role;

create function security.d74_receipt_payload_active_v1(p_payload jsonb,p_course uuid) returns boolean
language sql stable security definer set search_path='' as $fn$
  with target as (select case when pg_input_is_valid(p_payload->>'row_id','uuid')
    then (p_payload->>'row_id')::uuid end id)
  select case p_payload->>'table'
    when 'catalogue.course_links' then exists(select from catalogue.course_links r
      where r.id=target.id and r.course_id=p_course and r.status='active'
        and r.link_type in ('official_course','official') and r.url=p_payload#>>'{after,url}')
    when 'catalogue.course_intakes' then exists(select from catalogue.course_intakes r
      where r.id=target.id and r.course_id=p_course and r.status='active')
    when 'catalogue.course_fees' then exists(select from catalogue.course_fees r
      where r.id=target.id and r.course_id=p_course and r.status='active')
    when 'catalogue.course_english_requirements' then exists(select from catalogue.course_english_requirements r
      where r.id=target.id and r.course_id=p_course and r.status='active')
    else false end from target
$fn$;
revoke all on function security.d74_receipt_payload_active_v1(jsonb,uuid) from public,anon,authenticated,service_role;

create function security.d74_downstream_receipt_tg_v1() returns trigger
language plpgsql security definer set search_path='' as $fn$
declare
  course uuid;
  artifact uuid;
begin
  if not pg_input_is_valid(new.detail->>'course_id','uuid') then return new; end if;
  course:=(new.detail->>'course_id')::uuid;
  if not security.d74_receipt_payload_active_v1(new.detail,course) then return new; end if;
  if pg_input_is_valid(new.detail#>>'{evidence,id}','uuid') then
    select e.id into artifact from pipeline.evidence_artifacts e
    where e.id=(new.detail#>>'{evidence,id}')::uuid and e.content_hash=new.detail#>>'{evidence,sha256}'
      and e.storage_path is not null;
  end if;
  perform security.d74_queue_downstream_v1(course,artifact,new.id,'admission:'||coalesce(new.detail->>'batch',
    (new.detail->>'schedule')||':'||(new.detail#>>'{evidence,sha256}'),new.id::text));
  return new;
end $fn$;
revoke all on function security.d74_downstream_receipt_tg_v1() from public,anon,authenticated,service_role;

create trigger d74_queue_downstream_from_receipt after insert on pipeline.admin_control_events
for each row when (new.action='pilot_write_v1' and new.detail->>'contract'='pilot_write_v1'
  and (new.detail->>'table'='catalogue.course_links'
    or (new.detail->>'by'='D74' and new.detail->>'method' in ('row_verified','schedule_verified'))))
execute function security.d74_downstream_receipt_tg_v1();

create function security.d74_downstream_snapshot_tg_v1() returns trigger
language plpgsql security definer set search_path='' as $fn$
declare
  course uuid;
  provider uuid;
begin
  if new.content_hash !~ '^[0-9a-f]{64}$' then return new; end if;
  select c.id,c.provider_id into course,provider from catalogue.courses c
  where c.lifecycle_status='active'
    and c.id=coalesce(case when pg_input_is_valid(new.metadata->>'course_id','uuid') then (new.metadata->>'course_id')::uuid end,new.entity_id);
  if course is null or split_part(new.storage_path,'/',2) is distinct from provider::text
    or not exists(select from catalogue.course_links l where l.course_id=course and l.status='active'
      and l.link_type in ('official_course','official') and l.url=new.source_url) then return new; end if;
  perform security.d74_queue_downstream_v1(course,new.id,null,'capture:'||new.content_hash);
  return new;
end $fn$;
revoke all on function security.d74_downstream_snapshot_tg_v1() from public,anon,authenticated,service_role;

create trigger d74_queue_downstream_from_snapshot after insert on pipeline.evidence_artifacts
for each row when (new.storage_path like 'aer-artifacts/%')
execute function security.d74_downstream_snapshot_tg_v1();

create function security.d74_downstream_plan_link_tg_v1() returns trigger
language plpgsql security definer set search_path='' as $fn$
begin
  update pipeline.d74_downstream_requests d set plan_id=new.id
  where d.provider_id=new.provider_id and d.plan_id is null
    and exists(select from jsonb_array_elements(new.steps) s
      where s->>'status' in ('pending','waiting','running') and not coalesce((s->>'person')::boolean,false)
        and (d.domain in ('description','intakes') and s->>'step'='fields'
          or d.domain='academic_entry' and s->>'step'='academic_entry'
          or d.domain='scholarships' and s->>'step'='scholarships'));
  return new;
end $fn$;
revoke all on function security.d74_downstream_plan_link_tg_v1() from public,anon,authenticated,service_role;

create trigger d74_link_downstream_to_existing_plan after insert on pipeline.enrich_plan_runs
for each row when (new.state='queued') execute function security.d74_downstream_plan_link_tg_v1();

do $planner$
declare
  d text:=pg_get_functiondef('security.enrich_plan_auto_v1()'::regprocedure);
  anchor text:=$old$            order by case when v_fair then z.tier else 0 end,$old$;
begin
  if md5(d)<>'d28b7935263a844ae36d169fca8af2ba'
    or (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
    raise exception 's1737: the existing planner priority changed';
  end if;
  execute replace(d,anchor,$new$            order by exists(select from pipeline.d74_downstream_requests d74
                       where d74.provider_id=z.provider_id and d74.plan_id is null) desc,
                     case when v_fair then z.tier else 0 end,$new$);
end $planner$;

create table pipeline.d74_provider_consumer_daily (
  observed_on date not null,
  provider_id uuid not null references catalogue.providers(id),
  admitted_courses integer not null,
  showing_on_both integer not null,
  admitted_not_served integer not null,
  pending_readback integer not null,
  provider_published boolean,
  observed_at timestamptz not null default now(),
  primary key(observed_on,provider_id)
);
comment on table pipeline.d74_provider_consumer_daily is 'Daily provider coverage of admitted D74 courses based on their latest receipts and stored Website and Zoho read-backs.';
alter table pipeline.d74_provider_consumer_daily enable row level security;
revoke all on pipeline.d74_provider_consumer_daily from public,anon,authenticated,service_role;

create function security.d74_provider_consumer_measure_v1() returns integer
language plpgsql security definer set search_path='' as $fn$
declare measured integer;
begin
  with receipts as materialized (
    select distinct on (e.detail->>'table',e.detail->>'row_id') e.id,e.detail payload,
      (e.detail->>'provider_id')::uuid provider_id,(e.detail->>'course_id')::uuid course_id
    from pipeline.admin_control_events e where e.action='pilot_write_v1' and e.detail->>'by'='D74'
      and e.detail->>'method' in ('row_verified','schedule_verified')
      and pg_input_is_valid(e.detail->>'provider_id','uuid') and pg_input_is_valid(e.detail->>'course_id','uuid')
    order by e.detail->>'table',e.detail->>'row_id',e.id desc
  ), per_course as (
    select r.provider_id,r.course_id,
      bool_and(coalesce(o.state='valid' and o.consumer->>'website'='showing' and o.consumer->>'zoho'='showing',false)) showing,
      bool_or(o.state is null or o.consumer->>'website' is null or o.consumer->>'zoho' is null) pending
    from receipts r join catalogue.courses c on c.id=r.course_id and c.provider_id=r.provider_id and c.lifecycle_status='active'
    left join lateral(select v.state,v.consumer from pipeline.pilot_write_outcomes v
      where v.receipt_event_id=r.id order by v.id desc limit 1) o on true
    where security.d74_receipt_payload_active_v1(r.payload,r.course_id)
    group by 1,2
  )
  insert into pipeline.d74_provider_consumer_daily(observed_on,provider_id,admitted_courses,showing_on_both,
    admitted_not_served,pending_readback,provider_published)
  select (now() at time zone 'Australia/Melbourne')::date,c.provider_id,count(*),
    count(*) filter(where c.showing),count(*) filter(where not c.showing and not c.pending),
    count(*) filter(where not c.showing and c.pending),
    not exists(select from security.provider_hidden_v1 h where h.provider_id=c.provider_id)
  from per_course c group by c.provider_id
  on conflict(observed_on,provider_id) do update
  set admitted_courses=excluded.admitted_courses,showing_on_both=excluded.showing_on_both,
    admitted_not_served=excluded.admitted_not_served,pending_readback=excluded.pending_readback,
    provider_published=excluded.provider_published,observed_at=now();
  get diagnostics measured=row_count;
  return measured;
end $fn$;
revoke all on function security.d74_provider_consumer_measure_v1() from public,anon,authenticated,service_role;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('d74-provider-consumer-daily',null,'select security.d74_provider_consumer_measure_v1()',
  md5('select security.d74_provider_consumer_measure_v1()'),'27 0 * * *','A',8,true,'live',30000,interval '2 days',
  'Daily provider-level D74 admission, pending read-back and consumer visibility counts.');
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('d74-provider-consumer-daily','Platform upkeep',28,'University admissions and consumer visibility',
  'Records the daily provider count of admitted courses, Website and Zoho visibility, and pending read-back.',6,false,null);

create table pipeline.d74_official_link_rechecks (
  source_batch_id uuid not null references pipeline.d74_field_batches(id),
  provider_id uuid not null references catalogue.providers(id),
  course_id uuid not null references catalogue.courses(id),
  field text not null references pipeline.module_registry(module),
  reporting_year integer not null,
  job_id uuid not null references pipeline.reader_jobs(id),
  evidence_id uuid not null references pipeline.evidence_artifacts(id),
  source_url text not null,
  row_number bigint not null,
  official_link_id uuid references catalogue.course_links(id) on delete set null,
  link_revision text not null,
  queued_at timestamptz not null default now(),
  rechecked_batch_id uuid references pipeline.d74_field_batches(id),
  reason text,
  receipt_id bigint references pipeline.admin_control_events(id),
  primary key(source_batch_id,evidence_id,row_number,link_revision)
);
comment on table pipeline.d74_official_link_rechecks is 'Exact D74 source rows re-evaluated when their official link changes, retaining the original and recheck batches.';
create index d74_official_link_rechecks_pending_idx
  on pipeline.d74_official_link_rechecks(provider_id,job_id,field,reporting_year,evidence_id,row_number) where rechecked_batch_id is null;
create index d74_disposition_binding_recheck_idx
  on pipeline.d74_row_dispositions(evidence_id,course_id) where reason='OFFICIAL_COURSE_BINDING_MISSING';
alter table pipeline.d74_official_link_rechecks enable row level security;
revoke all on pipeline.d74_official_link_rechecks from public,anon,authenticated,service_role;

create function security.d74_official_link_revision_v1(p_link uuid,p_evidence uuid) returns text
language sql immutable set search_path='' as $fn$
  select p_link::text||':'||coalesce(p_evidence::text,'none')
$fn$;
revoke all on function security.d74_official_link_revision_v1(uuid,uuid) from public,anon,authenticated,service_role;

create function security.d74_enqueue_official_link_recheck_v1(p_link uuid) returns integer
language plpgsql security definer set search_path='' as $fn$
declare
  queued integer;
begin
  insert into pipeline.d74_official_link_rechecks
    (source_batch_id,provider_id,course_id,field,reporting_year,job_id,evidence_id,source_url,row_number,official_link_id,link_revision)
  select distinct on (b.job_id,b.field,b.reporting_year,d.evidence_id,d.row_number)
    b.id,b.provider_id,c.id,b.field,b.reporting_year,b.job_id,e.id,e.source_url,d.row_number,l.id,
    security.d74_official_link_revision_v1(l.id,l.evidence_id)
  from catalogue.course_links l
  join catalogue.courses c on c.id=l.course_id and c.lifecycle_status='active'
  join pipeline.evidence_artifacts e on e.source_url=l.url and e.storage_path is not null and e.content_hash~'^[0-9a-f]{64}$'
  join pipeline.d74_row_dispositions d on d.evidence_id=e.id and d.reason='OFFICIAL_COURSE_BINDING_MISSING'
    and (d.course_id is null or d.course_id=c.id)
  join pipeline.d74_field_batches b on b.id=d.batch_id and b.provider_id=c.provider_id
  join pipeline.reader_jobs j on j.id=b.job_id and j.state='done' and j.route='fields_v1'
  where l.id=p_link and l.status='active' and l.link_type in ('official_course','official')
    and security.provider_page_host_v1(c.provider_id,l.url)='own'
    and coalesce(j.finished_at,j.created_at)>=now()-make_interval(days=>security.pipeline_num_v1('d74.intake_lookback_days',7)::integer)
    and (d.course_id=c.id or exists(select from pipeline.evidence_artifacts link_evidence
      where link_evidence.id=l.evidence_id and link_evidence.source_url=e.source_url
        and link_evidence.storage_path is not null and link_evidence.content_hash=e.content_hash))
    and not exists(select from pipeline.d74_official_link_rechecks prior
      where (prior.job_id,prior.field,prior.reporting_year,prior.evidence_id,prior.row_number,prior.link_revision)=
        (b.job_id,b.field,b.reporting_year,d.evidence_id,d.row_number,security.d74_official_link_revision_v1(l.id,l.evidence_id)))
  order by b.job_id,b.field,b.reporting_year,d.evidence_id,d.row_number,b.created_at desc,b.id
  on conflict do nothing;
  get diagnostics queued=row_count;
  return queued;
end $fn$;
revoke all on function security.d74_enqueue_official_link_recheck_v1(uuid) from public,anon,authenticated,service_role;

create function security.d74_official_link_changed_v1() returns trigger
language plpgsql security definer set search_path='' as $fn$
begin
  if new.status='active' and new.link_type in ('official_course','official')
    and (tg_op='INSERT' or (old.course_id,old.url,old.status,old.link_type,old.evidence_id)
      is distinct from (new.course_id,new.url,new.status,new.link_type,new.evidence_id)) then
    perform security.d74_enqueue_official_link_recheck_v1(new.id);
  end if;
  return new;
end $fn$;
revoke all on function security.d74_official_link_changed_v1() from public,anon,authenticated,service_role;
create trigger d74_recheck_bound_official_link
after insert or update of course_id,url,status,link_type,evidence_id on catalogue.course_links
for each row execute function security.d74_official_link_changed_v1();

create function security.d74_official_link_recheck_ready_v1(
  p_provider uuid,p_job uuid,p_year integer,p_field text,p_evidence uuid default null,p_row bigint default null)
returns boolean language sql stable security definer set search_path='' as $fn$
  select exists(select from pipeline.d74_official_link_rechecks q
  join catalogue.course_links l on l.id=q.official_link_id and l.course_id=q.course_id and l.url=q.source_url
    and l.status='active' and l.link_type in ('official_course','official')
    and q.link_revision=security.d74_official_link_revision_v1(l.id,l.evidence_id)
  where (q.provider_id,q.job_id,q.reporting_year,q.field)=(p_provider,p_job,p_year,p_field)
    and q.rechecked_batch_id is null and (p_evidence is null or (q.evidence_id,q.row_number)=(p_evidence,p_row)))
$fn$;
revoke all on function security.d74_official_link_recheck_ready_v1(uuid,uuid,integer,text,uuid,bigint) from public,anon,authenticated,service_role;

create function security.d74_official_link_recheck_settle_v1() returns trigger
language plpgsql security definer set search_path='' as $fn$
begin
  update pipeline.d74_official_link_rechecks q set rechecked_batch_id=new.batch_id,reason=new.reason,receipt_id=new.receipt_id
  from pipeline.d74_field_batches b,catalogue.course_links l
  where b.id=new.batch_id and q.source_batch_id<>new.batch_id and q.rechecked_batch_id is null
    and (q.provider_id,q.job_id,q.field,q.reporting_year,q.evidence_id,q.row_number)=
        (b.provider_id,b.job_id,b.field,b.reporting_year,new.evidence_id,new.row_number)
    and (new.course_id is null or new.course_id=q.course_id)
    and l.id=q.official_link_id and l.status='active' and l.url=q.source_url and l.course_id=q.course_id
    and q.link_revision=security.d74_official_link_revision_v1(l.id,l.evidence_id);
  return new;
end $fn$;
revoke all on function security.d74_official_link_recheck_settle_v1() from public,anon,authenticated,service_role;
create trigger d74_record_official_link_recheck after insert on pipeline.d74_row_dispositions
for each row execute function security.d74_official_link_recheck_settle_v1();

do $recheck_routes$
declare
  target record;
  d text;
  anchor text;
  next_code text;
begin
  for target in select * from (values
    ('security.d74_intake_batch_v1(uuid,uuid,integer,integer)','intakes','v','where not exists(select from pipeline.d74_row_dispositions seen'),
    ('security.d74_fee_batch_v1(uuid,uuid,integer,integer)','fees','p','where not exists(select from pipeline.d74_row_dispositions d'),
    ('security.d74_english_batch_v1(uuid,uuid,integer,integer)','english','p','where not exists('||chr(10)||'      select from pipeline.d74_row_dispositions d')
  ) t(signature,field,proof_alias,scope)
  loop
    d:=pg_get_functiondef(target.signature::regprocedure);
    anchor:=target.scope;
    next_code:=format('where security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,%L,%I.evidence_id,%I.row_number) or ',
      target.field,target.proof_alias,target.proof_alias)||substr(anchor,length('where ')+1);
    if (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
      raise exception 's1737 COORD-321: normal D74 hold filter changed for %',target.signature;
    end if;
    execute replace(d,anchor,next_code);
  end loop;

  for target in select * from (values
    ('security.d74_intake_candidates_v1(integer,integer)',
      $old$      and not exists(select from pipeline.d74_intake_job_completion completed
        where (completed.provider_id,completed.job_id,completed.reporting_year)=(p.id,j.id,p_year))$old$,
      $new$      and (security.d74_official_link_recheck_ready_v1(p.id,j.id,p_year,'intakes')
        or not exists(select from pipeline.d74_intake_job_completion completed
          where (completed.provider_id,completed.job_id,completed.reporting_year)=(p.id,j.id,p_year)))$new$),
    ('security.d74_field_candidates_v1(integer,integer)',
      $old$      and not exists(select from pipeline.d74_field_job_completion c
        where (c.provider_id,c.job_id,c.field,c.reporting_year)=(p.id,j.id,f.field,p_year))$old$,
      $new$      and (security.d74_official_link_recheck_ready_v1(p.id,j.id,p_year,f.field)
        or not exists(select from pipeline.d74_field_job_completion c
          where (c.provider_id,c.job_id,c.field,c.reporting_year)=(p.id,j.id,f.field,p_year)))$new$)
  ) t(signature,scope,replacement)
  loop
    d:=pg_get_functiondef(target.signature::regprocedure);
    anchor:=target.scope;
    if (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
      raise exception 's1737 COORD-321: normal completed-job filter changed for %',target.signature;
    end if;
    d:=replace(d,anchor,target.replacement);
    if target.signature like '%intake_candidates%' then
      anchor:='order by e.provider_id,e.finished_at desc,e.job_id';
      next_code:='order by e.provider_id,security.d74_official_link_recheck_ready_v1(e.provider_id,e.job_id,p_year,''intakes'') desc,e.finished_at desc,e.job_id';
    else
      anchor:='order by e.provider_id,e.field,e.finished_at desc,e.job_id';
      next_code:='order by e.provider_id,e.field,security.d74_official_link_recheck_ready_v1(e.provider_id,e.job_id,p_year,e.field) desc,e.finished_at desc,e.job_id';
    end if;
    if (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
      raise exception 's1737 COORD-321: normal D74 job order changed for %',target.signature;
    end if;
    execute replace(d,anchor,next_code);
  end loop;
end $recheck_routes$;

create function security.d74_official_link_recheck_identity_v1(
  p_provider uuid,p_job uuid,p_evidence uuid,p_sha text,p_url text,p_text text)
returns table(course_id uuid) language sql stable security definer set search_path='' as $fn$
  select distinct c.id from pipeline.d74_official_link_rechecks q
  join catalogue.course_links l on l.id=q.official_link_id and l.course_id=q.course_id and l.url=p_url
    and l.status='active' and l.link_type in ('official_course','official')
    and q.link_revision=security.d74_official_link_revision_v1(l.id,l.evidence_id)
  join pipeline.evidence_artifacts e on e.id=l.evidence_id and e.source_url=p_url and e.content_hash=p_sha and e.storage_path is not null
  join catalogue.courses c on c.id=l.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
  join catalogue.course_registrations cr on cr.course_id=c.id and lower(cr.scheme)='cricos' and cr.status='active'
    and upper(btrim(cr.registration_code))~'^[0-9]{6}[A-Z]$'
    and p_text~* ('\m'||upper(btrim(cr.registration_code))||'\M')
  where (q.provider_id,q.job_id,q.evidence_id,q.source_url)=(p_provider,p_job,p_evidence,p_url)
    and q.rechecked_batch_id is null
    and not exists(select from catalogue.course_registrations other join catalogue.courses owner on owner.id=other.course_id
      and owner.lifecycle_status='active' and owner.provider_id=p_provider and owner.id<>c.id
      where lower(other.scheme)='cricos' and other.status='active'
        and upper(btrim(other.registration_code))=upper(btrim(cr.registration_code)))
$fn$;
revoke all on function security.d74_official_link_recheck_identity_v1(uuid,uuid,uuid,text,text,text) from public,anon,authenticated,service_role;

do $link_identity$
declare
  d text:=pg_get_functiondef('security.d74_course_pages_v1(uuid,uuid)'::regprocedure);
  anchor text:=$old$      select (array_agg(distinct c.id))[1] course_id
      from catalogue.course_registrations cr
      join catalogue.courses c on c.id=cr.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
      where lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=upper(result.output->>'cricos')
      having count(distinct c.id)=1$old$;
begin
  if (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
    raise exception 's1737 COORD-321: normal CRICOS lookup changed';
  end if;
  execute replace(d,anchor,$new$      with printed_code as materialized (
        select distinct c.id course_id from catalogue.course_registrations cr
        join catalogue.courses c on c.id=cr.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
        where lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=upper(result.output->>'cricos')
      ), candidates as (
        select course_id from printed_code union all
        select l.course_id from security.d74_official_link_recheck_identity_v1(p_provider,p_job,e.id,e.content_hash,e.source_url,
          (select t.output->>'text' from pipeline.reader_job_item_results t
           join pipeline.reader_job_items i using(job_id,evidence_id,route)
           where t.evidence_id=e.id and t.evidence_sha256=e.content_hash and t.route='page_text_v1'
            and t.status='ok' and i.fenced and nullif(btrim(t.output->>'text'),'') is not null
           order by t.recorded_at desc limit 1)) l
        where not exists(select from printed_code)
      )
      select (array_agg(distinct course_id))[1] course_id from candidates having count(distinct course_id)=1$new$);
end $link_identity$;

-- Include links already bound while this release was in flight.
do $existing_links$
declare
  active_link uuid;
begin
  for active_link in
    select distinct l.id from pipeline.d74_row_dispositions d
    join pipeline.d74_field_batches b on b.id=d.batch_id
    join pipeline.evidence_artifacts e on e.id=d.evidence_id
    join catalogue.course_links l on l.url=e.source_url and l.status='active' and l.link_type in ('official_course','official')
      and greatest(l.created_at,l.updated_at,l.last_verified_at)>=b.created_at
    join catalogue.courses c on c.id=l.course_id and c.provider_id=b.provider_id
    where d.reason='OFFICIAL_COURSE_BINDING_MISSING'
  loop
    perform security.d74_enqueue_official_link_recheck_v1(active_link);
  end loop;
end $existing_links$;
