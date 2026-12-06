-- CF-247 s1710, D67. Resolve crawl transport addresses from provider sources.
-- Replaces: security.ondemand_crawl_start_v1(uuid,text,text).
-- Retires: deriving a transport address from a course-matching regular expression.
do $pre$ begin
 if md5(pg_get_functiondef('security.ondemand_crawl_start_v1(uuid,text,text)'::regprocedure)) is distinct from '0aa07e11ef14027b3f8330daa458639f'
 then raise exception 'D67 crawl predecessor changed'; end if;
end $pre$;

create function security.provider_crawl_root_v1(p_provider uuid) returns text language sql stable security definer set search_path='' as $fn$
 with latest as (
   select mapping from pipeline.uni_adapter_mapping_versions where provider_id=p_provider and state<>'retired'
   order by version desc limit 1
 ), candidates as (
   select case s->>'class' when 'course_directory' then 1 else 2 end priority,ord,
     split_part(btrim(s->>'url'),'#',1) url from latest
   cross join lateral jsonb_array_elements(case when jsonb_typeof(mapping->'sources')='array' then mapping->'sources' else '[]' end)
     with ordinality source(s,ord) where s->>'class' in ('course_directory','website')
   union all select 3,0,split_part(btrim(website),'#',1) from catalogue.providers where id=p_provider
 )
 select url from candidates where url ~ '^https://[a-zA-Z0-9.-]+([/?][^[:space:][:cntrl:]]*)?$'
   and position(chr(92) in url)=0 and security.provider_page_host_v1(p_provider,url)='own'
 order by priority,ord limit 1;
$fn$;
revoke all on function security.provider_crawl_root_v1(uuid) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION security.ondemand_crawl_start_v1(p_provider uuid, p_reason text, p_via text DEFAULT 'claude_session'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v pipeline.uni_adapter_mapping_versions%rowtype; v_id uuid := gen_random_uuid(); v_n int; v_limit int; v_paths text[]; v_req jsonb; v_res jsonb; v_root text; v_why text;
        v_open_via text := case when p_via in ('claude_session', 'admin_screen', 'fi', 'aer', 'desc', 's1') then p_via else 'claude_session' end;  -- D24: the request table allows these two
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select * into v from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.state in ('qualified', 'active') order by x.version desc limit 1;
  v_root := security.provider_crawl_root_v1(p_provider);
  if v.provider_id is null and v_root is not null then
    return security.ondemand_discovery_crawl_v1(p_provider, v_root, '{}'::text[], p_reason, p_via);
  end if;
  select count(*) into v_n from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active';
  v_limit := case when v_n = 0 then security.pipeline_num_v1('ondemand.crawl_first_pages', 200)::int
                  else ceil(v_n * security.pipeline_num_v1('ondemand.crawl_limit_factor', 1.3))::int end;
  -- Firecrawl starts at the declared source URL. The mapping can narrow the path only.
  if jsonb_typeof(v.mapping#>'{discovery,include_paths}')='array' then
    v_paths:=array(select distinct path from jsonb_array_elements_text(v.mapping#>'{discovery,include_paths}') path
      where path ~ '^/[A-Za-z0-9/_.-]*$' order by path);
  end if;
  if coalesce(cardinality(v_paths),0)=0 then
    v_paths:=array[coalesce(substring(substring(regexp_replace(v.mapping->>'url_pattern','^\^?https?://','')
      from '^[^/]*(/[A-Za-z0-9_/-]*)') from '^(.*/)'),'/')];
  end if;
  v_why := case when security.pipeline_num_v1('ondemand.crawl_on', 0) < 1 then 'HELD:CRAWL_OFF'
                when v.provider_id is null then 'no qualified mapping'
                when v_root is null then 'no owned crawl source'
                when v_limit < 1 then 'no active courses' end;
  if v_why is null then
    v_req := security.on_demand_open_v1(v_open_via, btrim(p_reason), array[p_provider], jsonb_build_object('credit_cap', v_limit, 'crawl', v_id), null, array['firecrawl']);
    v_res := security.spend_reserve_v1('ondemand-crawl:' || v_id::text, v_limit, 'ondemand_crawl', p_provider, v_root, (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text);
    if not coalesce((v_res->>'reserved')::boolean, false) then v_why := 'spend ' || coalesce(v_res->>'refusal', 'refused'); perform security.on_demand_close_v1((v_req->>'id')::uuid); end if;
  end if;
  insert into pipeline.ondemand_crawls (id, provider_id, mapping_version, request_id, reservation_key, include_paths, page_limit, state, refused, reason, requested_via, finished_at)
  values (v_id, p_provider, coalesce(v.version, 0), (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text, v_paths, greatest(v_limit, 1),
          case when v_why is null then 'starting' else 'refused' end, v_why, btrim(p_reason), coalesce(p_via, 'claude_session'), case when v_why is not null then now() end);
  if v_why is not null then return jsonb_build_object('crawl_id', v_id, 'state', 'refused', 'refused', v_why); end if;
  perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', 'start', 'crawl_id', v_id, 'provider_id', p_provider, 'url', v_root, 'include_paths', to_jsonb(v_paths), 'limit', v_limit));
  return jsonb_build_object('crawl_id', v_id, 'state', 'starting', 'url', v_root, 'include_paths', to_jsonb(v_paths), 'limit', v_limit, 'reserved', v_limit);
end $function$;

-- The worker records provenance before the engine chooses a host. An attempt is an idempotency key for one discovery pass.
create table pipeline.website_discovery_attempts (
 id uuid primary key default gen_random_uuid(), provider_id uuid not null references catalogue.providers(id),
 run_id uuid unique references pipeline.university_runs(id), started_at timestamptz not null default now(),
 state text not null default 'collecting' check(state in ('collecting','accepted','exhausted','superseded')),
 finished_at timestamptz, rule_version int not null,
 registry_ticket uuid, registry_due timestamptz, registry_done_at timestamptz,
 registry_dispatches int not null default 0,
 decision jsonb, unique(id,provider_id)
);
create unique index website_one_collecting_per_provider on pipeline.website_discovery_attempts(provider_id) where state='collecting';
alter table pipeline.website_discovery_attempts enable row level security;
revoke all on pipeline.website_discovery_attempts from public,anon,authenticated,service_role;

create table pipeline.website_discovery_signals (
 attempt_id uuid not null references pipeline.website_discovery_attempts(id),
 host text not null check(host=lower(host) and host ~ '^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$'),
 signal text not null check(signal in ('printed_identifier','register_host','course_proof','name','contact','country_suffix','https_redirect','directory','candidate')),
 -- For register evidence, authority is the register of origin. Mirrors and different URLs from one publisher share the same authority.
 authority text not null check(btrim(authority)<>''), evidence_id uuid not null references pipeline.evidence_artifacts(id),
 detail jsonb not null, seen_at timestamptz not null default now(),
 primary key(attempt_id,host,signal,authority,evidence_id)
);
alter table pipeline.website_discovery_signals enable row level security;
revoke all on pipeline.website_discovery_signals from public,anon,authenticated,service_role;

-- A negative directory check is a veto. Each independent signal kind contributes at most once per host.
create function security.website_signal_decision_v1(p_attempt uuid,p_weights jsonb,p_threshold numeric) returns jsonb
language sql stable set search_path='' as $fn$
 with signals as (
   select s.host,s.signal,least(count(distinct s.authority),count(distinct s.evidence_id)) as authorities
   from pipeline.website_discovery_signals s where s.attempt_id=p_attempt group by s.host,s.signal
 ), scored as (
   select host,
     array_agg(signal order by signal) filter(where signal in ('printed_identifier','course_proof') or (signal='register_host' and authorities>=2)) hard,
     coalesce(sum(case when signal in ('name','contact','country_suffix','https_redirect') then greatest(0,(p_weights->>signal)::numeric) end),0) score,
     bool_or(signal='directory') directory
   from signals group by host
 ), ranked as (
   select sc.*, (select least(count(distinct s.authority),count(distinct s.evidence_id)) from pipeline.website_discovery_signals s where s.attempt_id=p_attempt and s.host=sc.host
       and s.signal in ('name','contact','country_suffix','https_redirect','register_host')) sources
   from scored sc where not sc.directory
 ), candidates as (
   select *,coalesce(cardinality(hard),0)>0 is_hard from ranked
 ), admissible as (
   select * from candidates where is_hard or (p_threshold>0 and score>=p_threshold and sources>=2)
 ), preferred as (
   select a.* from admissible a where a.is_hard or not exists(select from admissible where is_hard)
 )
 select case when count(*)=1 then jsonb_build_object('outcome','accept','host',min(host),'signals',(jsonb_agg(to_jsonb(p))->0))
   when count(*)>1 then jsonb_build_object('outcome','collect_more','reason','conflicting_hosts','hosts',jsonb_agg(host order by host))
   else jsonb_build_object('outcome','collect_more','reason','insufficient_evidence') end from preferred p;
$fn$;
revoke all on function security.website_signal_decision_v1(uuid,jsonb,numeric) from public,anon,authenticated,service_role;

-- Preserve primary registry responses, including searches with no candidate. A retry snapshots the same bytes once.
create table pipeline.website_registry_reads (
 attempt_id uuid not null references pipeline.website_discovery_attempts(id),
 authority text not null check(authority in ('ror','wikidata')), request_url text not null,
 sha256 text not null check(sha256 ~ '^[0-9a-f]{64}$'), evidence_id uuid not null references pipeline.evidence_artifacts(id),
 captured_at timestamptz not null default now(), primary key(attempt_id,request_url,sha256)
);
alter table pipeline.website_registry_reads enable row level security;
revoke all on pipeline.website_registry_reads from public,anon,authenticated,service_role;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
 ('pipeline','website.registry_response_bytes','Maximum registry response size','Hold oversized website registry responses before retaining or parsing them.','number','4194304',1024,16777216,'bytes',9108,'Website discovery','coverage-sweep','D67 bounded official register evidence'),
 ('pipeline','website.max_candidates','Maximum website candidates','Maximum candidates considered in a registry or search pass.','number','5',1,50,'candidates',9109,'Website discovery','coverage-sweep','D67 bounded candidate set'),
 ('pipeline','website.registry_timeout_ms','Registry request timeout','Time allowed for an official registry JSON request.','number','15000',1000,60000,'ms',9109,'Website discovery','coverage-sweep','D67 bounded official register evidence');
-- National-register field mappings are configuration shared by all countries.
create table pipeline.website_register_sources (
 scheme text primary key, archive_name text not null, code_column text not null, website_column text not null
);
alter table pipeline.website_register_sources enable row level security;
revoke all on pipeline.website_register_sources from public,anon,authenticated,service_role;
insert into pipeline.website_register_sources values('cricos','CRICOS Institutions.csv','CRICOS Provider Code','Website');

create function security.website_register_files_v1(p_provider uuid) returns jsonb language sql stable set search_path='' as $fn$
 select coalesce(jsonb_agg(jsonb_build_object('scheme',m.scheme,'code',r.registration_code,
   'code_column',m.code_column,'website_column',m.website_column,'id',e.id,'path',e.storage_path,'sha',e.content_hash)
   order by m.scheme,r.registration_code),'[]')
 from catalogue.provider_registrations r join pipeline.website_register_sources m on m.scheme=r.registration_scheme
 cross join lateral (select f.id,f.storage_path,f.content_hash from pipeline.evidence_artifacts f where f.source_id=r.source_id
   and f.evidence_type='regulatory_snapshot' and f.mime_type='text/csv' and f.metadata->>'archive_name'=m.archive_name
   and f.storage_path is not null and f.content_hash ~ '^[0-9a-f]{64}$' order by f.captured_at desc nulls last,f.id limit 1) e
 where r.provider_id=p_provider and r.registration_code is not null and coalesce(r.status,'active')='active'
   and (r.valid_to is null or r.valid_to>=current_date);
$fn$;
revoke all on function security.website_register_files_v1(uuid) from public,anon,authenticated,service_role;

create function public.svc_website_register_host_v1(p_attempt uuid,p_ticket uuid,p_evidence uuid,p_scheme text,p_code text,p_url text)
returns boolean language plpgsql security definer set search_path='' as $fn$
declare a pipeline.website_discovery_attempts; h text;
begin
 select * into strict a from pipeline.website_discovery_attempts where id=p_attempt and state='collecting' and registry_ticket=p_ticket and registry_due>now() for update;
 if not exists(select from jsonb_array_elements(security.website_register_files_v1(a.provider_id)) f
   where f->>'id'=p_evidence::text and f->>'scheme'=p_scheme and f->>'code'=p_code) then raise exception 'Register proof is outside this provider'; end if;
 if p_url is null or p_url !~ '^https://[A-Za-z0-9.-]+(/|$)' or security.third_party_host_v1(p_url) then return false; end if;
 h:=security.site_host_v1(p_url);
 insert into pipeline.website_discovery_signals(attempt_id,host,signal,authority,evidence_id,detail)
 values(a.id,h,'register_host','register:'||p_scheme,p_evidence,jsonb_build_object('code',p_code,'scheme',p_scheme,'url',p_url)) on conflict do nothing;
 return true;
end $fn$;
revoke all on function public.svc_website_register_host_v1(uuid,uuid,uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.svc_website_register_host_v1(uuid,uuid,uuid,text,text,text) to service_role;

create function public.svc_website_registry_input_v1(p_attempt uuid,p_ticket uuid) returns jsonb language sql stable security definer set search_path='' as $fn$
 select jsonb_build_object('provider_id',p.id,'name',p.canonical_name,'country',c.iso_alpha2,
   'register_files',security.website_register_files_v1(p.id),'max_candidates',security.pipeline_num_v1('website.max_candidates',5),'max_bytes',security.pipeline_num_v1('website.registry_response_bytes',4194304),'timeout_ms',security.pipeline_num_v1('website.registry_timeout_ms',15000))
 from pipeline.website_discovery_attempts a join catalogue.providers p on p.id=a.provider_id
 join ref.countries c on c.id=p.country_id where a.id=p_attempt and a.state='collecting' and a.registry_ticket=p_ticket and a.registry_due>now() and nullif(btrim(p.website),'') is null;
$fn$;
revoke all on function public.svc_website_registry_input_v1(uuid,uuid) from public,anon,authenticated;
grant execute on function public.svc_website_registry_input_v1(uuid,uuid) to service_role;

create function public.svc_website_registry_evidence_v1(p_attempt uuid,p_ticket uuid,p_authority text,p_url text,p_sha text,p_bytes int,p_candidates jsonb)
returns uuid language plpgsql security definer set search_path='' as $fn$
declare a pipeline.website_discovery_attempts; stored uuid; path text; candidate jsonb; host text;
begin
 select * into strict a from pipeline.website_discovery_attempts where id=p_attempt and state='collecting' and registry_ticket=p_ticket and registry_due>now() for update;
 if p_authority is null or p_url is null or not((p_authority='ror' and p_url ~ '^https://api[.]ror[.]org/v2/organizations[?]affiliation=')
     or (p_authority='wikidata' and (p_url ~ '^https://www[.]wikidata[.]org/wiki/Special:EntityData/Q[1-9][0-9]*[.]json$' or (p_url ~ '^https://www[.]wikidata[.]org/w/api[.]php[?]action=wbsearchentities&' and p_candidates='[]'::jsonb))))
     or p_sha is null or p_sha !~ '^[0-9a-f]{64}$' or coalesce(p_bytes,0) not between 1 and security.pipeline_num_v1('website.registry_response_bytes',4194304) or jsonb_typeof(p_candidates) is distinct from 'array' then
   raise exception 'Invalid D67 registry capture'; end if;
 path:='layer2/website-discovery/'||a.provider_id||'/'||p_sha||'.json';
 if not exists(select from storage.objects o where o.bucket_id='evidence' and o.name=path and (o.metadata->>'size')::bigint=p_bytes) then
   raise exception 'Registry response is not in the evidence store'; end if;
 select evidence_id into stored from pipeline.website_registry_reads where attempt_id=p_attempt and request_url=p_url and sha256=p_sha;
 if stored is null then
   insert into pipeline.evidence_artifacts(evidence_type,entity_id,source_url,storage_path,content_hash,mime_type,captured_at,metadata)
   values('source_snapshot',a.provider_id,p_url,path,p_sha,'application/json',now(),jsonb_build_object('kind','website_registry','authority',p_authority,'attempt',p_attempt)) returning id into stored;
   insert into pipeline.website_registry_reads(attempt_id,authority,request_url,sha256,evidence_id) values(p_attempt,p_authority,p_url,p_sha,stored);
 end if;
 for candidate in select value from jsonb_array_elements(p_candidates) loop
   if candidate->>'authority' is distinct from p_authority then raise exception 'Registry authority mismatch'; end if;
   host:=lower(substring(candidate->>'url' from '^https://([A-Za-z0-9.-]+)(?:/|$)'));
   if host is null then raise exception 'Invalid registry website'; end if;
   insert into pipeline.website_discovery_signals(attempt_id,host,signal,authority,evidence_id,detail)
   values(p_attempt,regexp_replace(host,'^www[.]',''),case when candidate->>'signal'='candidate' then 'candidate' else 'register_host' end,p_authority,stored,candidate) on conflict do nothing;
 end loop;
 return stored;
end $fn$;
revoke all on function public.svc_website_registry_evidence_v1(uuid,uuid,text,text,text,int,jsonb) from public,anon,authenticated;
grant execute on function public.svc_website_registry_evidence_v1(uuid,uuid,text,text,text,int,jsonb) to service_role;

create function public.svc_website_registry_complete_v1(p_attempt uuid,p_ticket uuid) returns boolean
language plpgsql security definer set search_path='' as $fn$
begin
 update pipeline.website_discovery_attempts a set registry_done_at=now(),registry_ticket=null,registry_due=null
 where a.id=p_attempt and a.registry_ticket=p_ticket and a.registry_due>now() and a.state='collecting'
   and exists(select from pipeline.website_registry_reads r where r.attempt_id=a.id and r.authority='ror');
 return found;
end $fn$;
revoke all on function public.svc_website_registry_complete_v1(uuid,uuid) from public,anon,authenticated;
grant execute on function public.svc_website_registry_complete_v1(uuid,uuid) to service_role;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
select 'pipeline','website.'||key,label,help,'number',to_jsonb(initial),0,100,'points',9110+ord,'Website discovery','security.website_discover_stage_v1','D67 versioned signal weights'
from (values (1,'accept_score','Website acceptance score','Minimum combined score for corroborated independent sources.',6),
 (2,'name_weight','Provider name','Score for an organisation name match on its own site.',3),
 (3,'contact_weight','Matching official contact','Score for matching official address, phone or email.',3),
 (4,'suffix_weight','Country or academic suffix','Score for a matching country or academic suffix.',1),
 (5,'redirect_weight','HTTPS redirect','Score for an HTTPS redirect on the same registrable domain.',1)) s(ord,key,label,help,initial);
create table pipeline.website_rule_versions (
 version int generated always as identity primary key, weights jsonb not null, threshold numeric not null,
 recorded_at timestamptz not null default now(),unique(weights,threshold)
);
alter table pipeline.website_rule_versions enable row level security;
revoke all on pipeline.website_rule_versions from public,anon,authenticated,service_role;

-- D67 reuses the existing site_check worker in check-only mode. Its requesting UUID is the discovery attempt.
create table pipeline.website_candidate_checks (
 attempt_id uuid not null references pipeline.website_discovery_attempts(id), host text not null,
 check_id uuid not null unique references pipeline.provider_website_checks(id), evidence_id uuid references pipeline.evidence_artifacts(id),
 primary key(attempt_id,host)
);
alter table pipeline.website_candidate_checks enable row level security;
revoke all on pipeline.website_candidate_checks from public,anon,authenticated,service_role;

create function public.svc_website_check_context_v1(p_checks uuid[]) returns jsonb language sql stable security definer set search_path='' as $fn$
 select coalesce(jsonb_object_agg(c.check_id,jsonb_build_object('attempt',a.id,'provider',a.provider_id,'host',c.host,'active',a.state='collecting',
   'city',p.primary_city,'postcode',p.postcode,'max_bytes',security.pipeline_num_v1('website.registry_response_bytes',4194304),
   'registers',(select coalesce(jsonb_agg(jsonb_build_array(r.registration_scheme,r.registration_code)),'[]') from catalogue.provider_registrations r
     where r.provider_id=p.id and r.registration_code is not null and coalesce(r.status,'active')='active'
       and (r.valid_to is null or r.valid_to>=current_date)),
   'stored',(select jsonb_build_object('path',e.storage_path,'sha',e.content_hash,'url',e.source_url)
     from pipeline.evidence_artifacts e where e.entity_id=p.id and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
       and e.mime_type='text/html' and e.source_url in ('https://'||c.host||'/','https://www.'||c.host||'/','https://'||c.host,'https://www.'||c.host)
     order by e.captured_at desc nulls last limit 1)
 )),'{}') from pipeline.website_candidate_checks c join pipeline.website_discovery_attempts a on a.id=c.attempt_id
 join catalogue.providers p on p.id=a.provider_id where c.check_id=any(p_checks);
$fn$;
revoke all on function public.svc_website_check_context_v1(uuid[]) from public,anon,authenticated;
grant execute on function public.svc_website_check_context_v1(uuid[]) to service_role;

create function public.svc_website_check_capture_v1(p_check uuid,p_url text,p_sha text,p_bytes int,p_proof jsonb)
returns uuid language plpgsql security definer set search_path='' as $fn$
declare c pipeline.website_candidate_checks; a pipeline.website_discovery_attempts; stored uuid; path text; kind text;
begin
 select * into strict c from pipeline.website_candidate_checks where check_id=p_check for update;
 select * into strict a from pipeline.website_discovery_attempts where id=c.attempt_id and state='collecting' for update;
 if c.evidence_id is not null then return c.evidence_id; end if;
 if p_url is null or security.site_host_v1(p_url) is distinct from c.host or p_url !~ '^https://' or coalesce(p_sha,'') !~ '^[0-9a-f]{64}$'
   or coalesce(p_bytes,0) not between 1 and security.pipeline_num_v1('website.registry_response_bytes',4194304)
   or jsonb_typeof(p_proof) is distinct from 'object' then raise exception 'Invalid candidate check receipt'; end if;
 path:='layer2/website-discovery/'||a.provider_id||'/'||p_sha||'.html';
 if not exists(select from storage.objects o where o.bucket_id='evidence' and o.name=path and (o.metadata->>'size')::bigint=p_bytes) then raise exception 'Missing candidate evidence'; end if;
 insert into pipeline.evidence_artifacts(evidence_type,entity_id,source_url,storage_path,content_hash,mime_type,captured_at,metadata)
 values('source_snapshot',a.provider_id,p_url,path,p_sha,'text/html',now(),jsonb_build_object('kind','website_check','check',p_check,'attempt',a.id)) returning id into stored;
 update pipeline.website_candidate_checks set evidence_id=stored where check_id=p_check;
 foreach kind in array array['printed_identifier','name','contact','country_suffix','https_redirect','directory'] loop
   if p_proof->kind='true'::jsonb then
     insert into pipeline.website_discovery_signals(attempt_id,host,signal,authority,evidence_id,detail)
     values(a.id,c.host,kind,'site:'||c.host,stored,p_proof) on conflict do nothing;
   end if;
 end loop;
 return stored;
end $fn$;
revoke all on function public.svc_website_check_capture_v1(uuid,text,text,int,jsonb) from public,anon,authenticated;
grant execute on function public.svc_website_check_capture_v1(uuid,text,text,int,jsonb) to service_role;

create function security.website_queue_checks_v1(p_attempt uuid) returns int language plpgsql security definer set search_path='' as $fn$
declare a pipeline.website_discovery_attempts; h text; ck uuid; n int:=0; maximum int:=ceil(security.pipeline_num_v1('website.max_candidates',5))::int;
begin
 select * into strict a from pipeline.website_discovery_attempts where id=p_attempt and state='collecting' for update;
 for h in select s.host from pipeline.website_discovery_signals s where s.attempt_id=p_attempt
   and not security.third_party_host_v1('https://'||s.host||'/')
   and not exists(select from pipeline.website_candidate_checks c where c.attempt_id=p_attempt and c.host=s.host)
   group by s.host order by count(distinct s.authority) desc,s.host
   limit greatest(0,maximum-(select count(*)::int from pipeline.website_candidate_checks where attempt_id=p_attempt)) loop
   insert into pipeline.provider_website_checks(provider_id,url,action,requested_by,reason) values(a.provider_id,'https://'||h||'/','check',a.id,'D67 website discovery attempt '||a.id) returning id into ck;
   insert into pipeline.website_candidate_checks(attempt_id,host,check_id) values(a.id,h,ck);
   n:=n+1;
 end loop;
 if n>0 then perform security.provider_website_check_kick_v1(); end if;
 return n;
end $fn$;
revoke all on function security.website_queue_checks_v1(uuid) from public,anon,authenticated,service_role;

-- Consume exact course identities already read and retained by the governed reader.
create function security.website_course_signals_v1(p_attempt uuid) returns void language sql security definer set search_path='' as $fn$
 insert into pipeline.website_discovery_signals(attempt_id,host,signal,authority,evidence_id,detail)
 select a.id,security.site_host_v1(e.source_url),'course_proof','course_reader',e.id,
   jsonb_build_object('course',p.course_id,'basis',p.identity_basis,'url',e.source_url)
 from pipeline.website_discovery_attempts a
 join pipeline.coverage_course_pages p on p.provider_id=a.provider_id
 join catalogue.courses c on c.id=p.course_id and c.provider_id=a.provider_id and c.lifecycle_status='active'
 join pipeline.evidence_artifacts e on e.id=p.evidence_id and e.entity_id=p.course_id
 where a.id=p_attempt and a.state='collecting' and p.read_status='read'
   and p.identity_basis in ('cricos_code','nzqa_code','exact_title')
   and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' and e.source_url=p.url
   and e.source_url ~ '^https://[a-zA-Z0-9.-]+/' and not security.third_party_host_v1(e.source_url)
 on conflict do nothing;
$fn$;
revoke all on function security.website_course_signals_v1(uuid) from public,anon,authenticated,service_role;

-- A unique leading course path can be proposed from matched courses. A tie is left unresolved.
create function security.website_directory_proposal_v1(p_attempt uuid,p_host text) returns jsonb language sql stable set search_path='' as $fn$
 with paths as (
   select detail->>'course' course,substring(split_part(split_part(detail->>'url','?',1),'#',1)
     from '^https://[^/]+(/[A-Za-z0-9_-]+/)') prefix from pipeline.website_discovery_signals
   where attempt_id=p_attempt and host=p_host and signal='course_proof'
 ), counts as (
   select prefix,count(distinct course) courses from paths where prefix is not null group by prefix
 ), winners as (
   select * from counts where courses=(select max(courses) from counts)
 )
 select case when count(*)=1 then jsonb_build_object('class','course_directory','url','https://'||p_host||min(prefix),
   'url_pattern','^https://'||replace(p_host,'.','[.]')||min(prefix),'matched_courses',max(courses)) end from winners;
$fn$;
revoke all on function security.website_directory_proposal_v1(uuid,text) from public,anon,authenticated,service_role;

-- The private dispatcher alone may adopt. Re-check every prerequisite under the provider and attempt locks.
create function security.website_accept_v1(p_attempt uuid) returns boolean language plpgsql security definer set search_path='' as $fn$
declare a pipeline.website_discovery_attempts; rule pipeline.website_rule_versions; v_decision jsonb; proof jsonb; url text;
  previous text; base pipeline.uni_adapter_mapping_versions; mapping jsonb; sources jsonb; draft jsonb;
begin
 select * into strict a from pipeline.website_discovery_attempts where id=p_attempt for update;
 if a.state='accepted' then return true; end if;
 if a.state<>'collecting' or a.registry_done_at is null then return false; end if;
 if exists(select from pipeline.website_candidate_checks c join pipeline.provider_website_checks p on p.id=c.check_id
   where c.attempt_id=a.id and p.state<>'done') then return false; end if;
 select * into strict rule from pipeline.website_rule_versions where version=a.rule_version;
 v_decision:=security.website_signal_decision_v1(a.id,rule.weights,rule.threshold);
 if v_decision->>'outcome' is distinct from 'accept' then return false; end if;
 select jsonb_agg(jsonb_build_object('signal',s.signal,'authority',s.authority,'evidence',s.evidence_id) order by s.signal,s.authority,s.evidence_id)
 into proof from pipeline.website_discovery_signals s where s.attempt_id=a.id and s.host=v_decision->>'host';
 select 'https://'||c.host||'/' into url from pipeline.website_candidate_checks c join pipeline.provider_website_checks p on p.id=c.check_id
 where c.attempt_id=a.id and c.host=v_decision->>'host' and p.state='done' and p.action='check' and c.evidence_id is not null;
 if url is null then return false; end if;
 perform pg_advisory_xact_lock(hashtext('uni_mapping:'||a.provider_id::text));
 select website into strict previous from catalogue.providers where id=a.provider_id for update;
 if nullif(btrim(previous),'') is not null then return false; end if;
 select * into base from pipeline.uni_adapter_mapping_versions where provider_id=a.provider_id and state<>'retired' order by version desc limit 1;
 mapping:=coalesce(base.mapping,'{}');
 sources:=coalesce(mapping->'sources','[]');
 if jsonb_typeof(mapping) is distinct from 'object' or jsonb_typeof(sources) is distinct from 'array' then return false; end if;
 if not security.provider_website_adopt_v1(a.provider_id,url) then return false; end if;
 if not exists(select from jsonb_array_elements(sources) x where x->>'class'='website' and x->>'url'=url) then
   sources:=sources||jsonb_build_array(jsonb_build_object('class','website','url',url));
 end if;
 draft:=security.uni_adapter_mapping_save_v1(a.provider_id,jsonb_set(mapping,'{sources}',sources),'draft','{}',
   'D67 engine-validated website source','website-discovery:'||a.id);
 update pipeline.website_discovery_attempts set state='accepted',finished_at=now(),decision=v_decision||jsonb_build_object(
   'previous_website',previous,'website',url,'prior_mapping_version',base.version,'draft',draft->'version','rule_version',a.rule_version,'evidence',proof,
   'course_directory_proposal',security.website_directory_proposal_v1(a.id,v_decision->>'host'))
 where id=a.id;
 return true;
end $fn$;
revoke all on function security.website_accept_v1(uuid) from public,anon,authenticated,service_role;

-- workflow_advance_v1 pins template versions, handles retries and only calls registered private handlers.
create function security.website_discover_stage_v1(p_run uuid,p_kind text,p_config jsonb) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare r pipeline.university_runs; a pipeline.website_discovery_attempts; rule_weights jsonb; cutoff numeric; v int; ticket uuid;
begin
 select * into strict r from pipeline.university_runs where id=p_run;
 if r.sandbox or p_kind<>'website_discover' then return jsonb_build_object('status','held','reason','Wrong website discovery scope','no_step',true); end if;
 perform pg_advisory_xact_lock(hashtextextended('website_discover:'||r.provider_id,0));
 if exists(select from catalogue.providers where id=r.provider_id and nullif(btrim(website),'') is not null) then
   update pipeline.website_discovery_attempts set state='superseded',finished_at=now(),registry_ticket=null where provider_id=r.provider_id and state='collecting';
   return jsonb_build_object('status','done','n_unchanged',1,'no_step',true); end if;
 select * into a from pipeline.website_discovery_attempts where run_id=p_run or (provider_id=r.provider_id and state='collecting')
 order by (run_id=p_run) desc nulls last limit 1 for update;
 if a.id is null then
   rule_weights:=jsonb_build_object('name',security.pipeline_num_v1('website.name_weight',3),'contact',security.pipeline_num_v1('website.contact_weight',3),
      'country_suffix',security.pipeline_num_v1('website.suffix_weight',1),'https_redirect',security.pipeline_num_v1('website.redirect_weight',1));
   cutoff:=security.pipeline_num_v1('website.accept_score',6);
   insert into pipeline.website_rule_versions(weights,threshold) values(rule_weights,cutoff) on conflict do nothing;
   select x.version into strict v from pipeline.website_rule_versions x where x.weights=rule_weights and x.threshold=cutoff;
   insert into pipeline.website_discovery_attempts(provider_id,run_id,rule_version) values(r.provider_id,p_run,v) returning * into a;
 end if;
 if a.state<>'collecting' then return jsonb_build_object('status',case when a.state='accepted' then 'done' else 'held' end,'reason',a.state,'detail',a.decision,'no_step',true); end if;
 if a.registry_done_at is null and (a.registry_due is null or a.registry_due<=now()) then
   ticket:=gen_random_uuid();
   update pipeline.website_discovery_attempts set registry_ticket=ticket,registry_due=now()+make_interval(mins=>ceil(security.pipeline_num_v1('workflow.lease_minutes',10))::int),
     registry_dispatches=registry_dispatches+1 where id=a.id;
   perform pipeline.svc_pilot_submit_nonce('coverage-sweep',jsonb_build_object('mode','website_registry','attempt',a.id,'ticket',ticket));
 end if;
 if a.registry_done_at is not null then
   perform security.website_course_signals_v1(a.id);
   perform security.website_queue_checks_v1(a.id);
   if security.website_accept_v1(a.id) then return jsonb_build_object('status','done','n_changed',1,'no_step',true); end if;
 end if;
 return jsonb_build_object('status','wait','detail',jsonb_build_object('attempt',a.id,'rule_version',a.rule_version,'registry_complete',a.registry_done_at is not null),'no_step',true);
end $fn$;
revoke all on function security.website_discover_stage_v1(uuid,text,jsonb) from public,anon,authenticated,service_role;
insert into pipeline.workflow_engine_kinds(kind,step,handler,description) values('website_discover','plan','security.website_discover_stage_v1(uuid,text,jsonb)'::regprocedure,'Discover the provider website before planning a crawl.');
insert into pipeline.workflow_templates(template_key,version,scope_kind,state,cadence_setting,toolset_key,label,reason)
select template_key,version+1,scope_kind,state,cadence_setting,toolset_key,label,'D67 website discovery before the standard plan'
from pipeline.workflow_templates where template_key='university.standard' and version=1;
insert into pipeline.workflow_stages(template_key,version,seq,stage_kind,config,toolset_key,is_on,max_age,engine_kind)
 select template_key,2,seq+1,stage_kind,config,toolset_key,is_on,max_age,engine_kind from pipeline.workflow_stages where template_key='university.standard' and version=1;
insert into pipeline.workflow_stages(template_key,version,seq,stage_kind,engine_kind) values('university.standard',2,1,'plan','website_discover');
