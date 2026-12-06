-- CF-247 s1737 (D74 D-8 and Charter 10.3): retain downstream intent and measure consumer coverage daily.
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
