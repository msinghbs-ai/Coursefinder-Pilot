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
