-- CF-247 s1713, COORD-282/286. Provider-scoped discovery and receipt-based processing.
-- Replaces: nothing.
-- Retires: nothing.
insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values('pipeline','provider.small_scope','Small provider workflow scope','Country and eligible provider types for the small-provider queue. University types are always outside this workflow.',
 'text','{"country":"AU","excluded_types":["university","university_college"]}',null,null,'scope',3560,'Workflow','security.small_provider_eligible_v1','COORD-282 / D18');

create function security.small_provider_eligible_v1(p_provider uuid) returns boolean language sql stable set search_path='' as $fn$
 select exists(select from catalogue.providers p join ref.countries c on c.id=p.country_id
   left join ref.provider_types t on t.id=p.provider_type_id
   join pipeline.platform_toolset_settings s on s.toolset_key='pipeline' and s.key='provider.small_scope'
   where p.id=p_provider and c.iso_alpha2=s.value->>'country' and jsonb_typeof(s.value->'excluded_types')='array'
   and coalesce(t.code,'') not in ('university','university_college') and not ((s.value->'excluded_types') ? coalesce(t.code,''))
   and exists(select from catalogue.courses x where x.provider_id=p_provider and x.lifecycle_status='active'));
$fn$;
revoke all on function security.small_provider_eligible_v1(uuid) from public,anon,authenticated,service_role;

create table pipeline.small_provider_page_classes (
 class_key text primary key, fact_kind text, map_kind text, mapping_classes text[] not null,
 admission_rule text not null, module text references pipeline.module_registry(module)
);
comment on table pipeline.small_provider_page_classes is 'Stream B configuration connecting retained provider source classes to their registered field and admission rule.';
alter table pipeline.small_provider_page_classes enable row level security;
revoke all on pipeline.small_provider_page_classes from public,anon,authenticated,service_role;
insert into pipeline.small_provider_page_classes values
 ('fee_schedule','fee_schedule','fee_list',array['fee_schedule'],'D5/C17','fees'),
 ('intake_calendar','intake_calendar','calendar',array['academic_calendar','intake_calendar'],'Rule B','intakes'),
 ('english_policy','english_policy','english_policy',array['english','english_policy'],'C91','english'),
 ('entry_policy',null,'entry_policy',array['entry','entry_policy'],'C74/C91','entry');

create function security.small_provider_pages_v1(p_provider uuid)
returns table(class_key text,url text,evidence_id uuid,sha256 text,mime_type text,source text) language sql stable set search_path='' as $fn$
 with eligible as materialized (select p_provider id where security.small_provider_eligible_v1(p_provider)),
 latest as (
   select v.mapping from eligible p join pipeline.uni_adapter_mapping_versions v on v.provider_id=p.id
   where v.state<>'retired' order by v.version desc limit 1
 ), candidates as (
   select k.class_key,f.url,f.evidence_id,'provider_fact_source' source from eligible p join pipeline.provider_fact_sources f on f.provider_id=p.id
   join pipeline.small_provider_page_classes k on k.fact_kind=f.kind
   union all select 'entry_policy',e.url,e.evidence_id,'entry_matrix_source' from eligible p join pipeline.entry_matrix_sources e on e.provider_id=p.id
   union all select k.class_key,f.url,f.evidence_id,'owned_site_map' from eligible p join pipeline.university_fetch_plans f on f.provider_id=p.id
   join pipeline.small_provider_page_classes k on k.map_kind=f.kind where f.course_id is null
   union all select k.class_key,s->>'url',null::uuid,'adapter_source' from latest
   cross join lateral jsonb_array_elements(case when jsonb_typeof(mapping->'sources')='array' then mapping->'sources' else '[]' end) s
   join pipeline.small_provider_page_classes k on (s->>'class')=any(k.mapping_classes)
 ), owned as (
   select x.*,e.id retained,e.content_hash,e.mime_type,e.captured_at from candidates x
   left join pipeline.evidence_artifacts e on e.id=x.evidence_id and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
     and e.source_url=x.url and pipeline.evidence_provider_v1(e.entity_id,e.metadata,e.id)=p_provider
   where x.url ~ '^https://[A-Za-z0-9.-]+(/|$)' and security.provider_page_host_v1(p_provider,x.url)='own'
 )
 select distinct on (o.class_key,o.url) o.class_key,o.url,o.retained,o.content_hash,o.mime_type,o.source from owned o
 order by o.class_key,o.url,(o.retained is not null) desc,o.captured_at desc nulls last,o.source;
$fn$;
revoke all on function security.small_provider_pages_v1(uuid) from public,anon,authenticated,service_role;

create table pipeline.small_provider_work_items (
 run_id uuid not null references pipeline.university_runs(id),provider_id uuid not null references catalogue.providers(id),
 class_key text not null references pipeline.small_provider_page_classes(class_key),url text not null,
 evidence_id uuid references pipeline.evidence_artifacts(id),sha256 text,mime_type text,source text not null,
 recorded_at timestamptz not null default now(),primary key(run_id,class_key,url),
 check((evidence_id is null and sha256 is null) or (evidence_id is not null and sha256 ~ '^[0-9a-f]{64}$'))
);
comment on table pipeline.small_provider_work_items is 'Stream B records the provider, source class, URL and retained input for each workflow run. Only governed readers and admission services may consume this evidence.';
alter table pipeline.small_provider_work_items enable row level security;
revoke all on pipeline.small_provider_work_items from public,anon,authenticated,service_role;

create function security.small_provider_collect_v1(p_run uuid,p_kind text,p_config jsonb) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare r pipeline.university_runs; total int; retained int;
begin
 select * into strict r from pipeline.university_runs where id=p_run for update;
 if r.sandbox or r.template_key is distinct from 'provider.small' or p_kind<>'provider_pages' or not security.small_provider_eligible_v1(r.provider_id) then
   return jsonb_build_object('status','held','reason','PROVIDER_SMALL_OUT_OF_SCOPE','no_step',true); end if;
 insert into pipeline.small_provider_work_items(run_id,provider_id,class_key,url,evidence_id,sha256,mime_type,source)
 select r.id,r.provider_id,x.class_key,x.url,x.evidence_id,x.sha256,x.mime_type,x.source from security.small_provider_pages_v1(r.provider_id) x
 on conflict(run_id,class_key,url) do update set evidence_id=excluded.evidence_id,sha256=excluded.sha256,mime_type=excluded.mime_type,source=excluded.source
 where small_provider_work_items.evidence_id is null and excluded.evidence_id is not null;
 select count(*),count(evidence_id) into total,retained from pipeline.small_provider_work_items where run_id=r.id;
 return jsonb_build_object('status','done','n_in',total,'n_out',retained,'detail',jsonb_build_object('classified',total,'retained',retained,'provider',r.provider_id));
end $fn$;
revoke all on function security.small_provider_collect_v1(uuid,text,jsonb) from public,anon,authenticated,service_role;
insert into pipeline.workflow_engine_kinds(kind,step,handler,description) values
 ('provider_pages','plan','security.small_provider_collect_v1(uuid,text,jsonb)'::regprocedure,'Classify first-party small provider policy pages and bind retained evidence.');

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
 ('pipeline','provider.small_parallel','Concurrent small providers','Maximum concurrent providers across small-provider work.','number','8',1,100,'providers',3561,'Workflow','security.small_provider_start_v1','COORD-282'),
 ('pipeline','provider.small_revisit_days','Small-provider revisit interval','Minimum interval between completed workflows for the same provider.','number','7',1,365,'days',3562,'Workflow','security.small_provider_start_v1','COORD-282');

create table pipeline.small_provider_runs (
 run_id uuid primary key references pipeline.university_runs(id),provider_id uuid not null references catalogue.providers(id),
 courses_at_start integer not null check(courses_at_start>0), map_id uuid references pipeline.university_site_maps(id),
 started_at timestamptz not null default now(), unique(run_id,provider_id)
);
comment on table pipeline.small_provider_runs is 'Stream B provider work, ranked by active course count, with the governed site map ID retained across retries.';
alter table pipeline.small_provider_runs enable row level security;
revoke all on pipeline.small_provider_runs from public,anon,authenticated,service_role;

create function security.small_provider_start_v1() returns integer language plpgsql security definer set search_path='' as $fn$
declare t pipeline.workflow_templates; rec record; work uuid; capacity int; opened int:=0;
begin
 if not pg_try_advisory_xact_lock(hashtext('provider.small.start')) then return 0; end if;
 select * into t from pipeline.workflow_templates where template_key='provider.small' and state='active' order by version desc limit 1;
 if not found then return 0; end if;
 select greatest(0,security.pipeline_num_v1('provider.small_parallel',8)::int-count(*)::int) into capacity
   from pipeline.small_provider_runs s join pipeline.university_runs u on u.id=s.run_id
   where u.ended_at is null and u.state not in ('done','failed','refused') and u.next_at is not null;
 for rec in select c.provider_id,count(*)::int courses from catalogue.courses c
   where c.lifecycle_status='active' and security.small_provider_eligible_v1(c.provider_id)
   and not exists(select from pipeline.university_runs u where u.provider_id=c.provider_id and not u.sandbox
      and u.state not in ('done','failed','refused') and u.ended_at is null)
   and not exists(select from pipeline.small_provider_runs s where s.provider_id=c.provider_id
      and s.started_at>now()-make_interval(days=>ceil(security.pipeline_num_v1('provider.small_revisit_days',7))::int))
   group by c.provider_id order by count(*) desc,c.provider_id limit capacity loop
   insert into pipeline.university_runs(provider_id,trigger,reason,requested_by,template_key,template_version,scope_kind,scope_id,stage_seq,next_at,sandbox)
   values(rec.provider_id,'scheduled','COORD-282 provider scope',t.template_key,t.template_key,t.version,'source',rec.provider_id,1,now(),false) returning id into work;
   insert into pipeline.small_provider_runs(run_id,provider_id,courses_at_start) values(work,rec.provider_id,rec.courses);
   opened:=opened+1;
 end loop;
 return opened;
end $fn$;
revoke all on function security.small_provider_start_v1() from public,anon,authenticated,service_role;

create function security.small_provider_site_v1(p_run uuid,p_kind text,p_config jsonb) returns jsonb language plpgsql security definer set search_path='' as $fn$
declare r pipeline.university_runs; stream pipeline.small_provider_runs; site text; m pipeline.university_site_maps; ans jsonb;
begin
 select * into strict r from pipeline.university_runs where id=p_run for update;
 select * into stream from pipeline.small_provider_runs where run_id=p_run and provider_id=r.provider_id;
 if r.sandbox or r.template_key is distinct from 'provider.small' or stream.run_id is null or not security.small_provider_eligible_v1(r.provider_id) then
   return jsonb_build_object('status','held','reason','PROVIDER_SMALL_OUT_OF_SCOPE','no_step',true); end if;
 select nullif(btrim(website),'') into site from catalogue.providers where id=r.provider_id;
 if p_kind='small_provider_website' then
   if site is not null and security.provider_page_host_v1(r.provider_id,site)='own' then return jsonb_build_object('status','done','n_unchanged',1,'no_step',true); end if;
   if to_regprocedure('security.website_discover_stage_v1(uuid,text,jsonb)') is null then
     return jsonb_build_object('status','wait','reason','D67_WEBSITE_DISCOVERY_PENDING','no_step',true); end if;
   execute 'select security.website_discover_stage_v1($1,$2,$3)' using p_run,'website_discover'::text,p_config into ans;
   return ans;
 end if;
 if p_kind is distinct from 'small_provider_map' or site is null or security.provider_page_host_v1(r.provider_id,site) is distinct from 'own' then
   return jsonb_build_object('status','held','reason','OWNED_WEBSITE_REQUIRED','no_step',true); end if;
 if stream.map_id is null then
   -- Pass no university-run ID: this template consumes provider policies, not the university course-link plan gate.
   ans:=security.ondemand_site_map_v2(r.provider_id,security.site_host_v1(site),null,'Stream B owned provider map '||p_run,'claude_session',null);
   update pipeline.small_provider_runs set map_id=(ans->>'map_id')::uuid where run_id=p_run returning * into stream;
 end if;
 select * into m from pipeline.university_site_maps where id=stream.map_id and provider_id=r.provider_id;
 return jsonb_build_object('status',case m.state when 'done' then 'done' when 'starting' then 'wait' else 'held' end,
    'reason',case when m.state in ('done','starting') then m.state else coalesce(m.refused,'MAP_UNAVAILABLE') end,
    'detail',jsonb_build_object('map',m.id,'host',security.site_host_v1(site),'planned',m.planned,'credits',m.credits),'no_step',true);
end $fn$;
revoke all on function security.small_provider_site_v1(uuid,text,jsonb) from public,anon,authenticated,service_role;
insert into pipeline.workflow_engine_kinds(kind,step,handler,description) values
 ('small_provider_website','plan','security.small_provider_site_v1(uuid,text,jsonb)'::regprocedure,'Resolve an in-scope provider website through D67.'),
 ('small_provider_map','plan','security.small_provider_site_v1(uuid,text,jsonb)'::regprocedure,'Reuse or reserve the existing scoped provider site map.');
