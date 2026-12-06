-- CF-247 s1689. D66. Reconcile adapter sources with budgeted remote watches and route archived changes.
-- Replaces: security.monitor_watchlist_plan_v1(), public.svc_monitor_event_v1(jsonb), public.svc_monitor_route_v1(bigint,jsonb,jsonb), security.workflow_stage_v1(uuid,text,jsonb), security.mdg_burst_start_v2(text,uuid,uuid[],text,timestamptz), security.ondemand_site_map_v2(uuid,text,text[],text,text,uuid).
-- Retires: the hand-built monitor target selection. Its registrations and delivery history are retained.
do $pre$
begin
  if md5(pg_get_functiondef('security.monitor_watchlist_plan_v1()'::regprocedure)) <> 'a4a0ded3ae4d83a3aa34bf3a47f4aa5d' or
     md5(pg_get_functiondef('public.svc_monitor_route_v1(bigint,jsonb,jsonb)'::regprocedure)) <> '23c3be3f2a7a6bbe1f1bb80692e0f0a9' then
    raise exception 's1689: monitor predecessor changed';
  end if;
end $pre$;

create table pipeline.monitor_routes (
  source_class text primary key, action text not null, module text, description text not null
);
insert into pipeline.monitor_routes(source_class,action,module,description) values
 ('fee_schedule','fee_schedule', 'fees','Preview and apply the registered fee schedule'),
 ('academic_calendar','intake_requalify','intakes','Re-read the registered calendar and requalify its intake dates'),
 ('course_directory','remap',null,'Map the university and plan newly discovered courses'),
 ('sitemap','remap',null,'Map the university and plan newly discovered courses'),
 ('course_page','changed_page',null,'Run the qualified modules on the changed course page'),
 ('entry','changed_page','entry','Run the entry module on the changed page'),
 ('english','changed_page','english','Run the English module on the changed policy'),
 ('scholarships','changed_page','scholarships','Run the scholarships module on the changed page');
comment on table pipeline.monitor_routes is 'D66 source classes and their governed workflow actions.';
alter table pipeline.monitor_routes enable row level security;
revoke all on pipeline.monitor_routes from public,anon,authenticated,service_role;

create table pipeline.monitor_control (
 singleton boolean primary key default true check(singleton),operator_paused boolean not null default false
);
comment on table pipeline.monitor_control is 'Manual pause state for all watches. Scheduled reconciliation honours an operator pause until registration resumes.';
alter table pipeline.monitor_control enable row level security;
revoke all on pipeline.monitor_control from public,anon,authenticated,service_role;
insert into pipeline.monitor_control default values;

-- A URL can be the source of multiple modules and editions. Watch once and route each declared use.
create view pipeline.monitor_adapter_sources as
with latest as (
 select distinct on (provider_id) provider_id,version,mapping from pipeline.uni_adapter_mapping_versions
 where state<>'retired' order by provider_id,version desc
)
select distinct v.provider_id,v.version,x.value->>'class' source_class,
 split_part(btrim(x.value->>'url'),'#',1) url,nullif(btrim(x.value->>'registration'),'') registration,
 case when x.value->>'fee_year' ~ '^[0-9]{4}$' then (x.value->>'fee_year')::int end fee_year
from latest v cross join lateral jsonb_array_elements(case when jsonb_typeof(v.mapping->'sources')='array' then v.mapping->'sources' else '[]' end) x
join pipeline.monitor_routes r on r.source_class=x.value->>'class'
where btrim(x.value->>'url') ~ '^https://[a-zA-Z0-9.-]+([/?#][^[:space:][:cntrl:]]*)?$'
 and position(chr(92) in x.value->>'url')=0 and security.provider_page_host_v1(v.provider_id,btrim(x.value->>'url'))='own';
revoke all on pipeline.monitor_adapter_sources from public,anon,authenticated,service_role;
update pipeline.component_register set status='retiring',replaced_by='pipeline.monitor_adapter_sources',
 retire_after=(now()+make_interval(days=>ceil(security.pipeline_num_v1('hygiene.retire_after_days',14))::int))::date,
 note='s1689 D66 replaces hand-selected course priorities with adapter sources.',updated_at=now()
 where kind='table' and name='pipeline.monitor_watch_courses';
insert into pipeline.component_register(kind,name,layer,area,purpose,status,introduced_in,note)
values('job','monitor-refresh','pipeline','Platform upkeep','Reconcile adapter watch subscriptions and flag missing deliveries','active','s1689','D66. Runs through rollup-scheduler.')
on conflict(kind,name) do nothing;


create table pipeline.monitor_subscriptions (
 provider_id uuid not null references catalogue.providers(id),target_type text not null check(target_type in ('search','scrape')),
 monitor_id text unique, applied_urls text[] not null default '{}', active boolean not null default false,
 applied_settings jsonb, requested_settings jsonb, request uuid, requested_urls text[], requested_active boolean, request_until timestamptz, error text, changed_at timestamptz not null default now(),
 primary key(provider_id,target_type)
);
comment on table pipeline.monitor_subscriptions is 'Desired changes, remote monitor identities, acknowledged URLs and reconciliation leases.';
alter table pipeline.monitor_subscriptions enable row level security;
revoke all on pipeline.monitor_subscriptions from public,anon,authenticated,service_role;
-- Existing Firecrawl targets keep their identity until the API acknowledges a replacement or a pause.
do $existing$
begin
 if exists(select from pipeline.monitor_watchlist where monitor_id is not null and status in ('registered','paused')
           group by provider_id,target_type having count(distinct monitor_id)>1) then raise exception 'Ambiguous existing remote monitor'; end if;
end $existing$;
insert into pipeline.monitor_subscriptions(provider_id,target_type,monitor_id,applied_urls,active)
select provider_id,target_type,max(monitor_id),coalesce(array_agg(distinct url order by url) filter(where url is not null),'{}'),bool_or(status='registered')
from pipeline.monitor_watchlist where monitor_id is not null and status in ('registered','paused') group by provider_id,target_type;

-- Conservative weekly upper bound for a UTC Firecrawl cron, including lists of hours and minutes.
create function security.monitor_checks_per_week_v1(expression text) returns int language plpgsql immutable set search_path='' as $fn$
declare f text[]:=regexp_split_to_array(btrim(expression),'[[:space:]]+'); days int;
begin
 if cardinality(f) is distinct from 5 or exists(select from unnest(f) v where length(v)>120 or
   v !~ '^([*]|[0-9]{1,2}(-[0-9]{1,2})?)(/[0-9]{1,2})?(,([*]|[0-9]{1,2}(-[0-9]{1,2})?)(/[0-9]{1,2})?)*$') then return null; end if;
 select count(distinct d%7) into days from unnest(security.platform_cron_field_values(f[5],0,7)) d;
 if f[3]<>'*' then days:=7; end if;
 return nullif(cardinality(security.platform_cron_field_values(f[1],0,59))*cardinality(security.platform_cron_field_values(f[2],0,23))*days,0);
exception when invalid_text_representation or numeric_value_out_of_range then return null;
end $fn$;
revoke all on function security.monitor_checks_per_week_v1(text) from public,anon,authenticated,service_role;

create view pipeline.monitor_desired_pages as
with urls as (select distinct provider_id,url from pipeline.monitor_adapter_sources),
 ranked as (select u.*,row_number() over(partition by provider_id order by url) rk from urls u),
 costs as (select security.monitor_setting_v1('monitor_credits_per_url',5)*security.monitor_checks_per_week_v1(security.toolset_setting('firecrawl','monitor_cron')#>>'{}') cost,
    security.monitor_setting_v1('monitor_weekly_credits',150) cap)
select r.*,c.cost, sum(c.cost) over(order by rk,provider_id,url)<=greatest(0,c.cap-security.monitor_week_credits_v1()) and c.cost is not null and not (select operator_paused from pipeline.monitor_control) as within_budget
from ranked r cross join costs c;
revoke all on pipeline.monitor_desired_pages from public,anon,authenticated,service_role;

create or replace function security.monitor_watchlist_plan_v1() returns jsonb language plpgsql security definer set search_path='' as $fn$
declare answer jsonb;
begin
 perform pg_advisory_xact_lock(hashtext('monitor subscriptions'));
 insert into pipeline.monitor_watch_providers(provider_id,sort,note)
 select distinct provider_id,0,'Adapter source registry' from pipeline.monitor_adapter_sources on conflict do nothing;
 insert into pipeline.monitor_subscriptions(provider_id,target_type)
 select distinct provider_id,'scrape' from pipeline.monitor_adapter_sources on conflict do nothing;
 insert into pipeline.monitor_watchlist(provider_id,target_type,url,rank,est_credits,status)
 select d.provider_id,'scrape',d.url,d.rk,coalesce(d.cost,0),case when not d.within_budget then 'held_budget'
   when s.active and d.url=any(s.applied_urls) then 'registered' else 'planned' end
 from pipeline.monitor_desired_pages d join pipeline.monitor_subscriptions s on s.provider_id=d.provider_id and s.target_type='scrape'
 on conflict(provider_id,target_type,coalesce(url,'')) do update set rank=excluded.rank,est_credits=excluded.est_credits,
  status=excluded.status,planned_at=now();
 update pipeline.monitor_watchlist w set status='retired',planned_at=now() where status<>'retired' and
  not exists(select from pipeline.monitor_desired_pages d where d.provider_id=w.provider_id and w.target_type='scrape' and w.url=d.url);
 select jsonb_build_object('planned',count(*) filter(where within_budget),'held_budget',count(*) filter(where not within_budget),
   'est_week_credits',coalesce(sum(cost) filter(where within_budget),0),'weekly_cap',security.monitor_setting_v1('monitor_weekly_credits',150)) into answer from pipeline.monitor_desired_pages;
 return answer;
end $fn$;

-- One remote mutation at a time. Shrink existing watches before expanding any watch. A timed-out create is
-- reconciled by remote identity before creating again. A stale acknowledgement cannot change another claim.
create function public.svc_monitor_reconcile_claim_v1() returns jsonb language plpgsql security definer set search_path='' as $fn$
declare x record; ticket uuid:=gen_random_uuid(); plan jsonb;
begin
 plan:=security.monitor_watchlist_plan_v1();
 if exists(select from pipeline.monitor_subscriptions where request_until>now()) then return jsonb_build_object('busy',true,'plan',plan); end if;
 with desired as (
   select s.*,jsonb_build_object('cron',security.toolset_setting('firecrawl','monitor_cron'),'retention_days',security.monitor_setting_v1('monitor_retention_days',30)) settings,
     array(select w.url from pipeline.monitor_watchlist w where w.provider_id=s.provider_id and w.target_type=s.target_type and w.status in ('registered','planned') order by w.url) urls
   from pipeline.monitor_subscriptions s
 ), instructions as (
   select d.*,case when active and not applied_urls <@ urls then array(select unnest(applied_urls) intersect select unnest(urls) order by 1) else urls end next_urls
   from desired d
 ) select i.*,p.display_name name into x from instructions i join catalogue.providers p on p.id=i.provider_id
    where request is not null or active is distinct from (cardinality(urls)>0) or (active and (applied_urls<>urls or applied_settings is distinct from settings))
    order by (active and (cardinality(urls)=0 or not applied_urls <@ urls)) desc,(request is not null) desc,changed_at,provider_id,target_type limit 1;
 if not found then return jsonb_build_object('done',true,'plan',plan); end if;
 -- A retry uses today's desired URLs and cap. Recover a lost remote identity before applying the current intent.
 update pipeline.monitor_subscriptions set request=ticket,requested_urls=x.next_urls,requested_settings=x.settings,requested_active=cardinality(x.next_urls)>0,
    request_until=now()+interval '2 minutes' where provider_id=x.provider_id and target_type=x.target_type; -- fixed: remote request lease
 return jsonb_build_object('ticket',ticket,'provider_id',x.provider_id,'name',x.name,'kind',x.target_type,'monitor_id',x.monitor_id,
   'urls',x.next_urls,'active',cardinality(x.next_urls)>0,'recover_create',x.request is not null and x.monitor_id is null,
   'cron',security.toolset_setting('firecrawl','monitor_cron'),'retention_days',security.monitor_setting_v1('monitor_retention_days',30),'plan',plan);
end $fn$;

create function public.svc_monitor_reconcile_ack_v1(p_ticket uuid,p_id text,p_error text,p_monthly_estimate int default null) returns jsonb language plpgsql security definer set search_path='' as $fn$
declare s pipeline.monitor_subscriptions;
begin
 perform pg_advisory_xact_lock(hashtext('monitor subscriptions'));
 select * into s from pipeline.monitor_subscriptions where request=p_ticket for update;
 if not found then return jsonb_build_object('stale',true); end if;
 if p_error is not null or nullif(p_id,'') is null or (s.monitor_id is not null and s.monitor_id<>p_id) then
   update pipeline.monitor_subscriptions set error=left(coalesce(p_error,'Remote identity missing or changed'),300) where request=p_ticket;
   return jsonb_build_object('held',true);
 end if;
 update pipeline.monitor_subscriptions set applied_urls=s.requested_urls,active=s.requested_active,applied_settings=s.requested_settings,monitor_id=p_id,
  request=null,requested_urls=null,requested_active=null,request_until=null,error=null,changed_at=now() where request=p_ticket;
 update pipeline.monitor_watchlist set monitor_id=p_id,registered_at=now(),est_month_credits=coalesce(p_monthly_estimate,est_month_credits),status='registered' where provider_id=s.provider_id and target_type=s.target_type and url=any(s.requested_urls);
 return jsonb_build_object('ok',true);
end $fn$;
revoke all on function public.svc_monitor_reconcile_claim_v1(),public.svc_monitor_reconcile_ack_v1(uuid,text,text,int) from public,anon,authenticated;
grant execute on function public.svc_monitor_reconcile_claim_v1(),public.svc_monitor_reconcile_ack_v1(uuid,text,text,int) to service_role;

create function public.svc_monitor_control_v1(p_pause boolean) returns jsonb language plpgsql security definer set search_path='' as $fn$
begin
 perform pg_advisory_xact_lock(hashtext('monitor subscriptions'));
 update pipeline.monitor_control set operator_paused=p_pause where singleton;
 return jsonb_build_object('monitor_ids',coalesce((select jsonb_agg(monitor_id) from pipeline.monitor_subscriptions where active and monitor_id is not null),'[]'::jsonb));
end $fn$;
create function public.svc_monitor_paused_v1(p_id text) returns void language plpgsql security definer set search_path='' as $fn$
begin
 perform pg_advisory_xact_lock(hashtext('monitor subscriptions'));
 update pipeline.monitor_subscriptions set active=false,applied_urls='{}',changed_at=now() where monitor_id=p_id;
 update pipeline.monitor_watchlist set status='paused' where monitor_id=p_id and status='registered';
end $fn$;
revoke all on function public.svc_monitor_control_v1(boolean),public.svc_monitor_paused_v1(text) from public,anon,authenticated;
grant execute on function public.svc_monitor_control_v1(boolean),public.svc_monitor_paused_v1(text) to service_role;

create table pipeline.monitor_refresh_runs (
 run_id uuid primary key references pipeline.university_runs(id),
 event_id bigint not null references pipeline.monitor_events(id), source_class text not null references pipeline.monitor_routes(source_class),
 url text not null, registration text not null default '', fee_year int, mapping_version int not null,
 action text not null, module text, archive_id uuid not null references pipeline.evidence_artifacts(id),
 stage_name text,stage_started_at timestamptz,capture_id uuid, fresh_evidence uuid, fee_request bigint, fee_mode text, preview_sha text, calendar_requested_at timestamptz,
 map_id uuid, jobs jsonb not null default '[]', read_result jsonb, admission jsonb,
 check (fee_year is null or fee_year between 1000 and 9999)
);
create unique index monitor_refresh_event_use on pipeline.monitor_refresh_runs(event_id,source_class,registration,coalesce(fee_year,0));
comment on table pipeline.monitor_refresh_runs is 'D66 event and source registration, captured evidence, jobs and receipts for one scoped university workflow.';
alter table pipeline.monitor_refresh_runs enable row level security;
revoke all on pipeline.monitor_refresh_runs from public,anon,authenticated,service_role;

create function security.monitor_attach_v1(ev pipeline.monitor_events,archive uuid) returns jsonb language plpgsql security definer set search_path='' as $fn$
declare x record; work uuid; runs jsonb:='[]'; build_id text;
begin
 select value#>>'{}' into build_id from pipeline.platform_toolset_settings where toolset_key='pipeline' and key='cycle.intended_reader_build';
 for x in select a.*,r.action,r.module from pipeline.monitor_adapter_sources a join pipeline.monitor_routes r using(source_class)
   where a.provider_id=ev.provider_id and a.url=split_part(ev.url,'#',1) order by a.source_class,a.registration,a.fee_year loop
   -- The locked event row serialises deliveries for a shared page and preserves every edition.
   select run_id into work from pipeline.monitor_refresh_runs t where t.event_id=ev.id and t.source_class=x.source_class
     and t.registration=coalesce(x.registration,'') and t.fee_year is not distinct from x.fee_year;
   if work is null then
     insert into pipeline.university_runs(provider_id,trigger,reason,build,requested_by)
       values(ev.provider_id,'changed_pages','Firecrawl monitor event '||ev.id,build_id,'monitor-refresh') returning id into work;
     insert into pipeline.monitor_refresh_runs(run_id,event_id,source_class,url,registration,fee_year,mapping_version,action,module,archive_id)
       values(work,ev.id,x.source_class,x.url,coalesce(x.registration,''),x.fee_year,x.version,x.action,x.module,archive);
     perform security.workflow_attach_v1(work,'university.standard','D66 evidenced change, event '||ev.id);
   end if;
   runs:=runs||to_jsonb(work);
 end loop;
 return jsonb_build_object('runs',runs,'evidence_id',archive,'outcome',case when jsonb_array_length(runs)>0 then 'workflow_attached' else 'source_removed' end);
end $fn$;
revoke all on function security.monitor_attach_v1(pipeline.monitor_events,uuid) from public,anon,authenticated,service_role;

-- Preserve the legacy Layer 4 route while its remote watches are being retired. Adapter-backed watches
-- use only the stored archive's identity and the declared source. Their untrusted snapshot is never an instruction.
do $integrate$
declare d text:=pg_get_functiondef('public.svc_monitor_route_v1(bigint,jsonb,jsonb)'::regprocedure);
 gate text:=$anchor$  if nullif(p_evidence->>'storage_path', '') is null$anchor$;
 route text:='  select array_agg(distinct x) into v_courses from (';
begin
 if strpos(d,gate)=0 or strpos(d,route)=0 then raise exception 's1689: monitor route anchor changed'; end if;
 d:=replace(d,gate,$guard$
  if e.evidence_id is not null then return jsonb_build_object('outcome',e.outcome,'evidence_id',e.evidence_id,'detail',e.outcome_detail); end if;
  if e.provider_id is null or e.event_type<>'monitor.page' or coalesce(e.page_status,'') not in ('changed','new') or
    not exists(select from pipeline.monitor_subscriptions s where s.provider_id=e.provider_id and s.monitor_id=e.monitor_id and s.active
     and (s.target_type='search' or split_part(e.url,'#',1)=any(s.applied_urls))) then
    update pipeline.monitor_events set outcome='held_monitor_identity',processed_at=now() where id=e.id;
    return jsonb_build_object('outcome','held_monitor_identity');
  end if;
  if nullif(p_evidence->>'storage_path','') is not null and p_evidence->>'storage_path' is distinct from
     'aer-artifacts/'||e.provider_id||'/monitor/'||(p_evidence->>'sha256')||'.json.gz' then
    raise exception 'Archived monitor object does not belong to this event provider'; end if;
$guard$||gate);
 d:=replace(d,route,$dispatch$
  if exists(select from pipeline.monitor_adapter_sources s where s.provider_id=e.provider_id and s.url=split_part(e.url,'#',1)) then
    v_n:=security.monitor_attach_v1(e,v_ev);
    update pipeline.monitor_events set outcome=v_n->>'outcome',outcome_detail=v_n,processed_at=now() where id=e.id;
    return v_n;
  elsif exists(select from pipeline.monitor_subscriptions s where s.provider_id=e.provider_id and s.monitor_id=e.monitor_id and s.applied_settings is not null) then
    update pipeline.monitor_events set outcome='source_removed',processed_at=now() where id=e.id;
    return jsonb_build_object('outcome','source_removed','evidence_id',v_ev);
  end if;
$dispatch$||route);
 d:=replace(d,'where m.course_id is not null and security.monitor_url_key_v1','where m.provider_id=e.provider_id and m.course_id is not null and security.monitor_url_key_v1');
 d:=replace(d,'where c.lifecycle_status = ''active'' and security.monitor_url_key_v1','where c.provider_id=e.provider_id and c.lifecycle_status = ''active'' and security.monitor_url_key_v1');
 execute d;
end $integrate$;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values('firecrawl','monitor_delivery_max_hours','Maximum time between monitor deliveries','Raise a hard flag when an active remote monitor passes this interval without a verified delivery.','number','192',1,744,'hours',9107,'Firecrawl Monitor','security.monitor_refresh_tick_v1','D66 monitor dead-man');
insert into pipeline.recovery_rules(rule_key,symptom,detect,action_kind,action,max_attempts,reason)
values('monitor_delivery_overdue','job_not_started','{"table":"pipeline.monitor_events","setting":"firecrawl.monitor_delivery_max_hours"}','raise_flag','{"flag_code":"monitor_delivery_overdue"}',1,'D66 no verified delivery from an active remote watch');
create function security.monitor_refresh_tick_v1() returns jsonb language plpgsql security definer set search_path='' as $fn$
declare n int:=0; dead interval:=make_interval(hours=>ceil(security.monitor_setting_v1('monitor_delivery_max_hours',192))::int);
  x record; plan jsonb; request_id bigint;
begin
 if not pg_try_advisory_xact_lock(hashtext('monitor refresh tick')) then return jsonb_build_object('busy',true); end if;
 plan:=security.monitor_watchlist_plan_v1();
 if exists(select from pipeline.recovery_rules where rule_key='monitor_delivery_overdue' and is_on) then
   for x in select s.provider_id,s.monitor_id,coalesce(max(e.received_at),s.changed_at) last_delivery
    from pipeline.monitor_subscriptions s left join pipeline.monitor_events e on e.monitor_id=s.monitor_id and e.provider_id=s.provider_id
     and e.event_type in ('monitor.page','monitor.check.completed')
    where s.active and s.monitor_id is not null group by s.provider_id,s.monitor_id,s.changed_at
    having coalesce(max(e.received_at),s.changed_at)<now()-dead loop
    if not exists(select from pipeline.recovery_actions where rule_key='monitor_delivery_overdue' and scope_key=x.monitor_id and at>=x.last_delivery) then
     perform security.flag_raise_v1('job',x.monitor_id,x.provider_id,'monitor','monitor_delivery_overdue','No verified delivery since '||x.last_delivery,
       'hard','monitor-refresh','auto',jsonb_build_object('last_delivery',x.last_delivery),null,null);
     insert into pipeline.recovery_actions(rule_key,scope_key,action,result) values('monitor_delivery_overdue',x.monitor_id,'raise_flag',jsonb_build_object('last_delivery',x.last_delivery));
     n:=n+1;
    end if;
   end loop;
 end if;
 if exists(select from pipeline.monitor_subscriptions s where (request is null or request_until<=now()) and
  (request is not null or (active and (target_type='search' or applied_settings is distinct from jsonb_build_object(
     'cron',security.toolset_setting('firecrawl','monitor_cron'),'retention_days',security.monitor_setting_v1('monitor_retention_days',30)))) or applied_urls is distinct from array(select w.url from pipeline.monitor_watchlist w
   where w.provider_id=s.provider_id and w.target_type=s.target_type and w.status in ('planned','registered') order by w.url))) then
   request_id:=pipeline.svc_pilot_submit_nonce('firecrawl-monitor-webhook','{"action":"reconcile"}');
 end if;
 return jsonb_build_object('plan',plan,'dead_man_flags',n,'registration_request',request_id);
end $fn$;
revoke all on function security.monitor_refresh_tick_v1() from public,anon,authenticated,service_role;
insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('monitor-refresh',null,'select security.monitor_refresh_tick_v1()',md5('select security.monitor_refresh_tick_v1()'),'*/5 * * * *','A',4,true,'live',30000,interval '1 hour','Reconcile adapter watches with Firecrawl and detect silent monitors.');
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('monitor-refresh','Platform upkeep',25,'Refresh adapter monitor watches','Reconcile budgeted watches and flag silent monitors. Archived change events use the workflow dispatcher.',6,false,null);

create function security.monitor_fee_stage_v1(t pipeline.monitor_refresh_runs,provider uuid,step text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare reg pipeline.fee_schedule_registrations; mode text; req bigint; response net._http_response; answer jsonb; sha text;
begin
 select x.* into reg from pipeline.fee_schedule_registrations x
 where (t.registration='' or x.schedule_key=t.registration) and x.url=t.url and x.state='active' and not x.capture_only
   and (t.fee_year is null or t.fee_year=x.fee_year) and x.provider_cricos=security.zoho_v2_provider_cricos_v1(provider)
   and (select count(*) from pipeline.fee_schedule_registrations y where y.url=x.url and y.provider_cricos=x.provider_cricos and y.state='active'
      and (t.registration='' or y.schedule_key=t.registration) and (t.fee_year is null or t.fee_year=y.fee_year) and not y.capture_only)=1;
 if reg.schedule_key is null then return jsonb_build_object('status','held','reason','Missing or ambiguous active fee registration for this source and edition'); end if;
 if step='read' then mode:='dry_run'; elsif step='admit' then mode:='apply';
 elsif step='validate' then
   if t.admission#>>'{applied,evidence_id}' is null or not exists(select from pipeline.evidence_artifacts a where a.id=(t.admission#>>'{applied,evidence_id}')::uuid
    and a.content_hash=t.preview_sha and a.storage_path is not null) then return jsonb_build_object('status','held','reason','Missing stored fee apply receipt'); end if;
   return jsonb_build_object('status','done','detail',t.admission->'applied');
 else return jsonb_build_object('status','done','detail',jsonb_build_object('schedule',reg.schedule_key,'operation',step)); end if;
 if mode='apply' and coalesce(t.preview_sha,'') !~ '^[0-9a-f]{64}$' then return jsonb_build_object('status','held','reason','No accepted fee preview'); end if;
 if t.fee_mode is distinct from mode then
   req:=pipeline.svc_pilot_submit_nonce('fee-schedule-etl',jsonb_strip_nulls(jsonb_build_object('mode',mode,'schedule',reg.schedule_key,
     'provider_id',provider,'expected_sha256',case when mode='apply' then t.preview_sha end)));
   update pipeline.monitor_refresh_runs set fee_mode=mode,fee_request=req where run_id=t.run_id;
   return jsonb_build_object('status','wait','reason','Registered schedule '||mode||' requested');
 end if;
 select * into response from net._http_response where id=t.fee_request;
 if response.id is null then return jsonb_build_object('status','wait','reason','Waiting for the registered schedule reader'); end if;
 if response.status_code is distinct from 200 or response.timed_out or response.error_msg is not null then
   return jsonb_build_object('status','held','reason','Registered schedule reader failed','detail',jsonb_build_object('request',t.fee_request,'http',response.status_code)); end if;
 answer:=response.content::jsonb; sha:=answer->>'sha256';
 if answer->'ok' is distinct from 'true'::jsonb or answer->>'mode' is distinct from mode or answer->>'schedule' is distinct from reg.schedule_key
   or coalesce(sha,'') !~ '^[0-9a-f]{64}$' or coalesce((answer->>'parsedRows')::int,0)=0 or coalesce((answer->>'rejectedRows')::int,0)>0
   or (mode='dry_run' and coalesce((answer->>'held')::boolean,false)) or (mode='apply' and sha<>t.preview_sha) then
   return jsonb_build_object('status','held','reason','Unverified fee schedule response or rejected rows'); end if;
 if mode='dry_run' then update pipeline.monitor_refresh_runs set preview_sha=sha,read_result=jsonb_build_object('preview',answer->'preview','schedule',reg.schedule_key,'sha256',sha) where run_id=t.run_id;
 else
   update pipeline.monitor_refresh_runs set admission=jsonb_build_object('applied',answer->'applied','schedule',reg.schedule_key,'sha256',sha) where run_id=t.run_id;
   if coalesce((answer#>>'{applied,skipped}')::int,0)>0 then return jsonb_build_object('status','held','reason','Fee writer held one or more rows','detail',answer->'applied'); end if;
 end if;
 return jsonb_build_object('status','done','detail',jsonb_build_object('mode',mode,'schedule',reg.schedule_key,'sha256',sha,'parsed',answer->'parsedRows'));
end $fn$;
revoke all on function security.monitor_fee_stage_v1(pipeline.monitor_refresh_runs,uuid,text) from public,anon,authenticated,service_role;

alter table pipeline.monitor_refresh_runs add column calendar_request bigint references pipeline.calendar_refresh_requests(id);
create function security.monitor_calendar_stage_v1(t pipeline.monitor_refresh_runs,provider uuid,step text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare f pipeline.provider_fact_sources; cost numeric; booked numeric; answer jsonb; reader text; request_id bigint;
begin
 select x.* into f from pipeline.provider_fact_sources x where x.provider_id=provider and x.url=t.url and x.kind='intake_calendar'
  and (t.registration='' or x.id::text=t.registration) and (select count(*) from pipeline.provider_fact_sources y where y.provider_id=provider and y.url=t.url
    and y.kind=x.kind and (t.registration='' or y.id::text=t.registration))=1;
 if f.id is null or f.decision is not null or f.decided_by is not null then return jsonb_build_object('status','held','reason','Missing or ambiguous registered academic calendar'); end if;
 if step='fetch' then
  if t.calendar_requested_at is null then
   perform pg_advisory_xact_lock(hashtext('cf247.calendar_refresh'));
   if exists(select from pipeline.calendar_refresh_requests where status='requested' and fact_source_id=f.id)
     or f.status='reading' then return jsonb_build_object('status','wait','reason','Calendar capture already running'); end if;
   cost:=greatest(security.pipeline_num_v1('central.calendar_refresh_credits_per_read',5),(select coalesce(max(credits_used),0) from pipeline.firecrawl_calls where url=t.url));
   select coalesce(sum(greatest(credit_estimate,coalesce(credits_used,0))),0) into booked from pipeline.calendar_refresh_requests;
   select reader_version into reader from pipeline.calendar_reread_state where fact_source_id=f.id and reader_version is not null;
   if reader is null then return jsonb_build_object('status','held','reason','Calendar has no registered reader version'); end if;
   if booked+cost>security.pipeline_num_v1('central.calendar_refresh_credit_budget',40) then return jsonb_build_object('status','held','reason','Calendar refresh credit budget'); end if;
   insert into pipeline.calendar_refresh_requests(fact_source_id,provider_id,url,reader_version,reason,old_evidence_id,old_content_hash,old_read_at,credit_estimate)
    values(f.id,provider,t.url,reader,'Firecrawl change event '||t.event_id,f.evidence_id,f.content_hash,f.read_at,cost) returning id into request_id;
   update pipeline.monitor_refresh_runs set calendar_requested_at=now(),calendar_request=request_id where run_id=t.run_id;
   update pipeline.provider_fact_sources set status='found',attempts=0,updated_at=now() where id=f.id;
   return jsonb_build_object('status','wait','reason','Registered calendar queued');
  end if;
  if f.status in ('failed','error') then return jsonb_build_object('status','held','reason','Calendar capture failed'); end if;
  if f.evidence_id is null or f.read_at is null or f.read_at<t.calendar_requested_at or not exists(
    select from pipeline.evidence_artifacts a where a.id=f.evidence_id and a.content_hash=f.content_hash and a.storage_path is not null) then
    return jsonb_build_object('status','wait','reason','Waiting for fresh registered calendar evidence'); end if;
  update pipeline.monitor_refresh_runs set fresh_evidence=f.evidence_id where run_id=t.run_id;
 elsif step='read' then
  if not exists(select from pipeline.provider_policy_proposals p where p.fact_source_id=f.id and p.kind='intake_calendar' and p.status='approved' and p.content_hash=f.content_hash)
    then return jsonb_build_object('status','held','reason','Fresh calendar edition has no approved intake dates'); end if;
  answer:=security.intake_rule_b_qualify_one_v1(provider);
  update pipeline.monitor_refresh_runs set read_result=answer where run_id=t.run_id;
  if answer->>'status' not in ('listed','qualified') then return jsonb_build_object('status','held','reason','Intake requalification held','detail',answer); end if;
 end if;
 return jsonb_build_object('status','done','detail',jsonb_build_object('registration',f.id,'evidence',f.evidence_id,'qualification',answer));
end $fn$;
revoke all on function security.monitor_calendar_stage_v1(pipeline.monitor_refresh_runs,uuid,text) from public,anon,authenticated,service_role;

alter table pipeline.monitor_refresh_runs add column bound_courses uuid[];
create function security.monitor_course_cycle_v1(t pipeline.monitor_refresh_runs,r pipeline.university_runs) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare art pipeline.evidence_artifacts; owned uuid[]; old_scope text:=current_setting('studysearch.monitor_run',true); answer jsonb; cycle_id uuid; country uuid;
begin
 select * into strict art from pipeline.evidence_artifacts where id=t.fresh_evidence;
 select array_agg(distinct c.id order by c.id) into owned from pipeline.coverage_course_pages b join catalogue.courses c on c.id=b.course_id
  join pipeline.evidence_artifacts e on e.id=b.evidence_id where c.provider_id=r.provider_id and c.lifecycle_status='active' and b.status='bound'
   and e.source_url=t.url and e.content_hash=art.content_hash and e.storage_path is not null;
 if owned is null then return jsonb_build_object('status','held','reason','Changed bytes have no current course binding'); end if;
 if coalesce(r.build,'') !~ '^[0-9a-f]{12}$' then return jsonb_build_object('status','held','reason','Confirmed build required'); end if;
 if exists(select from pipeline.mdg_cycles y where r.provider_id=any(y.provider_ids) and y.state<>'ended') then
   return jsonb_build_object('status','wait','reason','Another controller cycle holds this university'); end if;
 select country_id into country from catalogue.providers where id=r.provider_id;
 update pipeline.monitor_refresh_runs set bound_courses=owned where run_id=t.run_id;
 -- Scope only this transaction and restore the caller's context even when validation refuses the cycle.
 perform set_config('studysearch.monitor_run',t.run_id::text,true);
 begin
  answer:=security.mdg_cycle_start_v1(array[r.provider_id],'Changed page event '||t.event_id,'fields-v1@'||r.build,country);
  cycle_id:=(answer->>'cycle')::uuid;
  if cycle_id is null or coalesce((answer->>'pages')::int,0)=0 or not exists(select from pipeline.reader_job_manifests m where m.job_id in
      (select value::uuid from jsonb_array_elements_text(answer->'jobs'))) or exists(
    select from jsonb_array_elements_text(answer->'jobs') j left join pipeline.reader_job_manifests m on m.job_id=j.value::uuid
    where m.job_id is null or jsonb_array_length(m.items)=0 or exists(
     select from jsonb_array_elements(m.items) i left join pipeline.evidence_artifacts e on e.id=(i->>'evidence_id')::uuid
     where e.source_url is distinct from t.url or e.content_hash is distinct from art.content_hash or i->>'sha256' is distinct from art.content_hash
       or not exists(select from pipeline.coverage_course_pages b where b.evidence_id=e.id and b.status='bound' and b.course_id=any(owned))
       or exists(select from pipeline.coverage_course_pages b where b.evidence_id=e.id and b.status='bound' and b.course_id<>all(owned)))) then
   raise exception using errcode='P0661',message='No complete reader job confined to the changed bytes and course bindings';
  end if;
  update pipeline.mdg_cycles set requested_by='workflow:'||r.id where id=cycle_id;
  update pipeline.monitor_refresh_runs set jobs=answer->'jobs',read_result=answer where run_id=r.id;
 exception when sqlstate 'P0661' then
  perform set_config('studysearch.monitor_run',coalesce(old_scope,''),true);
  return jsonb_build_object('status','held','reason',sqlerrm);
 end;
 perform set_config('studysearch.monitor_run',coalesce(old_scope,''),true);
 return jsonb_build_object('status','done','state',jsonb_build_object('cycle',cycle_id),'detail',answer);
end $fn$;
revoke all on function security.monitor_course_cycle_v1(pipeline.monitor_refresh_runs,pipeline.university_runs) from public,anon,authenticated,service_role;

create function security.monitor_scoped_stage_v1(r pipeline.university_runs,step text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare t pipeline.monitor_refresh_runs; a jsonb; s text; ev uuid; route text; mapping jsonb; v int; paths text[]; ck jsonb; cy pipeline.mdg_cycles;
begin
 select * into strict t from pipeline.monitor_refresh_runs where run_id=r.id;
 if t.stage_name is distinct from step then
   update pipeline.monitor_refresh_runs set stage_name=step,stage_started_at=now() where run_id=r.id;
 elsif exists(select from pipeline.workflow_stages w where w.template_key=r.template_key and w.version=r.template_version and w.seq=r.stage_seq
    and t.stage_started_at+w.max_age<now()) then return jsonb_build_object('status','held','reason','Monitor stage exceeded its time limit'); end if;
 if not exists(select from pipeline.monitor_adapter_sources x where x.provider_id=r.provider_id and x.url=t.url and x.source_class=t.source_class
  and coalesce(x.registration,'')=t.registration and x.fee_year is not distinct from t.fee_year) then return jsonb_build_object('status','held','reason','Adapter withdrew this monitor source'); end if;
 if t.action='fee_schedule' then return security.monitor_fee_stage_v1(t,r.provider_id,step); end if;
 if t.action='intake_requalify' then return security.monitor_calendar_stage_v1(t,r.provider_id,step); end if;
 if t.action='remap' then
  if step='plan' then
   if t.map_id is null then
    select array(select value from jsonb_array_elements_text(case when jsonb_typeof(mapping_version.mapping#>'{discovery,include_paths}')='array'
      then mapping_version.mapping#>'{discovery,include_paths}' else '[]' end) where value ~ '^/[A-Za-z0-9/_.-]*$')
     into paths from pipeline.uni_adapter_mapping_versions mapping_version where provider_id=r.provider_id and version=t.mapping_version;
    a:=security.ondemand_site_map_v2(r.provider_id,substring(t.url from '^https://([^/?#]+)'),paths,'D66 event '||t.event_id,'claude_session',r.id);
    update pipeline.monitor_refresh_runs set map_id=(a->>'map_id')::uuid where run_id=r.id;
    return jsonb_build_object('status',case when a->>'state' in ('refused','failed') then 'held' else 'wait' end,'reason',coalesce(a->>'refused','Site map requested'),'detail',a);
   end if;
   select state into s from pipeline.university_site_maps where id=t.map_id;
   if s='starting' then return jsonb_build_object('status','wait','reason','Site map in progress'); end if;
   if s is distinct from 'done' then return jsonb_build_object('status','held','reason','Changed source site map failed'); end if;
   a:=security.university_run_plan_gate_v1(r.id);
   return jsonb_build_object('status',case when a->>'passed'='true' then 'done' else 'held' end,'reason','Changed directory plan gate','detail',a);
  end if;
  return jsonb_build_object('status','done','detail',jsonb_build_object('map_id',t.map_id,'action','remap and plan'));
 end if;
 if t.action<>'changed_page' then return jsonb_build_object('status','held','reason','Unrecognised monitor route'); end if;
 if step='plan' then return jsonb_build_object('status','done','n_out',1,'detail',jsonb_build_object('page',t.url,'archive',t.archive_id)); end if;
 if step='fetch' then
  if t.capture_id is null then
   a:=security.ondemand_page_capture_v2(r.provider_id,t.url,'D66 changed page '||t.event_id,'claude_session','direct_first',null);
   update pipeline.monitor_refresh_runs set capture_id=(a->>'crawl_id')::uuid where run_id=r.id;
   return jsonb_build_object('status',case when a->>'state'='refused' then 'held' else 'wait' end,'reason',coalesce(a->>'refused','Capturing the changed page'),'detail',a);
  end if;
  select state into s from pipeline.ondemand_crawls where id=t.capture_id and provider_id=r.provider_id and page_url=t.url;
  if s in ('starting','running') then return jsonb_build_object('status','wait','reason','Capturing the changed page'); end if;
  select e.id into ev from pipeline.ondemand_crawl_pages p join pipeline.evidence_artifacts e on e.id=p.evidence_id and e.content_hash=p.sha256
   where p.crawl_id=t.capture_id and e.storage_path is not null and e.source_url=t.url and pipeline.evidence_provider_v1(e.entity_id,e.metadata,e.id)=r.provider_id
     and e.content_hash ~ '^[0-9a-f]{64}$' order by p.stored_at desc limit 1;
  if ev is null then return jsonb_build_object('status','held','reason','Changed page has no owned checksummed capture'); end if;
  update pipeline.monitor_refresh_runs set fresh_evidence=ev where run_id=r.id;
  return jsonb_build_object('status','done','n_out',1,'detail',jsonb_build_object('evidence',ev));
 end if;
 if step='read' then
  if t.module is null then return security.monitor_course_cycle_v1(t,r); end if;
  select m.version,m.mapping into v,mapping from pipeline.mapping_module_state x join pipeline.uni_adapter_mapping_versions m on m.provider_id=x.provider_id and m.version=x.active_version
    where x.provider_id=r.provider_id and x.module=t.module;
  if v is null then return jsonb_build_object('status','held','reason','Changed module has no active D56 mapping'); end if;
  if t.fresh_evidence is null then return jsonb_build_object('status','held','reason','Missing changed-page capture'); end if;
  if jsonb_array_length(t.jobs)=0 then
   -- Preserve the entire archived source as untrusted input. The text reader accepts no instructions from the page.
   route:='page_text_v1';
   a:=public.svc_ondemand_submit_v1(r.provider_id,route,array[t.fresh_evidence],'monitor-refresh',mapping,null,'D66 changed '||t.module||' source '||t.event_id,'page-text-v1@'||r.build);
   if coalesce(jsonb_array_length(a->'jobs'),0)=0 then return jsonb_build_object('status','held','reason','No changed-page reader job'); end if;
   update pipeline.monitor_refresh_runs set jobs=a->'jobs' where run_id=r.id;
   return jsonb_build_object('status','wait','reason','Fenced changed-page read submitted','detail',a);
  end if;
  if exists(select from pipeline.reader_jobs j where j.id in(select value::uuid from jsonb_array_elements_text(t.jobs)) and j.state in ('open','running')) then
   return jsonb_build_object('status','wait','reason','Changed-page reader is running'); end if;
  if not exists(select from pipeline.reader_job_item_results j join pipeline.reader_job_items i using(job_id,evidence_id,route) join pipeline.evidence_artifacts e on e.id=j.evidence_id
    join pipeline.reader_job_manifests m on m.job_id=j.job_id where j.job_id in(select value::uuid from jsonb_array_elements_text(t.jobs)) and j.evidence_id=t.fresh_evidence
      and j.stored_by_job=j.job_id and j.outcome='new' and j.route='page_text_v1' and j.reader_build=r.build and j.status='ok' and j.evidence_sha256=e.content_hash and i.fenced
      and exists(select from jsonb_array_elements(m.mappings) mp where mp->>'provider_id'=r.provider_id::text and mp->>'mapping_version'=v::text
        and mp->>'mapping_sha256'=encode(sha256(convert_to(mapping::text,'UTF8')),'hex'))) then
   return jsonb_build_object('status','held','reason','No fenced read on the current mapping and changed bytes'); end if;
  return jsonb_build_object('status','done','n_out',1,'detail',jsonb_build_object('jobs',t.jobs,'version',v));
 end if;
 if t.module is not null then return jsonb_build_object('status','held','reason','No released D57 writer for this module','detail',jsonb_build_object('module',t.module,'evidence',t.fresh_evidence)); end if;
 select * into cy from pipeline.mdg_cycles where id=(r.stage_state->>'cycle')::uuid and requested_by='workflow:'||r.id;
 if cy.id is null or cy.state='held' then return jsonb_build_object('status','held','reason','Scoped MDG cycle missing or held','detail',cy.report->'stop'); end if;
 if step='admit' then
  if exists(select from pipeline.reader_job_items i join pipeline.coverage_course_pages b on b.evidence_id=i.evidence_id and b.status='bound'
      where i.job_id in(select value::uuid from jsonb_array_elements_text(t.jobs)) and b.course_id<>all(t.bound_courses)) then
   return jsonb_build_object('status','held','reason','Course scope changed after capture'); end if;
  if cy.state='reading' then a:=security.mdg_cycle_admit_v1(cy.id);
  elsif cy.state='admitted' then a:=security.mdg_cycle_step_v1(cy.id); end if;
  select state into s from pipeline.mdg_cycles where id=cy.id;
  return jsonb_build_object('status',case s when 'ended' then 'done' when 'held' then 'held' else 'wait' end,'reason','Scoped D57 admission','detail',a);
 elsif step='validate' then
  a:=security.mdg_cycle_c23_readback_v1(cy.id);
  if cy.report#>'{c23,passed}' is distinct from 'true'::jsonb then return jsonb_build_object('status','held','reason','Scoped cycle C23 failed','detail',a); end if;
 elsif step='publish' then a:=security.mdg_cycle_revision_recheck_v1(cy.id); end if;
 return jsonb_build_object('status','done','detail',a);
end $fn$;
revoke all on function security.monitor_scoped_stage_v1(pipeline.university_runs,text) from public,anon,authenticated,service_role;

do $integrate$
declare d text; anchor text;
begin
 d:=pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure);
 anchor:='  if r.template_key = ''module.canary'' then';
 if md5(d)<>'562c8875475f2af880a7bddb33492891' or strpos(d,anchor)=0 then raise exception 's1689: workflow stage predecessor'; end if;
 execute replace(d,anchor,$add$
  if p_kind<>'report' and r.trigger='changed_pages' and exists(select from pipeline.monitor_refresh_runs where run_id=r.id) then
   return security.monitor_scoped_stage_v1(r,p_kind);
  end if;
$add$||anchor);
 d:=pg_get_functiondef('security.mdg_burst_start_v2(text,uuid,uuid[],text,timestamptz)'::regprocedure);
 anchor:='where e.entity_type = ''course'' and c.provider_id = any (p_providers)';
 if md5(d)<>'85ef9b61adf66430c422c83e97e9feb1' or strpos(d,anchor)=0 then raise exception 's1689: burst predecessor'; end if;
 execute replace(d,anchor,anchor||$add$
     and (nullif(current_setting('studysearch.monitor_run',true),'') is null or exists(
       select from pipeline.monitor_refresh_runs t join pipeline.university_runs r on r.id=t.run_id
       where t.run_id::text=current_setting('studysearch.monitor_run',true) and r.provider_id=c.provider_id and c.id=any(t.bound_courses)))
$add$);
 d:=pg_get_functiondef('security.ondemand_site_map_v2(uuid,text,text[],text,text,uuid)'::regprocedure);
 anchor:='and m.started_at > now() - make_interval(days =>';
 if md5(d)<>'c19128cc6e691f35371e99684a218ab2' or strpos(d,anchor)=0 then raise exception 's1689: site-map predecessor'; end if;
 execute replace(d,anchor,$add$and not exists(select from pipeline.monitor_refresh_runs t join pipeline.monitor_events e on e.id=t.event_id
      where t.run_id=p_run and t.action='remap' and m.started_at<e.received_at)
     $add$||anchor);
 d:=pg_get_functiondef('public.svc_monitor_event_v1(jsonb)'::regprocedure);
 anchor:='  if v_type = ''monitor.check.completed'' then';
 if md5(d)<>'f162084a3fbc4702f79babb3381cd684' or strpos(d,anchor)=0 then raise exception 's1689: monitor delivery predecessor'; end if;
 d:=replace(d,anchor,$add$
  if nullif(p->>'webhook_id','') is null or not exists(select from pipeline.monitor_subscriptions s where s.monitor_id=p->>'monitor_id' and s.provider_id=v_prov and s.active) then
    return jsonb_build_object('ignored','Unrecognised monitor or delivery identity');
  end if;
$add$||anchor);
 anchor:='  if v_id is null then return jsonb_build_object(''duplicate'', true); end if;';
 if strpos(d,anchor)=0 then raise exception 's1689: duplicate delivery predecessor'; end if;
 execute replace(d,anchor,$add$
  if v_id is null then
    select e.id into v_id from pipeline.monitor_events e where e.webhook_id=p->>'webhook_id' and e.event_type=v_type and e.url=p->>'url'
     and e.provider_id=v_prov and e.monitor_id=p->>'monitor_id' and e.check_id=p->>'check_id' and e.event_type='monitor.page'
     and e.page_status in ('changed','new') and e.evidence_id is null and e.outcome in ('received','held_no_evidence');
    if v_id is not null then return jsonb_build_object('id',v_id,'provider_id',v_prov,'route',true,'archive_retry',true); end if;
    return jsonb_build_object('duplicate',true);
  end if;
$add$);
end $integrate$;

insert into pipeline.release_records(release,migration_version,functions)
select 's1689','20261213121000',jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure))) from unnest(array[
 'security.monitor_watchlist_plan_v1()','public.svc_monitor_event_v1(jsonb)','public.svc_monitor_route_v1(bigint,jsonb,jsonb)',
 'public.svc_monitor_reconcile_claim_v1()','public.svc_monitor_reconcile_ack_v1(uuid,text,text,int)','security.monitor_refresh_tick_v1()',
 'public.svc_monitor_control_v1(boolean)','public.svc_monitor_paused_v1(text)','security.monitor_checks_per_week_v1(text)','security.monitor_attach_v1(pipeline.monitor_events,uuid)','security.monitor_scoped_stage_v1(pipeline.university_runs,text)',
 'security.monitor_fee_stage_v1(pipeline.monitor_refresh_runs,uuid,text)','security.monitor_calendar_stage_v1(pipeline.monitor_refresh_runs,uuid,text)',
 'security.monitor_course_cycle_v1(pipeline.monitor_refresh_runs,pipeline.university_runs)','security.workflow_stage_v1(uuid,text,jsonb)',
 'security.mdg_burst_start_v2(text,uuid,uuid[],text,timestamptz)','security.ondemand_site_map_v2(uuid,text,text[],text,text,uuid)']) f;
