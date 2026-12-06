-- CF-247 s1719. A missing teaching calendar stays open until Rule B has an approved edition and exact official evidence.
-- Replaces: security.brain_governed_work_v1(integer) delegates to the class-filtered dispatcher with all existing classes.
-- Retires: nothing.

do $pre$ begin
 if md5(pg_get_functiondef('security.brain_governed_work_v1(integer)'::regprocedure)) is distinct from '1cc28694b0558dd299438bf26808bc13'
 then raise exception 's1719: governed dispatcher predecessor changed'; end if;
end $pre$;

create table pipeline.calendar_gap_jobs (
 gap_id bigint primary key references pipeline.brain_gap_progress(gap_id),
 provider_id uuid not null references catalogue.providers(id), edition integer not null,
 source_url text, evidence_id uuid references pipeline.evidence_artifacts(id),sha256 text check(sha256~'^[0-9a-f]{64}$'),
 crawl_id uuid references pipeline.ondemand_crawls(id),text_job uuid references pipeline.reader_job_manifests(job_id),
 calendar_job uuid references pipeline.reader_job_manifests(job_id),proposal_id uuid references pipeline.provider_policy_proposals(id),
 detail jsonb not null default '{}', updated_at timestamptz not null default now()
);
comment on table pipeline.calendar_gap_jobs is 'D68 calendar_missing keeps the provider, edition, two signed reader jobs and the exact Rule B proposal together.';
alter table pipeline.calendar_gap_jobs enable row level security;
revoke all on pipeline.calendar_gap_jobs from public,anon,authenticated,service_role;

create function security.calendar_gap_decision_v1(p_provider uuid,p_year int) returns jsonb
language sql stable security definer set search_path='' as $fn$
 select jsonb_build_object('proposal_id',d.proposal_id,'evidence_id',d.evidence_id,'sha256',d.content_hash,'source_url',d.source_url,'edition',p_year,'quotes',d.quotes)
 from pipeline.calendar_qualify_decisions d join pipeline.evidence_artifacts e on e.id=d.evidence_id and e.content_hash=d.content_hash and e.source_url=d.source_url
 join pipeline.provider_policy_proposals p on p.id=d.proposal_id and p.status='approved' and p.provider_id=d.provider_id and p.evidence_id=e.id
 where d.provider_id=p_provider and d.edition_year=p_year and d.verdict='approved' and d.approved_at is not null and d.withdrawn_at is null
 and d.detail->>'scope'='main_teaching' and e.storage_path is not null and (e.valid_to is null or e.valid_to>now())
 and security.provider_page_host_v1(p_provider,e.source_url)='own' and jsonb_typeof(d.quotes)='array' and jsonb_array_length(d.quotes)>0
 order by d.approved_at desc,d.proposal_id limit 1;
$fn$;
revoke all on function security.calendar_gap_decision_v1(uuid,int) from public,anon,authenticated,service_role;

create function security.calendar_gap_periods_v1(p_text text,p_rows jsonb,p_year int)
returns jsonb language plpgsql stable set search_path='' as $fn$
declare x jsonb; q text; label text; day date; printed text; proof jsonb;
 periods jsonb:='[]'; used text[]:='{}'; starts text[];
begin
 if p_year is null or nullif(btrim(p_text),'') is null or jsonb_typeof(p_rows) is distinct from 'array' then
  return jsonb_build_object('reason','MISSING_CALENDAR_TEXT_OR_ROWS'); end if;
 if p_text~*'(campus-specific|course-specific|superseded calendar|previous calendar)' then
  return jsonb_build_object('reason','CALENDAR_SCOPE_EXCEPTION'); end if;
 for x in select value from jsonb_array_elements(p_rows) loop
  label:=lower(btrim(x->>'period')); q:=x->>'quote';
  if nullif(q,'') is null or strpos(p_text,q)=0 or nullif(x->>'campus','') is not null or
    label !~ '^(semester|trimester|session|term|study period|teaching period) [1-6]$' or label is null or
    strpos(lower(q),label)=0 or q!~*'\m(starts?|commences?|begins?|teaching|classes|week 1)\M' or
    q~*'\m(census|exams?|ends?|orientation|break|deadline|withdrawal|recommences?)\M'
    then return jsonb_build_object('reason','UNPROVEN_TEACHING_START'); end if;
  if coalesce(x->>'date','')!~('^'||p_year||'-[0-9]{2}-[0-9]{2}$') or not pg_input_is_valid(x->>'date','date') then
    return jsonb_build_object('reason','INVALID_EDITION_DATE'); end if;
  day:=(x->>'date')::date;
  select array_agg(m[1]) into starts from regexp_matches(q,
    '([0-9]{1,2}(?:st|nd|rd|th)?[- /](?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)[.]?[- /][0-9]{4}|[0-9]{4}-[0-9]{2}-[0-9]{2})','gi') m;
  if cardinality(starts) is distinct from 1 then return jsonb_build_object('reason','AMBIGUOUS_OR_ABSENT_PRINTED_DATE'); end if;
  printed:=regexp_replace(starts[1],'([0-9])(st|nd|rd|th)','\1','i');
  if not pg_input_is_valid(printed,'date') then return jsonb_build_object('reason','INVALID_PRINTED_DATE'); end if;
  if printed::date<>day then return jsonb_build_object('reason','QUOTE_DATE_MISMATCH'); end if;
  if label=any(used) then return jsonb_build_object('reason','DUPLICATE_PERIOD'); end if;
  used:=array_append(used,label);
  proof:=jsonb_build_object('year',p_year,'month',extract(month from day)::int,'day',extract(day from day)::int,'date',day,'quote',q);
  periods:=periods||jsonb_build_array(jsonb_build_object('period',replace(label,' period ','_period '),'years',jsonb_build_array(p_year),
    'months',jsonb_build_array(extract(month from day)::int),'quotes',jsonb_build_array(q),'starts',jsonb_build_array(proof),'deadlines','[]'::jsonb));
 end loop;
 if jsonb_array_length(periods)=0 then return jsonb_build_object('reason','NO_PRINTED_TEACHING_START'); end if;
 return jsonb_build_object('periods',periods);
end $fn$;
revoke all on function security.calendar_gap_periods_v1(text,jsonb,int) from public,anon,authenticated,service_role;

create function security.calendar_gap_source_v1(p_provider uuid,p_year int) returns table(url text,evidence_id uuid,sha text)
language sql stable security definer set search_path='' as $fn$
 with candidates as (
  select s.url,s.evidence_id,s.content_hash sha,1 priority from pipeline.provider_fact_sources s where s.provider_id=p_provider and s.kind='intake_calendar'
    and s.decision is distinct from 'rejected' and s.status not in ('failed','rejected')
  union all
  select f.url,f.evidence_id,f.last_sha256,2 from pipeline.university_fetch_plans f where f.provider_id=p_provider and f.kind='calendar' and f.state in ('stored','planned')
 ), checked as (
  select c.url,e.id,e.content_hash,c.priority,c.url~('(^|[^0-9])'||p_year||'([^0-9]|$)') target_year
  from candidates c left join pipeline.evidence_artifacts e on e.id=c.evidence_id and e.source_url=c.url and e.content_hash=c.sha
    and e.content_hash~'^[0-9a-f]{64}$' and e.storage_path is not null and (e.valid_to is null or e.valid_to>now())
  where c.url~'^https://' and security.provider_page_host_v1(p_provider,c.url)='own'
    and not exists(select from pipeline.provider_fact_sources rejected where rejected.provider_id=p_provider and rejected.url=c.url and rejected.decision='rejected')
 ) select checked.url,id,content_hash from checked where target_year or checked.url!~'(19|20)[0-9]{2}'
 order by target_year desc,(id is not null) desc,priority,checked.url limit 1;
$fn$;
revoke all on function security.calendar_gap_source_v1(uuid,int) from public,anon,authenticated,service_role;

create function security.calendar_gap_step_v1(p_gap bigint,p_action text) returns jsonb language plpgsql security definer set search_path='' as $fn$
declare j pipeline.calendar_gap_jobs; candidate record; receipt jsonb; proposed jsonb; capture jsonb;
 source_id uuid; new_proposal uuid; job uuid; read_route text; text_result jsonb; calendar_result jsonb; check_result record; current_status text;
begin
 select * into strict j from pipeline.calendar_gap_jobs where gap_id=p_gap for update;
 receipt:=security.calendar_gap_decision_v1(j.provider_id,j.edition);
 if receipt is not null then return jsonb_build_object('status','solved','decision',receipt); end if;
 if p_action='calendar_official_source_lookup' then
   if j.source_url is null then
     select * into candidate from security.calendar_gap_source_v1(j.provider_id,j.edition);
     if not found then return jsonb_build_object('status','failed','reason','NO_OFFICIAL_CALENDAR_SOURCE'); end if;
     update pipeline.calendar_gap_jobs set source_url=candidate.url,evidence_id=candidate.evidence_id,sha256=candidate.sha,updated_at=now() where gap_id=p_gap;
   end if;
   return jsonb_build_object('status','advance');
 end if;
 if p_action='calendar_stored_read' and j.evidence_id is null then
   if j.crawl_id is null then
     select c.id into j.crawl_id from pipeline.ondemand_crawls c where c.provider_id=j.provider_id and c.page_url=j.source_url
      and c.created_at>=now()-make_interval(days=>security.pipeline_num_v1('fetch.remap_days',30)::int)
      order by c.created_at desc limit 1;
     if j.crawl_id is null then
       capture:=security.ondemand_page_capture_v2(j.provider_id,j.source_url,'Missing university calendar '||p_gap,'mapping_build','direct_first',null);
       j.crawl_id:=(capture->>'crawl_id')::uuid;
     end if;
     if j.crawl_id is null then return jsonb_build_object('status','failed','reason','CALENDAR_CAPTURE_REFUSED','detail',capture); end if;
     update pipeline.calendar_gap_jobs set crawl_id=j.crawl_id,updated_at=now() where gap_id=p_gap;
   end if;
   select e.id,e.content_hash into j.evidence_id,j.sha256 from pipeline.ondemand_crawl_pages cp join pipeline.evidence_artifacts e on e.id=cp.evidence_id
     and e.content_hash=cp.sha256 and e.source_url=cp.url and e.storage_path is not null
    where cp.crawl_id=j.crawl_id and e.source_url=j.source_url and (e.valid_to is null or e.valid_to>now()) order by cp.stored_at desc limit 1;
   if j.evidence_id is null then
      select state into current_status from pipeline.ondemand_crawls where id=j.crawl_id;
      return jsonb_build_object('status',case when current_status in ('starting','running') then 'wait' else 'failed' end,
        'reason','CALENDAR_CAPTURE_'||upper(coalesce(current_status,'MISSING')),'crawl_id',j.crawl_id);
   end if;
   update pipeline.calendar_gap_jobs set evidence_id=j.evidence_id,sha256=j.sha256,updated_at=now() where gap_id=p_gap;
 end if;
 if not exists(select from pipeline.evidence_artifacts e where e.id=j.evidence_id and e.content_hash=j.sha256 and e.source_url=j.source_url
  and e.storage_path is not null and (e.valid_to is null or e.valid_to>now()) and security.provider_page_host_v1(j.provider_id,j.source_url)='own') then
  return jsonb_build_object('status','failed','reason','CALENDAR_SOURCE_CHANGED'); end if;

 if p_action in ('calendar_stored_read','calendar_read') then
   read_route:=case p_action when 'calendar_stored_read' then 'page_text_v1' else 'calendar_v1' end;
   job:=case p_action when 'calendar_stored_read' then j.text_job else j.calendar_job end;
   if job is null then
     select r.job_id into job from pipeline.reader_job_item_results r join pipeline.reader_job_items i using(job_id,evidence_id,route)
      join pipeline.reader_job_manifests m on m.job_id=r.job_id
      where r.evidence_id=j.evidence_id and r.evidence_sha256=j.sha256 and r.route=read_route and r.status='ok' and i.fenced
        and (read_route='page_text_v1' or m.fee_year=j.edition) order by r.recorded_at desc limit 1;
     if job is null then
       proposed:=public.svc_ondemand_submit_v1(j.provider_id,read_route,array[j.evidence_id],'brain-calendar',null,j.edition,'Calendar gap '||p_gap);
       if jsonb_typeof(proposed->'jobs') is distinct from 'array' or jsonb_array_length(proposed->'jobs')<>1 then raise exception 'Calendar read refused'; end if;
       job:=(proposed#>>'{jobs,0}')::uuid;
     end if;
     update pipeline.calendar_gap_jobs set text_job=case when read_route='page_text_v1' then job else text_job end,
       calendar_job=case when read_route='calendar_v1' then job else calendar_job end,updated_at=now() where gap_id=p_gap;
   end if;
   if exists(select from pipeline.reader_job_item_results r join pipeline.reader_job_items i using(job_id,evidence_id,route)
       where r.job_id=job and r.evidence_id=j.evidence_id and r.evidence_sha256=j.sha256 and r.route=read_route and r.status='ok' and i.fenced) then
     return jsonb_build_object('status','advance','job',job,'sha256',j.sha256); end if;
   select state into current_status from pipeline.reader_jobs where id=job;
   return jsonb_build_object('status',case when current_status in ('refused','failed','stopped','done') then 'failed' else 'wait' end,
    'reason','CALENDAR_READER_'||upper(coalesce(current_status,'QUEUED')),'job',job);
 end if;
 if p_action<>'calendar_qualify' then raise exception 'Unknown calendar action %',p_action; end if;
 if j.proposal_id is null then
   select r.output into text_result from pipeline.reader_job_item_results r join pipeline.reader_job_items i using(job_id,evidence_id,route)
     where r.job_id=j.text_job and r.evidence_id=j.evidence_id and r.evidence_sha256=j.sha256 and r.route='page_text_v1' and r.status='ok' and i.fenced;
   select r.output into calendar_result from pipeline.reader_job_item_results r join pipeline.reader_job_items i using(job_id,evidence_id,route)
     where r.job_id=j.calendar_job and r.evidence_id=j.evidence_id and r.evidence_sha256=j.sha256 and r.route='calendar_v1' and r.status='ok' and i.fenced;
   if text_result->'text_truncated' is distinct from 'false'::jsonb then return jsonb_build_object('status','failed','reason','CALENDAR_TEXT_INCOMPLETE'); end if;
   proposed:=security.calendar_gap_periods_v1(text_result->>'text',calendar_result->'rows',j.edition);
   if not proposed ? 'periods' then return proposed||jsonb_build_object('status','failed'); end if;
   perform pg_advisory_xact_lock(hashtextextended('calendar-gap-source:'||j.provider_id||':'||j.source_url,0));
   insert into pipeline.provider_fact_sources(provider_id,kind,url,found_via,status,evidence_id,content_hash,read_at)
     values(j.provider_id,'intake_calendar',j.source_url,'search','read',j.evidence_id,j.sha256,now()) on conflict do nothing;
   select f.id into source_id from pipeline.provider_fact_sources f where f.provider_id=j.provider_id and f.kind='intake_calendar' and f.url=j.source_url
      and f.evidence_id=j.evidence_id and f.content_hash=j.sha256 and f.decision is distinct from 'rejected' and f.status in ('read','parsed') for update;
   if source_id is null then return jsonb_build_object('status','failed','reason','FACT_SOURCE_CHANGED_OR_REJECTED'); end if;
   select id,status into new_proposal,current_status from pipeline.provider_policy_proposals where fact_source_id=source_id and status not in ('superseded','no_values')
    order by created_at desc limit 1;
   if new_proposal is null then
     proposed:=public.svc_provider_policy_record(source_id,proposed||jsonb_build_object('parser','brain-calendar-v1'));
     new_proposal:=(proposed->>'id')::uuid;
   end if;
   update pipeline.calendar_gap_jobs set proposal_id=new_proposal,updated_at=now() where gap_id=p_gap returning * into j;
 end if;
 select * into check_result from security.calendar_qualify_check_v1(j.proposal_id);
 if check_result.qualifies is not true or check_result.edition_year is distinct from j.edition or check_result.evidence_id is distinct from j.evidence_id
  or check_result.content_hash is distinct from j.sha256 then
  return jsonb_build_object('status','failed','reason',coalesce(check_result.reason,'RULE_B_NOT_QUALIFIED'),'proposal_id',j.proposal_id); end if;
 -- The native qualification dispatcher writes the decision. A check alone cannot clear the gap.
 return jsonb_build_object('status','wait','reason','GOVERNED_CALENDAR_DECISION_PENDING','proposal_id',j.proposal_id);
end $fn$;
revoke all on function security.calendar_gap_step_v1(bigint,text) from public,anon,authenticated,service_role;

create function security.calendar_gap_open_v1(p_provider uuid,p_year int) returns bigint
language plpgsql security definer set search_path='' as $fn$
declare src record; signature text; gap bigint; flag bigint; proof jsonb;
begin
 perform pg_advisory_xact_lock(hashtextextended('calendar-gap:'||p_provider||':'||p_year,0));
 if not exists(select from catalogue.providers p join ref.provider_types t on t.id=p.provider_type_id
   where p.id=p_provider and p.lifecycle_status='active' and t.code in ('university','university_college')
   and exists(select from catalogue.courses c where c.provider_id=p.id and c.lifecycle_status='active' and c.open_to_international)) then return null; end if;
 if security.calendar_gap_decision_v1(p_provider,p_year) is not null or exists(select from pipeline.calendar_gap_jobs j
  join pipeline.brain_gap_progress g using(gap_id) where j.provider_id=p_provider and j.edition=p_year and g.state='queued') then return null; end if;
 select * into src from security.calendar_gap_source_v1(p_provider,p_year);
 signature:='calendar:'||p_year||':'||md5(coalesce(src.url,'')||':'||coalesce(src.sha,''));
 if exists(select from pipeline.gap_register g where g.gap_kind='d68_roadblock' and g.scope_kind='university' and g.scope_key=p_provider::text
   and g.module='calendar' and g.source_key=signature) then return null; end if;
 proof:=jsonb_build_object('class_key','calendar_missing','edition',p_year,'url',src.url,'expected_sha256',src.sha);
 gap:=security.engine_gap_open_v1('d68_roadblock','university',p_provider::text,p_provider,'calendar',proof,'brain-detector',signature);
 insert into pipeline.enrichment_flags(entity,entity_key,provider_id,field,reason_code,reason,source,kind,evidence)
  values('university_calendar',gap::text,p_provider,'calendar','calendar_missing','No approved main teaching calendar for the target edition','brain-detector','soft',proof) returning id into flag;
 insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version) values(gap,flag,'calendar_missing',1);
 insert into pipeline.calendar_gap_jobs(gap_id,provider_id,edition) values(gap,p_provider,p_year);
 return gap;
end $fn$;
revoke all on function security.calendar_gap_open_v1(uuid,int) from public,anon,authenticated,service_role;

create function security.calendar_gap_sweep_v1() returns int language plpgsql security definer set search_path='' as $fn$
declare candidate record; opened int:=0; cap int:=security.pipeline_num_v1('mapping.autobuild_batch',12)::int;
 yr int:=extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int;
begin
 if not pg_try_advisory_xact_lock(hashtextextended('calendar-gap-sweep',0)) then return 0; end if;
 for candidate in select distinct p.id from catalogue.providers p join ref.provider_types t on t.id=p.provider_type_id
   where p.lifecycle_status='active' and t.code in ('university','university_college') and (
    exists(select from pipeline.mapping_builds b where b.provider_id=p.id and b.edition=yr)
    or exists(select from pipeline.university_fetch_plans f where f.provider_id=p.id and f.kind='calendar')
    or exists(select from pipeline.provider_fact_sources s where s.provider_id=p.id and s.kind='intake_calendar' and s.decision is distinct from 'rejected'))
   order by p.id loop
    if security.calendar_gap_open_v1(candidate.id,yr) is not null then opened:=opened+1; end if;
    exit when opened>=cap;
 end loop;
 return opened;
end $fn$;
revoke all on function security.calendar_gap_sweep_v1() from public,anon,authenticated,service_role;

insert into pipeline.brain_roadblock_classes(class_key,label,detector,scope_kind,escalation)
 values('calendar_missing','Missing approved teaching calendar','Target edition calendar sources and missing Rule B decision','provider','exhausted');
insert into pipeline.brain_playbooks(class_key,version,active) values('calendar_missing',1,true);
insert into pipeline.brain_action_routes(action_kind,toolset_key,target,execution_mode,required_gate)
select k,'pipeline','security.calendar_gap_step_v1(bigint,text)'::regprocedure,'registered_service',g from (values
 ('calendar_official_source_lookup','Owned provider fact source or scoped university calendar plan'),
 ('calendar_stored_read','Current retained official bytes, matched SHA and a fenced page-text result'),
 ('calendar_read','Edition-pinned calendar reader on the same official bytes'),
 ('calendar_qualify','Dated verbatim starts and native approved Rule B decision for this provider and edition')) actions(k,g);
insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,success_test,max_attempts,enabled)
select 'calendar_missing',1,pos,k,'pipeline',0,k||'_receipt',2,true from
 unnest(array['calendar_official_source_lookup','calendar_stored_read','calendar_read','calendar_qualify']) with ordinality a(k,pos);


-- Calendar and mapping work share the native receipt ledger, version-pinned steps and row locks.
CREATE FUNCTION security.brain_governed_classes_v1(p_limit integer, p_classes text[])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  item record;
  started timestamptz;
  observation jsonb;
  outcome text;
  step_attempt integer;
  wait_since timestamptz;
  handled integer:=0;
  wait_minutes integer:=security.pipeline_num_v1('brain.action_wait_minutes',120)::integer;
  retry_minutes integer:=security.pipeline_num_v1('brain.stall_retry_minutes',30)::integer;
begin
  if coalesce(p_limit,0)<1 then return 0; end if;
  for item in
    select a.class_key,a.gap_id,a.flag_id,a.opened_at,coalesce(s.position,0) position,
      coalesce(s.action_kind,'playbook_step_disabled') action_kind,coalesce(s.max_attempts,1) max_attempts
    from pipeline.brain_gap_progress a
    left join lateral (
      select step.position,step.action_kind,step.max_attempts
      from pipeline.brain_playbook_steps step
      join pipeline.brain_action_routes r using (action_kind,toolset_key)
      where (step.class_key,step.version)=(a.class_key,a.version) and step.enabled and ((r.execution_mode='observation'
        and (step.action_kind,step.success_test) in (
          ('observe_plan_gate','d63_qualified_adoption_receipt'),('stored_read','owned_course_artifact_read'),
          ('requalify','pinned_draft_passes_module_qualification'),('mapping_activation_handoff','d56_activation_gate_receipt')))
         or (a.class_key='mapping_incomplete' and r.execution_mode='registered_service'
          and step.action_kind=any(array['fetch_planned','derive_url_pattern','derive_intl_view','mine_patterns','calendar_lookup','fee_schedule_lookup','save_draft','qualify_by_row'])
          and step.success_test=step.action_kind||'_receipt')
         or (a.class_key='calendar_missing' and r.execution_mode='registered_service'
           and r.target='security.calendar_gap_step_v1(bigint,text)'::regprocedure
           and step.action_kind in ('calendar_official_source_lookup','calendar_stored_read','calendar_read','calendar_qualify')
           and step.success_test=step.action_kind||'_receipt'))
        and not exists(select from pipeline.recovery_actions e where e.rule_key='brain_stall_observe'
          and e.scope_key=a.gap_id::text and e.result->>'position'=step.position::text and e.result->>'outcome'='advance')
      order by step.position limit 1
    ) s on true
    where a.state='queued' and (p_classes is null or a.class_key=any(p_classes)) and a.next_at<=now() and (s.position is not null
      or a.class_key in ('plan_gate_failure','qualification_dispatch_blocked','mapping_incomplete','calendar_missing')
      or (a.class_key='stall' and not exists (
        select from pipeline.brain_playbook_steps step where (step.class_key,step.version)=(a.class_key,a.version)
          and step.enabled and (step.action_kind,step.success_test)=('observe_dispatcher','dispatch_progress'))))
    order by a.next_at,a.gap_id limit least(p_limit,200) for update of a skip locked
  loop
    started:=clock_timestamp();
    if item.action_kind='playbook_step_disabled' then
      observation:=jsonb_build_object('status','failed','reason','PLAYBOOK_STEP_DISABLED_OR_EXHAUSTED');
    elsif item.class_key='calendar_missing' then
      begin
        observation:=security.calendar_gap_step_v1(item.gap_id,item.action_kind);
      exception when others then
        observation:=jsonb_build_object('status','failed','reason','CALENDAR_EXECUTOR_ERROR','sqlstate',sqlstate,'detail',left(sqlerrm,300));
      end;
    elsif item.class_key='mapping_incomplete' then
      begin
        observation:=case item.action_kind
          when 'fetch_planned' then security.mapping_build_fetch_v1(item.gap_id)
          when 'save_draft' then security.mapping_build_save_v1(item.gap_id)
          when 'qualify_by_row' then security.mapping_build_qualify_v1(item.gap_id)
          else security.mapping_build_derive_v1(item.gap_id,item.action_kind) end;
      exception when others then
        observation:=jsonb_build_object('status','failed','reason','MAPPING_EXECUTOR_ERROR','sqlstate',sqlstate,'detail',left(sqlerrm,300));
      end;
    elsif item.action_kind='observe_plan_gate' then
      observation:=case when security.brain_d63_adopted_v1(item.gap_id) then jsonb_build_object('status','solved')
        else jsonb_build_object('status','wait','reason','D63_ADOPTION_RECEIPT_PENDING') end;
    elsif item.action_kind='stored_read' then
      observation:=security.brain_stored_read_v1(item.gap_id);
      outcome:=case when observation->>'status'='verified' then 'solved' else 'failed' end;
      observation:=jsonb_build_object('status',outcome,'stored_read',observation);
    else
      observation:=security.brain_qualification_receipt_v1(item.gap_id,item.action_kind='mapping_activation_handoff');
    end if;
    select count(*)+1,min(e.at) into step_attempt,wait_since from pipeline.recovery_actions e
    where e.rule_key='brain_stall_observe' and e.scope_key=item.gap_id::text and e.result->>'position'=item.position::text;
    outcome:=case observation->>'status'
      when 'solved' then 'solved'
      when 'advance' then 'advance'
      when 'wait' then case when now()<(case when item.class_key in ('mapping_incomplete','calendar_missing') then coalesce(wait_since,now()) else item.opened_at end)+make_interval(mins=>wait_minutes) then 'wait' else 'exception' end
      else case when step_attempt<item.max_attempts then 'retry' else 'exception' end end;

    insert into pipeline.recovery_actions(rule_key,scope_key,action,result)
    values('brain_stall_observe',item.gap_id::text,item.action_kind,
      jsonb_build_object('gap_id',item.gap_id,'flag_id',item.flag_id,'position',item.position,'attempt',step_attempt,
        'actual_usd',0,'elapsed_ms',round(extract(epoch from clock_timestamp()-started)*1000)::bigint,
        'outcome',outcome,'observation',observation));
    update pipeline.brain_gap_progress set
      state=case when outcome in ('solved','exception') then outcome else 'queued' end,
      next_at=case when outcome='advance' then now() else now()+make_interval(mins=>retry_minutes) end,
      finished_at=case when outcome in ('solved','exception') then now() end
    where gap_id=item.gap_id;
    handled:=handled+1;
  end loop;
  return handled;
end $function$;

revoke all on function security.brain_governed_classes_v1(integer,text[]) from public,anon,authenticated,service_role;

create or replace function security.brain_governed_work_v1(p_limit integer) returns integer
language sql security definer set search_path='' as $fn$
 select security.brain_governed_classes_v1(p_limit,null)
$fn$;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,note)
select x.target,null,x.command,md5(x.command),r.schedule,r.rollup_group,r.priority+1,true,r.mode,r.expected_ms,x.note
 from (values
 ('calendar-gap-daily','select security.calendar_gap_sweep_v1()','mapping-build-daily','Open eligible providers missing an approved teaching calendar'),
 ('university-evidence-steps',$call$select security.brain_governed_classes_v1(security.pipeline_num_v1('brain.batch_size',20)::int,array['calendar_missing','mapping_incomplete'])$call$,
  'monitor-refresh','Advance due mapping and calendar steps between hourly observations')) x(target,command,cadence,note)
 join pipeline.rollup_targets r on r.target_code=x.cadence;
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
 values('calendar-gap-daily','Platform upkeep',23,'Check missing calendars','Open missing calendar gaps for the target teaching edition.',6,true,null),
 ('university-evidence-steps','Platform upkeep',24,'Process university evidence','Advance due mapping and calendar actions with native receipts.',6,true,null);
-- Register gaps only. Reader, capture and qualification work runs after commit through normal dispatch.
select security.calendar_gap_sweep_v1();
insert into pipeline.release_records(release,migration_version,functions)
select 's1719','20261213145200',jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure))) from unnest(array[
 'security.brain_governed_work_v1(integer)','security.brain_governed_classes_v1(integer,text[])','security.calendar_gap_sweep_v1()',
 'security.calendar_gap_decision_v1(uuid,int)','security.calendar_gap_periods_v1(text,jsonb,int)','security.calendar_gap_source_v1(uuid,int)',
 'security.calendar_gap_step_v1(bigint,text)','security.calendar_gap_open_v1(uuid,int)']) f;
-- Rollback fixtures exercise a calendar reader observation against its exact retained text.
do $cases$
declare q text:='Semester 1 starts on 22 February 2027'; p jsonb; r jsonb;
begin
 p:=jsonb_build_array(jsonb_build_object('period','Semester 1','date','2027-02-22','quote',q));
 r:=security.calendar_gap_periods_v1(q,p,2027);
 if r#>>'{periods,0,starts,0,date}' is distinct from '2027-02-22' then raise exception 'verbatim start refused %',r; end if;
 if security.calendar_gap_periods_v1(q,jsonb_set(p,'{0,date}','"2027-02-23"'),2027)->>'reason' is distinct from 'QUOTE_DATE_MISMATCH' then raise exception 'changed day accepted'; end if;
 if security.calendar_gap_periods_v1(replace(q,'starts','ends'),p,2027) ? 'periods' then raise exception 'invented start accepted'; end if;
 if security.calendar_gap_periods_v1(q,p||p,2027) ? 'periods' then raise exception 'conflicting period accepted'; end if;
 if security.calendar_gap_periods_v1(q,jsonb_set(p,'{0,campus}','"Overseas"'),2027) ? 'periods' then raise exception 'campus scope lost'; end if;
 if security.calendar_gap_periods_v1(q,p,2028) ? 'periods' then raise exception 'wrong edition accepted'; end if;
end $cases$;

-- An executor advances a retained source through the registered path without dispatching a paid reader.
do $cases$
declare j pipeline.calendar_gap_jobs; probe record; start_count int; 
begin
 if (select count(*) from pipeline.brain_playbook_steps where class_key='calendar_missing' and enabled)<>4 then raise exception 'four enabled calendar steps required'; end if;
 if security.brain_governed_classes_v1(1,array['fixture_no_such_class'])<>0 then raise exception 'class-scoped worker reached another playbook'; end if;
 if exists(select from pipeline.calendar_gap_jobs cj join pipeline.calendar_qualify_decisions d on d.provider_id=cj.provider_id and d.edition_year=cj.edition
   where security.calendar_gap_decision_v1(cj.provider_id,cj.edition) is not null) then raise exception 'opened an already approved edition'; end if;
 select cj.* into j from pipeline.calendar_gap_jobs cj where exists(select from security.calendar_gap_source_v1(cj.provider_id,cj.edition)) order by cj.gap_id limit 1;
 if j.gap_id is null then raise exception 'missing source-backed calendar fixture'; end if;

  update pipeline.brain_gap_progress set next_at=now()+interval '1 day' where class_key='calendar_missing' and gap_id<>j.gap_id;
  select count(*) into start_count from pipeline.recovery_actions where scope_key=j.gap_id::text;
  if security.brain_governed_classes_v1(1,array['calendar_missing'])<>1 then raise exception 'source step did not run'; end if;
  select action,result into probe from pipeline.recovery_actions where scope_key=j.gap_id::text order by id desc limit 1;
  if probe.action is distinct from 'calendar_official_source_lookup' or probe.result->>'outcome' is distinct from 'advance' then raise exception 'source did not advance %',probe; end if;
  if (select count(*) from pipeline.recovery_actions where scope_key=j.gap_id::text)<>start_count+1 then raise exception 'wrong action count'; end if;
end $cases$;
