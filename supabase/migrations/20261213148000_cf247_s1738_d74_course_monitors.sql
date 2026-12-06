-- CF-247 s1738 (D74 D-9): revisit admitted official course links and recheck evidence on change.
-- Replaces: no scheduled freshness observation for admitted course links.
-- Retires: none. Capture and row recheck reuse the existing owned-document and reader services.

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values
 ('pipeline','d74.monitor_cadence_hours','Admitted course page check cadence',
  'Time between direct freshness checks of an active official Australian course link.',
  'number','72',24,168,'hours',3614,'D74','security.d74_course_monitor_tick_v1','COORD-20261207-311'),
 ('pipeline','d74.monitor_pages_per_tick','Admitted course pages per dispatch',
  'Maximum official course pages leased each turn. Each direct read respects robots and the provider host boundary.',
  'number','64',8,128,'pages',3615,'D74','security.d74_course_monitor_tick_v1','COORD-20261207-311'),
 ('pipeline','d74.monitor_recheck_batch','Changed course pages per reader batch',
  'Maximum changed exact page artifacts in a single signed reader manifest.',
  'number','32',1,64,'pages',3616,'D74','security.d74_course_monitor_recheck_v1','COORD-20261207-311'),
 ('pipeline','d74.monitor_document_bytes','Admitted course page size limit',
  'Maximum bytes of an official HTML response observed by the course page monitor.',
  'number','3145728',262144,8388608,'bytes',3617,'D74','security.d74_course_monitor_tick_v1','COORD-20261207-311');

create table pipeline.d74_course_monitors (
  link_id uuid primary key references catalogue.course_links(id) on delete cascade,
  source_url text not null,
  fingerprint text check(fingerprint~'^[0-9a-f]{64}$'),
  checked_at timestamptz,
  last_status text,
  last_reason text,
  active boolean not null default true,
  ticket uuid,
  lease_until timestamptz
);
comment on table pipeline.d74_course_monitors is 'Cadence, exact last observation and in-flight lease for active admitted official Australian course URLs.';
create index d74_course_monitors_due_idx on pipeline.d74_course_monitors(checked_at nulls first,link_id) where active;
alter table pipeline.d74_course_monitors enable row level security;
revoke all on pipeline.d74_course_monitors from public,anon,authenticated,service_role;

create table pipeline.d74_course_monitor_changes (
  evidence_id uuid primary key references pipeline.evidence_artifacts(id),
  link_id uuid references catalogue.course_links(id) on delete set null,
  course_id uuid not null references catalogue.courses(id),
  provider_id uuid not null references catalogue.providers(id),
  previous_fingerprint text not null,
  observed_fingerprint text not null,
  state text not null default 'pending_text' check(state in ('pending_text','reading_text','reading_fields','row_recheck_queued','held')),
  text_job uuid,
  fields_job uuid,
  reason text,
  detected_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table pipeline.d74_course_monitor_changes is 'Retains old and new fingerprints, exact captured evidence, and signed text and field recheck jobs for a changed official course page.';
create index d74_course_monitor_changes_pending_idx on pipeline.d74_course_monitor_changes(updated_at,evidence_id)
  where state in ('pending_text','reading_text','reading_fields');
alter table pipeline.d74_course_monitor_changes enable row level security;
revoke all on pipeline.d74_course_monitor_changes from public,anon,authenticated,service_role;

create function security.d74_course_monitor_scopes_v1()
returns table(link_id uuid,course_id uuid,provider_id uuid,source_url text)
language sql stable security definer set search_path='' as $fn$
  select l.id,c.id,p.id,l.url
  from catalogue.course_links l
  join catalogue.courses c on c.id=l.course_id and c.lifecycle_status='active'
  join catalogue.providers p on p.id=c.provider_id and p.lifecycle_status='active'
  join ref.countries co on co.id=p.country_id and co.iso_alpha2='AU'
  where l.status='active' and l.link_type in ('official_course','official') and nullif(btrim(l.url),'') is not null
$fn$;
revoke all on function security.d74_course_monitor_scopes_v1() from public,anon,authenticated,service_role;

create function public.svc_d74_course_monitor_record_v1(
  p_link uuid,p_ticket uuid,p_status text,p_reason text,p_fingerprint text default null,p_sha256 text default null)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare
  watch pipeline.d74_course_monitors;
  scope record;
  path text;
  artifact uuid;
  result text;
begin
  select * into watch from pipeline.d74_course_monitors w
    where w.link_id=p_link and w.ticket=p_ticket and w.lease_until>now() and w.active for update;
  if not found then return jsonb_build_object('ok',false,'reason','EXPIRED_OR_CONSUMED_LEASE'); end if;
  select * into scope from security.d74_course_monitor_scopes_v1() s
    where s.link_id=p_link and s.source_url=watch.source_url;
  if not found then
    update pipeline.d74_course_monitors set active=false,ticket=null,lease_until=null where link_id=p_link;
    return jsonb_build_object('ok',false,'reason','LINK_SCOPE_CHANGED');
  end if;
  if p_status='held' then
    result:='held';
  elsif p_status='read' and coalesce(p_fingerprint,'')~'^[0-9a-f]{64}$' then
    result:=case when watch.fingerprint is null then 'baseline'
                 when watch.fingerprint=p_fingerprint then 'unchanged' else 'changed' end;
    if result='changed' then
      if coalesce(p_sha256,'')!~'^[0-9a-f]{64}$' then
        return jsonb_build_object('ok',false,'reason','MISSING_EXACT_CAPTURE_HASH');
      end if;
      path:='aer-artifacts/'||scope.provider_id||'/d74-monitor/'||scope.course_id||'/'||p_sha256||'.html.gz';
      if not exists(select from storage.objects o where o.bucket_id='evidence' and o.name=path) then
        return jsonb_build_object('ok',false,'reason','MISSING_EXACT_CAPTURE');
      end if;
      insert into pipeline.evidence_artifacts(entity_id,evidence_type,source_url,storage_path,content_hash,mime_type,metadata)
      values(scope.course_id,'source_snapshot',scope.source_url,path,p_sha256,'text/html',
        jsonb_build_object('source_kind','official_course','provider_id',scope.provider_id,
          'course_id',scope.course_id,'link_id',p_link,'by','d74_course_monitor',
          'previous_fingerprint',watch.fingerprint,'observed_fingerprint',p_fingerprint))
      returning id into artifact;
      insert into pipeline.d74_course_monitor_changes
        (evidence_id,link_id,course_id,provider_id,previous_fingerprint,observed_fingerprint)
      values(artifact,p_link,scope.course_id,scope.provider_id,watch.fingerprint,p_fingerprint);
    end if;
  else
    return jsonb_build_object('ok',false,'reason','UNPROVED_PAGE_OBSERVATION');
  end if;
  update pipeline.d74_course_monitors set checked_at=now(),last_status=result,
    last_reason=case when result='held' then left(coalesce(nullif(p_reason,''),'READ_UNAVAILABLE'),120) end,
    fingerprint=case when result='held' then watch.fingerprint else p_fingerprint end,
    ticket=null,lease_until=null where link_id=p_link;
  return jsonb_build_object('ok',true,'status',result,'evidence_id',artifact);
end $fn$;
revoke all on function public.svc_d74_course_monitor_record_v1(uuid,uuid,text,text,text,text) from public,anon,authenticated;
grant execute on function public.svc_d74_course_monitor_record_v1(uuid,uuid,text,text,text,text) to service_role;

create function security.d74_course_monitor_tick_v1()
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare
  item record;
  new_ticket uuid:=gen_random_uuid();
  work jsonb:='[]';
  total integer:=0;
  held integer:=0;
  bytes integer:=security.pipeline_num_v1('d74.monitor_document_bytes',3145728)::integer;
  due_before timestamptz:=now()-make_interval(hours=>security.pipeline_num_v1('d74.monitor_cadence_hours',72)::integer);
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-course-monitor')) then return jsonb_build_object('busy',true); end if;
  with scopes as materialized (select * from security.d74_course_monitor_scopes_v1()),
  registered as (
    insert into pipeline.d74_course_monitors(link_id,source_url)
    select s.link_id,s.source_url from scopes s
    on conflict(link_id) do update set source_url=excluded.source_url,active=true,
      fingerprint=null,checked_at=null,last_status=null,last_reason=null,ticket=null,lease_until=null
    where pipeline.d74_course_monitors.source_url is distinct from excluded.source_url or not pipeline.d74_course_monitors.active
    returning link_id
  )
  update pipeline.d74_course_monitors w set active=false,ticket=null,lease_until=null
    where w.active and not exists(select from scopes s where s.link_id=w.link_id);

  for item in
    select w.link_id,w.source_url,w.fingerprint,s.course_id,s.provider_id,
      security.provider_hosts_v1(s.provider_id) hosts,
      security.provider_page_host_v1(s.provider_id,w.source_url) ownership
    from pipeline.d74_course_monitors w join security.d74_course_monitor_scopes_v1() s on s.link_id=w.link_id
    where w.active and w.source_url=s.source_url and (w.checked_at is null or w.checked_at<=due_before)
      and (w.lease_until is null or w.lease_until<=now())
    order by w.checked_at nulls first,w.link_id
    limit security.pipeline_num_v1('d74.monitor_pages_per_tick',64)::integer
    for update of w skip locked
  loop
    if item.source_url !~ '^https://[^/?#@[:space:]]+([/?][^#[:space:]]*)?$'
      or item.ownership is distinct from 'own' or cardinality(item.hosts)=0 then
      update pipeline.d74_course_monitors set checked_at=now(),last_status='held',
        last_reason='ACTIVE_HTTPS_PROVIDER_HOST_UNPROVED',ticket=null,lease_until=null where link_id=item.link_id;
      held:=held+1;
      continue;
    end if;
    update pipeline.d74_course_monitors set ticket=new_ticket,lease_until=now()+interval '10 minutes' where link_id=item.link_id;
    work:=work||jsonb_build_array(jsonb_build_object('link_id',item.link_id,'url',item.source_url,
      'fingerprint',item.fingerprint,'course_id',item.course_id,'provider_id',item.provider_id,'hosts',to_jsonb(item.hosts)));
    total:=total+1;
    -- Fixed Edge fan-out bound: one direct task per item in a small worker invocation.
    if jsonb_array_length(work)=8 then
      perform pipeline.svc_pilot_submit_nonce('ondemand-crawl',jsonb_build_object('action','course_monitor','mode','course_monitor',
        'ticket',new_ticket,'document_bytes',bytes,'items',work));
      work:='[]';
    end if;
  end loop;
  if jsonb_array_length(work)>0 then
    perform pipeline.svc_pilot_submit_nonce('ondemand-crawl',jsonb_build_object('action','course_monitor','mode','course_monitor',
      'ticket',new_ticket,'document_bytes',bytes,'items',work));
  end if;
  return jsonb_build_object('dispatched',total,'held_before_request',held);
end $fn$;
revoke all on function security.d74_course_monitor_tick_v1() from public,anon,authenticated,service_role;

create function security.d74_course_monitor_recheck_v1()
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare
  batch record;
  route text;
  job uuid;
  answer jsonb;
  submitted integer:=0;
  reporting_year integer:=extract(year from now() at time zone 'Australia/Melbourne')::integer
    +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer;
  batch_limit integer:=least(security.pipeline_num_v1('d74.monitor_recheck_batch',32)::integer,
    security.pipeline_num_v1('cloudflare_reader.job_items_max',2000)::integer);
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-course-monitor-recheck')) then return jsonb_build_object('busy',true); end if;
  update pipeline.d74_course_monitor_changes c set state='held',reason='LINK_SCOPE_CHANGED',updated_at=now()
    from pipeline.evidence_artifacts e
    where e.id=c.evidence_id and c.state in ('pending_text','reading_text','reading_fields')
      and not exists(select from security.d74_course_monitor_scopes_v1() l where l.link_id=c.link_id
        and l.course_id=c.course_id and l.provider_id=c.provider_id and l.source_url=e.source_url);
  update pipeline.d74_course_monitor_changes c set state='held',
    reason=case when c.state='reading_text' then 'EXACT_TEXT_NOT_RETURNED' else 'FENCED_FIELDS_NOT_RETURNED' end,
    updated_at=now()
    from pipeline.reader_jobs j,pipeline.evidence_artifacts e
    where j.id=case when c.state='reading_text' then c.text_job else c.fields_job end
      and c.state in ('reading_text','reading_fields') and e.id=c.evidence_id
      and (j.state in ('refused','failed','done') or j.finished_at is not null)
      and not exists(select from pipeline.reader_job_item_results r join pipeline.reader_job_items i using(job_id,evidence_id,route)
        where r.job_id=j.id and r.evidence_id=c.evidence_id and r.evidence_sha256=e.content_hash and r.status='ok' and i.fenced
          and (c.state='reading_fields' and r.route='fields_v1' or c.state='reading_text' and r.route='page_text_v1'
            and nullif(btrim(r.output->>'text'),'') is not null));
  update pipeline.d74_course_monitor_changes c set
    state=case when t.code in ('university','university_college') then 'row_recheck_queued' else 'held' end,
    reason=case when t.code in ('university','university_college') then null else 'D74_UNIVERSITY_ROW_RECHECK_OUT_OF_SCOPE' end,
    updated_at=now()
    from pipeline.reader_jobs j,catalogue.providers p left join ref.provider_types t on t.id=p.provider_type_id
    where j.id=c.fields_job and p.id=c.provider_id and c.state='reading_fields' and j.state='done';

  for batch in
    with ready as (
      select c.provider_id,c.state,c.evidence_id,c.updated_at,
        row_number() over(partition by c.provider_id,c.state order by c.updated_at,c.evidence_id) pos
      from pipeline.d74_course_monitor_changes c
      where (c.state='pending_text' or c.state='reading_text'
        and exists(select from pipeline.reader_jobs j where j.id=c.text_job and j.state='done'))
    )
    select r.provider_id,r.state,array_agg(r.evidence_id order by r.pos) ids
    from ready r where r.pos<=batch_limit group by r.provider_id,r.state
    order by min(r.updated_at),r.provider_id,r.state limit 2 -- Fixed dispatcher bound on reader submissions per turn.
  loop
    route:=case when batch.state='pending_text' then 'page_text_v1' else 'fields_v1' end;
    answer:=public.svc_ondemand_submit_v1(batch.provider_id,route,batch.ids,'d74-course-monitor',null,reporting_year,
      'D74 exact changed official course page recheck');
    job:=(answer#>>'{jobs,0}')::uuid;
    if job is null then
      update pipeline.d74_course_monitor_changes set reason='READER_SUBMISSION_REFUSED',updated_at=now() where evidence_id=any(batch.ids);
      continue;
    end if;
    update pipeline.d74_course_monitor_changes set
      state=case when route='page_text_v1' then 'reading_text' else 'reading_fields' end,
      text_job=case when route='page_text_v1' then job else text_job end,
      fields_job=case when route='fields_v1' then job else fields_job end,
      reason=null,updated_at=now() where evidence_id=any(batch.ids);
    submitted:=submitted+1;
  end loop;
  return jsonb_build_object('submitted',submitted);
end $fn$;
revoke all on function security.d74_course_monitor_recheck_v1() from public,anon,authenticated,service_role;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
select name,null,command,md5(command),cadence,'A',8,true,'live',30000,interval '30 minutes',note
from (values
 ('d74-course-monitor','select security.d74_course_monitor_tick_v1()','*/10 * * * *',
   'Direct cadence checks of every active admitted official Australian course link, with typed holds and retained changes.'),
 ('d74-course-monitor-recheck','select security.d74_course_monitor_recheck_v1()','2,12,22,32,42,52 * * * *',
   'Submits exact changed official pages to the existing fenced text reader followed by the fields reader.')) target(name,command,cadence,note);
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage) values
 ('d74-course-monitor','Platform upkeep',28,'Check admitted course pages for changes',
  'Observes active official Australian course links on the configured cadence.',6,false,null),
 ('d74-course-monitor-recheck','Platform upkeep',29,'Recheck changed official course pages',
  'Passes the retained exact page to the existing signed field readers.',6,false,null);
