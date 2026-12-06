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
comment on table pipeline.website_discovery_attempts is 'Tracks each provider website discovery attempt, its pinned rule version, evidence-based decision and completion.';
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
comment on table pipeline.website_discovery_signals is 'Retains independently attributable host signals and evidence used to decide a provider website.';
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
 authority text not null check(authority in ('ror','wikidata') or authority ~ '^register:[a-z_]+$'), request_url text not null,
 sha256 text not null check(sha256 ~ '^[0-9a-f]{64}$'), evidence_id uuid not null references pipeline.evidence_artifacts(id),
 captured_at timestamptz not null default now(), primary key(attempt_id,request_url,sha256)
);
comment on table pipeline.website_registry_reads is 'Links retained registry responses to the provider discovery attempt and the authority consulted.';
alter table pipeline.website_registry_reads enable row level security;
revoke all on pipeline.website_registry_reads from public,anon,authenticated,service_role;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
 ('pipeline','website.registry_response_bytes','Maximum registry response size','Hold oversized website registry responses before retaining or parsing them.','number','4194304',1024,16777216,'bytes',9108,'Website discovery','coverage-sweep','D67 bounded official register evidence'),
 ('pipeline','website.max_candidates','Maximum website candidates','Maximum candidates considered in a registry or search pass.','number','5',1,50,'candidates',9109,'Website discovery','coverage-sweep','D67 bounded candidate set'),
 ('pipeline','website.registry_timeout_ms','Registry request timeout','Time allowed for an official registry JSON request.','number','15000',1000,60000,'ms',9109,'Website discovery','coverage-sweep','D67 bounded official register evidence');
-- National-register field mappings are configuration shared by all countries.
create table pipeline.website_register_sources (
 scheme text primary key, archive_name text, code_column text, website_column text, format text not null
);
comment on table pipeline.website_register_sources is 'Defines the registered website discovery sources used for each jurisdiction.';
alter table pipeline.website_register_sources enable row level security;
revoke all on pipeline.website_register_sources from public,anon,authenticated,service_role;
insert into pipeline.website_register_sources values('cricos','CRICOS Institutions.csv','CRICOS Provider Code','Website','cricos_csv'),
 ('ircc_dli',null,null,null,'ircc_html'),('nzqa',null,null,null,'nzqa_json');

create function security.website_register_files_v1(p_provider uuid) returns jsonb language sql stable set search_path='' as $fn$
 select coalesce(jsonb_agg(jsonb_build_object('scheme',m.scheme,'format',m.format,'code',r.registration_code,
   'code_column',m.code_column,'website_column',m.website_column,'id',e.id,'path',e.storage_path,'sha',e.content_hash)
   order by m.scheme,r.registration_code),'[]')
 from catalogue.provider_registrations r join pipeline.website_register_sources m on m.scheme=r.registration_scheme
 cross join lateral (select f.id,f.storage_path,f.content_hash from pipeline.evidence_artifacts f where f.source_id=r.source_id
   and f.evidence_type='regulatory_snapshot' and (
     (m.format='cricos_csv' and f.mime_type='text/csv' and f.metadata->>'archive_name'=m.archive_name)
     or (m.format='ircc_html' and f.id=r.evidence_id and f.mime_type='text/html')
     or (m.format='nzqa_json' and f.id=r.evidence_id and f.mime_type='application/json'))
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
 insert into pipeline.website_registry_reads(attempt_id,authority,request_url,sha256,evidence_id)
 select a.id,'register:'||p_scheme,e.source_url,e.content_hash,e.id from pipeline.evidence_artifacts e where e.id=p_evidence
 on conflict do nothing;
 if p_url is null then return true; end if;
 if p_url !~ '^https://[A-Za-z0-9.-]+(/|$)' or security.third_party_host_v1(p_url) then return false; end if;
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
comment on table pipeline.website_rule_versions is 'Retains a versioned copy of the signal weights and decision thresholds for audit and replay.';
alter table pipeline.website_rule_versions enable row level security;
revoke all on pipeline.website_rule_versions from public,anon,authenticated,service_role;

-- D67 reuses the existing site_check worker in check-only mode. Its requesting UUID is the discovery attempt.
create table pipeline.website_candidate_checks (
 attempt_id uuid not null references pipeline.website_discovery_attempts(id), host text not null,
 paid_at timestamptz, hold_reason text,
 check_id uuid not null unique references pipeline.provider_website_checks(id), evidence_id uuid references pipeline.evidence_artifacts(id),
 primary key(attempt_id,host)
);
comment on table pipeline.website_candidate_checks is 'Links a candidate host to the standard check-only verification and the retained page supporting its signals.';
alter table pipeline.website_candidate_checks enable row level security;
revoke all on pipeline.website_candidate_checks from public,anon,authenticated,service_role;

create function public.svc_website_check_context_v1(p_checks uuid[]) returns jsonb language sql stable security definer set search_path='' as $fn$
 select coalesce(jsonb_object_agg(c.check_id,jsonb_build_object('attempt',a.id,'provider',a.provider_id,'host',c.host,'active',a.state='collecting',
   'city',p.primary_city,'postcode',p.postcode,'phone',p.phone,'email',p.email,'max_bytes',security.pipeline_num_v1('website.registry_response_bytes',4194304),
   'registers',(select coalesce(jsonb_agg(jsonb_build_array(r.registration_scheme,r.registration_code)),'[]') from catalogue.provider_registrations r
     where r.provider_id=p.id and r.registration_code is not null and coalesce(r.status,'active')='active'
       and (r.valid_to is null or r.valid_to>=current_date)),
   'identity_pages',(select coalesce(jsonb_agg(to_jsonb(pages)),'[]') from (
     select distinct on (split_part(e.source_url,'?',1)) e.storage_path path,e.content_hash sha,e.source_url url
     from pipeline.evidence_artifacts e where e.entity_id=p.id and security.site_host_v1(e.source_url)=c.host
       and e.source_url ~ '^https://[^/]+/([^?#]+/)*(about(-us)?|contact(-us)?|international|footer)([-/?#]|$)'
       and e.mime_type='text/html' and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
     order by split_part(e.source_url,'?',1),e.captured_at desc nulls last limit 4
   ) pages),
   'stored',(select jsonb_build_object('path',e.storage_path,'sha',e.content_hash,'url',e.source_url)
     from pipeline.evidence_artifacts e where e.entity_id=p.id and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
       and e.mime_type='text/html' and e.source_url in ('https://'||c.host||'/','https://www.'||c.host||'/','https://'||c.host,'https://www.'||c.host)
     order by e.captured_at desc nulls last limit 1)
 )),'{}') from pipeline.website_candidate_checks c join pipeline.website_discovery_attempts a on a.id=c.attempt_id
 join catalogue.providers p on p.id=a.provider_id where c.check_id=any(p_checks);
$fn$;
revoke all on function public.svc_website_check_context_v1(uuid[]) from public,anon,authenticated;
grant execute on function public.svc_website_check_context_v1(uuid[]) to service_role;

-- Reserve at most one basic, English-language home-page read for this check.
create function public.svc_website_check_spend_v1(p_check uuid,p_available boolean) returns boolean
language plpgsql security definer set search_path='' as $fn$
declare c pipeline.website_candidate_checks; a pipeline.website_discovery_attempts;
begin
 select * into c from pipeline.website_candidate_checks where check_id=p_check for update;
 if not found or c.paid_at is not null or c.evidence_id is not null or c.hold_reason is not null then return false; end if;
 select * into a from pipeline.website_discovery_attempts where id=c.attempt_id and state='collecting';
 if not found then return false; end if;
 if p_available is true and security.small_provider_budget_room_v1(1,0) then
   if public.svc_fc_spend(1,'site_verify',a.provider_id,'https://'||c.host||'/') then
     update pipeline.website_candidate_checks set paid_at=now() where check_id=p_check;
     return true;
   end if;
 end if;
 update pipeline.website_candidate_checks set hold_reason='VENDOR_OR_BUDGET_UNAVAILABLE' where check_id=p_check;
 return false;
end $fn$;
revoke all on function public.svc_website_check_spend_v1(uuid,boolean) from public,anon,authenticated;
grant execute on function public.svc_website_check_spend_v1(uuid,boolean) to service_role;

create function public.svc_website_check_capture_v1(p_check uuid,p_url text,p_sha text,p_bytes int,p_proof jsonb)
returns uuid language plpgsql security definer set search_path='' as $fn$
declare c pipeline.website_candidate_checks; a pipeline.website_discovery_attempts; stored uuid; path text; kind text;
begin
 select * into strict c from pipeline.website_candidate_checks where check_id=p_check for update;
 select * into strict a from pipeline.website_discovery_attempts where id=c.attempt_id and state='collecting' for update;

 if p_url is null or security.site_host_v1(p_url) is distinct from c.host or p_url !~ '^https://' or coalesce(p_sha,'') !~ '^[0-9a-f]{64}$'
   or coalesce(p_bytes,0) not between 1 and security.pipeline_num_v1('website.registry_response_bytes',4194304)
   or jsonb_typeof(p_proof) is distinct from 'object' then raise exception 'Invalid candidate check receipt'; end if;
 path:='layer2/website-discovery/'||a.provider_id||'/'||p_sha||'.html';
 if not exists(select from storage.objects o where o.bucket_id='evidence' and o.name=path and (o.metadata->>'size')::bigint=p_bytes) then raise exception 'Missing candidate evidence'; end if;
 select e.id into stored from pipeline.evidence_artifacts e where e.entity_id=a.provider_id and e.source_url=p_url and e.content_hash=p_sha
 and e.metadata->>'check'=p_check::text and e.storage_path=path limit 1;
 if found then return stored; end if;
 insert into pipeline.evidence_artifacts(evidence_type,entity_id,source_url,storage_path,content_hash,mime_type,captured_at,metadata)
 values('source_snapshot',a.provider_id,p_url,path,p_sha,'text/html',now(),jsonb_build_object('kind','website_check','check',p_check,'attempt',a.id)) returning id into stored;
 update pipeline.website_candidate_checks set evidence_id=coalesce(evidence_id,stored) where check_id=p_check;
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
 v_decision:=v_decision||jsonb_build_object('deciding_signal',coalesce(v_decision#>>'{signals,hard,0}',(
   select s.signal from pipeline.website_discovery_signals s where s.attempt_id=a.id and s.host=v_decision->>'host'
   and rule.weights ? s.signal order by (rule.weights->>s.signal)::numeric desc,s.signal limit 1)));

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
-- Each paid search form is reserved once. A timed-out vendor call is recorded
-- as unconfirmed and never submitted again on the same reservation.
create table pipeline.website_search_reads (
 id uuid primary key default gen_random_uuid(),attempt_id uuid not null references pipeline.website_discovery_attempts(id),
 form text not null check(form in ('identity','official')),query_text text not null,
 state text not null default 'queued' check(state in ('queued','dispatched','reading','done','deferred','unknown')),
 ticket uuid, sent_at timestamptz,claimed_at timestamptz,finished_at timestamptz,reason text,
 regulator_reads jsonb not null default '[]',evidence_id uuid references pipeline.evidence_artifacts(id),credits numeric not null default 0,
 unique(attempt_id,form)
);
comment on table pipeline.website_search_reads is 'Records the query, one-use spend claim, retained search response and disposition for each required search form.';
alter table pipeline.website_search_reads enable row level security;
revoke all on pipeline.website_search_reads from public,anon,authenticated,service_role;

create function security.website_search_tick_v1(p_attempt uuid) returns void language plpgsql security definer set search_path='' as $fn$
declare a pipeline.website_discovery_attempts; x pipeline.website_search_reads; token uuid:=gen_random_uuid();
begin
 select * into strict a from pipeline.website_discovery_attempts where id=p_attempt and state='collecting' for update;
 insert into pipeline.website_search_reads(attempt_id,form,query_text)
 select a.id,form,case form when 'identity' then '"'||split_part(p.canonical_name,';',1)||'" '||
    coalesce((select upper(registration_scheme)||' '||registration_code from catalogue.provider_registrations where provider_id=p.id
      and lower(registration_scheme) in ('cricos','rto','ukprn','nzqa','ircc_dli') and coalesce(status,'active') not in ('cancelled','inactive','archived')
      order by registration_scheme,registration_code limit 1),c.name)||' provider'
    else '"'||coalesce(nullif(p.display_name,''),split_part(p.canonical_name,';',1))||'" official website admissions contact '||c.name end
 from catalogue.providers p join ref.countries c on c.id=p.country_id cross join unnest(array['identity','official']) f(form)
 where p.id=a.provider_id on conflict do nothing;
 update pipeline.website_search_reads set state='queued',ticket=null where attempt_id=a.id and state='dispatched'
 and sent_at<now()-make_interval(mins=>greatest(1,security.pipeline_num_v1('workflow.lease_minutes',10)::int));
 update pipeline.website_search_reads set state='unknown',ticket=null,finished_at=now(),reason='SEARCH_RESPONSE_UNCONFIRMED' where attempt_id=a.id and state='reading'
 and claimed_at<now()-make_interval(mins=>greatest(1,security.pipeline_num_v1('workflow.lease_minutes',10)::int));
 if exists(select from pipeline.website_search_reads where attempt_id=a.id and state in ('dispatched','reading')) then return; end if;
 select * into x from pipeline.website_search_reads where attempt_id=a.id and state='queued' order by form limit 1 for update;
 if found then
   update pipeline.website_search_reads set state='dispatched',ticket=token,sent_at=now() where id=x.id;
   perform pipeline.svc_pilot_submit_nonce('coverage-sweep',jsonb_build_object('mode','website_search','search_id',x.id,'ticket',token));
 end if;
end $fn$;
revoke all on function security.website_search_tick_v1(uuid) from public,anon,authenticated,service_role;

create table pipeline.website_regulator_sources (
 authority text primary key check(authority ~ '^[a-z_]+$'),country text not null,
 host text not null check(host ~ '^[a-z0-9.-]+[.][a-z]{2,}$'),path_pattern text not null
);
comment on table pipeline.website_regulator_sources is 'Defines the official regulator hosts and profile paths that can supply an independent published provider website.';
alter table pipeline.website_regulator_sources enable row level security;
revoke all on pipeline.website_regulator_sources from public,anon,authenticated,service_role;
insert into pipeline.website_regulator_sources values
 ('training_gov_au','AU','training.gov.au','^/organisation/details/[A-Za-z0-9]+/?$'),
 ('teqsa','AU','teqsa.gov.au','^/national-register/provider/[A-Za-z0-9-]+/?$');

create function public.svc_website_search_claim_v1(p_id uuid,p_ticket uuid,p_available boolean) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare x pipeline.website_search_reads; a pipeline.website_discovery_attempts; country text; cost numeric:=2;
begin
 select * into x from pipeline.website_search_reads where id=p_id and ticket=p_ticket and state='dispatched' for update;
 if not found then return null; end if;
 select * into a from pipeline.website_discovery_attempts where id=x.attempt_id and state='collecting';
 if not found then return null; end if;
 select c.iso_alpha2 into country from catalogue.providers p join ref.countries c on c.id=p.country_id where p.id=a.provider_id and nullif(btrim(p.website),'') is null;
 if country is not null and p_available is true and security.small_provider_budget_room_v1(cost,0) then
   if public.svc_fc_spend(cost,'search',a.provider_id,x.query_text) then
     update pipeline.website_search_reads set state='reading',claimed_at=now(),credits=cost where id=x.id;
     return jsonb_build_object('provider_id',a.provider_id,'country',country,'query',x.query_text,'limit',security.pipeline_num_v1('website.max_candidates',5)::int,
       'max_bytes',security.pipeline_num_v1('website.registry_response_bytes',4194304),'timeout_ms',security.pipeline_num_v1('website.registry_timeout_ms',15000),
       'regulators',(select coalesce(jsonb_agg(to_jsonb(src)),'[]') from pipeline.website_regulator_sources src where src.country=(select c.iso_alpha2 from catalogue.providers p join ref.countries c on c.id=p.country_id where p.id=a.provider_id)),
       'registers',(select coalesce(jsonb_agg(jsonb_build_array(registration_scheme,registration_code)),'[]') from catalogue.provider_registrations
         where provider_id=a.provider_id and coalesce(status,'active')='active' and (valid_to is null or valid_to>=current_date)));
   end if;
 end if;
 update pipeline.website_search_reads set state='deferred',reason='VENDOR_OR_BUDGET_UNAVAILABLE',ticket=null,finished_at=now() where id=x.id;
 return null;
end $fn$;
revoke all on function public.svc_website_search_claim_v1(uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function public.svc_website_search_claim_v1(uuid,uuid,boolean) to service_role;

create function public.svc_website_search_record_v1(p_id uuid,p_ticket uuid,p_sha text,p_bytes int,p_candidates jsonb,p_error text,p_regulators jsonb) returns boolean
language plpgsql security definer set search_path='' as $fn$
declare x pipeline.website_search_reads; a pipeline.website_discovery_attempts; path text; evidence uuid; site text; host text; reg jsonb; source_id uuid; reg_path text;
begin
 select * into x from pipeline.website_search_reads where id=p_id and ticket=p_ticket and state='reading' for update;
 if not found then return false; end if;
 select * into strict a from pipeline.website_discovery_attempts where id=x.attempt_id;
 if p_error is not null then update pipeline.website_search_reads set state='unknown',ticket=null,reason=left(p_error,120),finished_at=now() where id=p_id; return true; end if;
 path:='layer2/website-discovery/'||a.provider_id||'/'||p_sha||'.json';
 if p_sha is null or p_sha !~ '^[0-9a-f]{64}$' or coalesce(p_bytes,0) not between 1 and security.pipeline_num_v1('website.registry_response_bytes',4194304)
 or not exists(select from storage.objects where bucket_id='evidence' and name=path and (metadata->>'size')::bigint=p_bytes)
 or jsonb_typeof(p_candidates) is distinct from 'array' then raise exception 'Search response is not retained'; end if;
 insert into pipeline.evidence_artifacts(evidence_type,entity_id,source_url,storage_path,content_hash,mime_type,metadata)
 values('source_snapshot',a.provider_id,'https://api.firecrawl.dev/v1/search',path,p_sha,'application/json',
  jsonb_build_object('kind','website_search','query',x.query_text,'form',x.form,'attempt',a.id,'language','en')) returning id into evidence;
 if a.state='collecting' then
   for reg in select value from jsonb_array_elements(p_regulators) loop
     if not exists(select from jsonb_array_elements_text(p_candidates) p(url) where p.url=reg->>'url')
       or not exists(select from pipeline.website_regulator_sources src join catalogue.providers provider on provider.id=a.provider_id
        join ref.countries c on c.id=provider.country_id and c.iso_alpha2=src.country where src.authority=reg->>'authority'
        and security.site_host_v1(reg->>'url')=src.host and (reg->>'url') ~ '^https://[a-z0-9.-]+/'
        and substring(reg->>'url' from '^https://[^/]+(/[^?#]*)$') ~* src.path_pattern) then raise exception 'Unbound regulator source'; end if;
     if reg ? 'hold' then continue; end if;
     if coalesce(reg->>'sha','') !~ '^[0-9a-f]{64}$' or (reg->>'bytes')::integer not between 1 and security.pipeline_num_v1('website.registry_response_bytes',4194304) then raise exception 'Invalid regulator capture'; end if;
     reg_path:='layer2/website-discovery/'||a.provider_id||'/'||(reg->>'sha')||'.html';
     if not exists(select from storage.objects o where o.bucket_id='evidence' and o.name=reg_path and (o.metadata->>'size')::bigint=(reg->>'bytes')::integer) then raise exception 'Regulator capture not retained'; end if;
     insert into pipeline.evidence_artifacts(evidence_type,entity_id,source_url,storage_path,content_hash,mime_type,metadata)
     values('source_snapshot',a.provider_id,reg->>'url',reg_path,reg->>'sha','text/html',jsonb_build_object('kind','website_regulator','search',evidence)) returning id into source_id;
     insert into pipeline.website_registry_reads(attempt_id,authority,request_url,sha256,evidence_id)
     values(a.id,'register:'||(reg->>'authority'),reg->>'url',reg->>'sha',source_id) on conflict do nothing;
     site:=reg->>'website';
     if site ~ '^https://[a-zA-Z0-9.-]+(/|$)' and not security.third_party_host_v1(site) then
       insert into pipeline.website_discovery_signals(attempt_id,host,signal,authority,evidence_id,detail)
       values(a.id,security.site_host_v1(site),'register_host','register:'||(reg->>'authority'),source_id,reg) on conflict do nothing;
     end if;
   end loop;
   for site in select value from jsonb_array_elements_text(p_candidates) limit greatest(1,security.pipeline_num_v1('website.max_candidates',5)::int) loop
     host:=lower(substring(site from '^https://([A-Za-z0-9.-]+)(?:/|$)'));
     if host is null or host !~ '^[a-z0-9.-]+[.][a-z]{2,63}$' or security.third_party_host_v1(site) then continue; end if;
     insert into pipeline.website_discovery_signals(attempt_id,host,signal,authority,evidence_id,detail)
     values(a.id,regexp_replace(host,'^www[.]',''),'candidate','firecrawl_search',evidence,jsonb_build_object('url',site,'form',x.form)) on conflict do nothing;
   end loop;
 end if;
 update pipeline.website_search_reads set state='done',ticket=null,evidence_id=evidence,regulator_reads=p_regulators,finished_at=now() where id=x.id;
 return true;
end $fn$;
revoke all on function public.svc_website_search_record_v1(uuid,uuid,text,int,jsonb,text,jsonb) from public,anon,authenticated;
grant execute on function public.svc_website_search_record_v1(uuid,uuid,text,int,jsonb,text,jsonb) to service_role;

create table pipeline.website_discovery_exceptions (
 attempt_id uuid primary key references pipeline.website_discovery_attempts(id),provider_id uuid not null references catalogue.providers(id),
 rule_version int not null references pipeline.website_rule_versions(version),reason text not null,evidence jsonb not null,
 recorded_at timestamptz not null default now(),digest_date date not null default (now() at time zone 'Australia/Sydney')::date
);
comment on table pipeline.website_discovery_exceptions is 'Records provider attempts that exhausted the required discovery steps with retained evidence.';
alter table pipeline.website_discovery_exceptions enable row level security;
revoke all on pipeline.website_discovery_exceptions from public,anon,authenticated,service_role;
create table pipeline.website_exception_digests (
 digest_date date primary key,job_id uuid not null unique references pipeline.admin_jobs(id),exceptions integer not null
);
comment on table pipeline.website_exception_digests is 'Tracks the daily batched Platform Admin review of exhausted provider website attempts.';
alter table pipeline.website_exception_digests enable row level security;
revoke all on pipeline.website_exception_digests from public,anon,authenticated,service_role;

insert into pipeline.admin_job_kinds(kind,label,what,can_pause,added_in) values('website_exception_digest','Website discovery exceptions',
 'Daily list of providers whose registered discovery routes and source checks were exhausted. Each entry retains its evidence and rule version.',false,'s1710');
create function security.website_exception_digest_v1() returns integer language plpgsql security definer set search_path='' as $fn$
declare d record; job uuid; total int:=0;
begin
 if not pg_try_advisory_xact_lock(hashtext('website.exception.digest')) then return 0; end if;
 for d in select e.digest_date,count(*)::int n,jsonb_agg(jsonb_build_object('provider',e.provider_id,'attempt',e.attempt_id,
    'reason',e.reason,'rule_version',e.rule_version) order by e.provider_id,e.attempt_id) items
  from pipeline.website_discovery_exceptions e where e.digest_date<(now() at time zone 'Australia/Sydney')::date
  and not exists(select from pipeline.website_exception_digests sent where sent.digest_date=e.digest_date)
  group by e.digest_date order by e.digest_date loop
   insert into pipeline.admin_jobs(kind,lane,state,title,args,requested_by,reason) values('website_exception_digest','engine','paused',
    'Website discovery exceptions for '||d.digest_date,jsonb_build_object('date',d.digest_date,'providers',d.items),
    security.system_actor_id(),'D67 all configured discovery routes exhausted') returning id into job;
   insert into pipeline.website_exception_digests values(d.digest_date,job,d.n); total:=total+d.n;
 end loop;
 return total;
end $fn$;
revoke all on function security.website_exception_digest_v1() from public,anon,authenticated,service_role;
insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('website-exception-digest',null,'select security.website_exception_digest_v1()',md5('select security.website_exception_digest_v1()'),
 '15 * * * *','A',4,true,'live',10000,interval '2 hours','Lodge one digest for each completed Sydney calendar day with exhausted website discoveries.');
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('website-exception-digest','Platform upkeep',26,'Collect website discovery exceptions','Groups unresolved providers and their evidence into one Platform Admin digest per Sydney day.',6,false,null);

create function security.website_discovery_stop_v1(p_run uuid,p_attempt uuid,p_reason text,p_exhausted boolean) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare a pipeline.website_discovery_attempts; evidence jsonb; why text:=p_reason; small boolean;
begin
 select * into strict a from pipeline.website_discovery_attempts where id=p_attempt for update;
 select template_key='provider.small' into strict small from pipeline.university_runs where id=p_run and provider_id=a.provider_id;
 if p_exhausted then
  if not exists(select from pipeline.website_registry_reads where attempt_id=a.id and authority like 'register:%')
   or a.registry_done_at is null or not exists(select from pipeline.website_registry_reads where attempt_id=a.id and authority='ror')
   or not exists(select from pipeline.website_registry_reads where attempt_id=a.id and authority='wikidata')
   or (select count(*) from pipeline.website_search_reads where attempt_id=a.id and state='done' and evidence_id is not null)<>2
   or exists(select from pipeline.website_candidate_checks c join pipeline.provider_website_checks p on p.id=c.check_id where c.attempt_id=a.id and p.state<>'done')
   then raise exception 'D67 exhaustion requested before its evidence was complete'; end if;
  select jsonb_build_object('accepted',false,'reason',why,'registry',(select jsonb_agg(jsonb_build_object('authority',r.authority,'evidence',r.evidence_id))
    from pipeline.website_registry_reads r where r.attempt_id=a.id),'search',(select jsonb_agg(jsonb_build_object('form',s.form,'evidence',s.evidence_id))
    from pipeline.website_search_reads s where s.attempt_id=a.id),'checks',(select jsonb_agg(jsonb_build_object('host',c.host,'check',c.check_id,'evidence',c.evidence_id))
    from pipeline.website_candidate_checks c where c.attempt_id=a.id)) into evidence;
  insert into pipeline.website_discovery_exceptions values(a.id,a.provider_id,a.rule_version,why,evidence,now(),(now() at time zone 'Australia/Sydney')::date) on conflict do nothing;
 end if;
 update pipeline.website_discovery_attempts set state=case when p_exhausted then 'exhausted' else 'superseded' end,registry_ticket=null,
  finished_at=now(),decision=coalesce(evidence,jsonb_build_object('reason',why)) where id=a.id and state='collecting';
 return jsonb_build_object('status',case when small then 'done' else 'held' end,'reason',why,'n_held',1,'no_step',true,'state',jsonb_build_object('website_hold',why));
end $fn$;
revoke all on function security.website_discovery_stop_v1(uuid,uuid,text,boolean) from public,anon,authenticated,service_role;
-- A closed Sydney week of accepts is scored after a separate full week of downstream observations.
create table pipeline.website_precision_observations (
 attempt_id uuid primary key references pipeline.website_discovery_attempts(id), week_start date not null,
 rule_version integer not null references pipeline.website_rule_versions(version), deciding_signal text not null,
 verdict text not null check(verdict in ('confirmed','contradicted','ambiguous','unobserved')),
 evidence jsonb not null, recorded_at timestamptz not null default now()
);
comment on table pipeline.website_precision_observations is 'Retains the independent subsequent course evidence, including unknown outcomes, used to assess each accepted website.';
alter table pipeline.website_precision_observations enable row level security;
revoke all on pipeline.website_precision_observations from public,anon,authenticated,service_role;
create table pipeline.website_weekly_precision (
 week_start date not null,rule_version integer not null references pipeline.website_rule_versions(version),signal text not null,
 confirmed integer not null,contradicted integer not null,unresolved integer not null,
 precision numeric generated always as (confirmed::numeric/nullif(confirmed+contradicted,0)) stored,
 primary key(week_start,rule_version,signal)
);
comment on table pipeline.website_weekly_precision is 'Provides precision per deciding signal and rule version with explicit counts of confirmed, contradicted and unresolved accepts.';
alter table pipeline.website_weekly_precision enable row level security;
revoke all on pipeline.website_weekly_precision from public,anon,authenticated,service_role;
create table pipeline.website_rule_adoptions (
 id bigint generated always as identity primary key,week_start date not null,
 base_version integer not null references pipeline.website_rule_versions(version),
 previous_version integer not null references pipeline.website_rule_versions(version),
 adopted_version integer not null references pipeline.website_rule_versions(version),
 changes jsonb not null,actor text not null,adopted_at timestamptz not null default now(),
 unique(week_start,base_version)
);
comment on table pipeline.website_rule_adoptions is 'Records each service-approved precision adjustment, its evidence, the configured baseline and both effective versions.';
alter table pipeline.website_rule_adoptions enable row level security;
revoke all on pipeline.website_rule_adoptions from public,anon,authenticated,service_role;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values('pipeline','website.learning_min_observed','Minimum observed decisions','Minimum independently assessed accepts per signal and version before changing a weight.','number','30',1,10000,'decisions',9121,'Website discovery','security.website_rule_adopt_precision_v1','D67'),
 ('pipeline','website.learning_target_precision','Target precision','Below this fraction, reduce the deciding soft signal by one point.','number','0.95',0,1,'ratio',9122,'Website discovery','security.website_rule_adopt_precision_v1','D67'),
 ('pipeline','website.learning_on','Website weight learning','Allow bounded adjustments to effective weights from independent downstream observations.','number','1',0,1,'switch',9123,'Website discovery','security.website_rule_adopt_precision_v1','D67');

create function security.website_baseline_rule_v1() returns integer language plpgsql security definer set search_path='' as $fn$
declare weights_cfg jsonb; cutoff numeric; id integer;
begin
 weights_cfg:=jsonb_build_object('name',security.pipeline_num_v1('website.name_weight',3),'contact',security.pipeline_num_v1('website.contact_weight',3),
    'country_suffix',security.pipeline_num_v1('website.suffix_weight',1),'https_redirect',security.pipeline_num_v1('website.redirect_weight',1));
 cutoff:=security.pipeline_num_v1('website.accept_score',6);
 insert into pipeline.website_rule_versions(weights,threshold) values(weights_cfg,cutoff) on conflict do nothing;
 select version into strict id from pipeline.website_rule_versions where weights=weights_cfg and threshold=cutoff;
 return id;
end $fn$;
revoke all on function security.website_baseline_rule_v1() from public,anon,authenticated,service_role;

create function security.website_rule_adopt_precision_v1(p_week date) returns integer language plpgsql security definer set search_path='' as $fn$
declare base_id int; old_id int; new_id int; original pipeline.website_rule_versions; prior pipeline.website_rule_versions;
 row_stat pipeline.website_weekly_precision; weights_next jsonb; changes jsonb:='{}'; new_value numeric; old_value numeric;
 min_obs int:=greatest(1,security.pipeline_num_v1('website.learning_min_observed',30)::int);
 target numeric:=security.pipeline_num_v1('website.learning_target_precision',0.95);
begin
 if p_week is distinct from date_trunc('week',now() at time zone 'Australia/Sydney')::date-14 or
   security.pipeline_num_v1('website.learning_on',1)<>1 then return 0; end if;
 perform pg_advisory_xact_lock(hashtext('website.rule.adoption'));
 base_id:=security.website_baseline_rule_v1();
 if exists(select from pipeline.website_rule_adoptions where base_version=base_id and week_start=p_week) then return 0; end if;
 select * into strict original from pipeline.website_rule_versions where version=base_id;
 select coalesce((select adopted_version from pipeline.website_rule_adoptions where base_version=base_id order by id desc limit 1),base_id) into old_id;
 select * into strict prior from pipeline.website_rule_versions where version=old_id;
 weights_next:=prior.weights;
 for row_stat in select * from pipeline.website_weekly_precision where week_start=p_week and rule_version=old_id
 and confirmed+contradicted>=min_obs and signal in ('name','contact','country_suffix','https_redirect') order by signal loop
   old_value:=(prior.weights->>row_stat.signal)::numeric;
   new_value:=case when row_stat.precision<target then greatest(0,old_value-1)
                   else least((original.weights->>row_stat.signal)::numeric,old_value+1) end;
   if new_value<>old_value then
     weights_next:=jsonb_set(weights_next,array[row_stat.signal],to_jsonb(new_value));
     changes:=changes||jsonb_build_object(row_stat.signal,jsonb_build_object('before',old_value,'after',new_value,'confirmed',row_stat.confirmed,
       'contradicted',row_stat.contradicted,'unresolved',row_stat.unresolved,'precision',row_stat.precision,'threshold',target,'minimum',min_obs));
   end if;
 end loop;
 if changes='{}'::jsonb then return 0; end if;
 insert into pipeline.website_rule_versions(weights,threshold) values(weights_next,original.threshold) on conflict do nothing;
 select version into strict new_id from pipeline.website_rule_versions where weights=weights_next and threshold=original.threshold;
 insert into pipeline.website_rule_adoptions(week_start,base_version,previous_version,adopted_version,changes,actor)
 values(p_week,base_id,old_id,new_id,changes,'service:website_precision');
 return new_id;
end $fn$;
revoke all on function security.website_rule_adopt_precision_v1(date) from public,anon,authenticated,service_role;

create function security.website_precision_tick_v1() returns integer language plpgsql security definer set search_path='' as $fn$
declare monday date:=date_trunc('week',now() at time zone 'Australia/Sydney')::date; counted int;
begin
 if not pg_try_advisory_xact_lock(hashtext('website.precision.weekly')) then return 0; end if;
 with cohort as materialized (
   select a.* from pipeline.website_discovery_attempts a where a.state='accepted' and a.decision ? 'deciding_signal'
     and a.finished_at>=((monday-14)::timestamp at time zone 'Australia/Sydney')
     and a.finished_at<((monday-7)::timestamp at time zone 'Australia/Sydney')
     and not exists(select from pipeline.website_precision_observations o where o.attempt_id=a.id)
 ), observed as (
   select a.id,a.rule_version,a.decision->>'deciding_signal' signal,a.decision->>'host' accepted_host,
      security.site_host_v1(e.source_url) host,e.id evidence,replacement.id replacement_check
   from cohort a join pipeline.coverage_course_pages p on p.provider_id=a.provider_id
   join catalogue.courses c on c.id=p.course_id and c.provider_id=a.provider_id
   join pipeline.evidence_artifacts e on e.id=p.evidence_id and e.entity_id=c.id and e.source_url=p.url
   left join lateral (
     select q.id from pipeline.provider_website_checks q where q.provider_id=a.provider_id
       and q.verdict='verified' and q.action='change' and q.applied and q.state='done'
       and q.applied_at>a.finished_at and q.applied_at<a.finished_at+interval '7 days'
       and security.site_host_v1(q.url)=security.site_host_v1(e.source_url)
       and security.site_host_v1(q.result->>'final_url')=security.site_host_v1(e.source_url)
     order by q.applied_at,q.id limit 1
   ) replacement on true
   where p.read_status='read' and p.identity_basis in ('cricos_code','nzqa_code','exact_title')
     and e.captured_at>a.finished_at and e.captured_at<a.finished_at+interval '7 days'
     and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' and e.source_url ~ '^https://[^/]+/'
     and not security.third_party_host_v1(e.source_url) and not exists (
        select from pipeline.website_discovery_signals s join pipeline.evidence_artifacts prev on prev.id=s.evidence_id
        where s.attempt_id=a.id and prev.content_hash=e.content_hash)
 ), verdict as (
   select a.id,a.rule_version,a.decision->>'deciding_signal' signal,
     bool_or(o.host=o.accepted_host) same_host,bool_or(o.host<>o.accepted_host) other_host,
     bool_or(o.host<>o.accepted_host and o.replacement_check is not null) verified_replacement,
     coalesce(jsonb_agg(distinct jsonb_build_object('host',o.host,'evidence',o.evidence,'replacement_check',o.replacement_check)) filter(where o.evidence is not null),'[]') evidence
   from cohort a left join observed o on o.id=a.id group by a.id,a.rule_version,a.decision
 ) insert into pipeline.website_precision_observations(attempt_id,week_start,rule_version,deciding_signal,verdict,evidence)
 select id,monday-14,rule_version,signal,case when same_host and other_host then 'ambiguous' when same_host then 'confirmed'
 when verified_replacement then 'contradicted' when other_host then 'ambiguous' else 'unobserved' end,evidence from verdict on conflict do nothing;
 get diagnostics counted=row_count;
 insert into pipeline.website_weekly_precision(week_start,rule_version,signal,confirmed,contradicted,unresolved)
 select week_start,rule_version,deciding_signal,count(*) filter(where verdict='confirmed'),count(*) filter(where verdict='contradicted'),
 count(*) filter(where verdict in ('ambiguous','unobserved')) from pipeline.website_precision_observations where week_start=monday-14
 group by week_start,rule_version,deciding_signal on conflict do nothing;
 perform security.website_rule_adopt_precision_v1(monday-14);
 return counted;
end $fn$;
revoke all on function security.website_precision_tick_v1() from public,anon,authenticated,service_role;
insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('website-weekly-precision',null,'select security.website_precision_tick_v1()',md5('select security.website_precision_tick_v1()'),
 '45 18 * * 0','A',4,true,'live',30000,interval '8 days','Use a closed Sydney cohort and independent later evidence to measure website discovery precision.');
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('website-weekly-precision','Platform upkeep',26,'Review website precision','Measures independent downstream confirmations and adopts bounded weight changes through an audited service.',6,false,null);

create function security.website_discover_stage_v1(p_run uuid,p_kind text,p_config jsonb) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare r pipeline.university_runs; a pipeline.website_discovery_attempts; v int; ticket uuid;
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
   v:=security.website_baseline_rule_v1();
   v:=coalesce((select adopted_version from pipeline.website_rule_adoptions where base_version=v order by id desc limit 1),v);
   insert into pipeline.website_discovery_attempts(provider_id,run_id,rule_version) values(r.provider_id,p_run,v) returning * into a;
 end if;
 if a.state in ('exhausted','superseded') then return jsonb_build_object('status',case when r.template_key='provider.small' then 'done' else 'held' end,
   'reason',a.decision->>'reason','state',jsonb_build_object('website_hold',a.decision->>'reason'),'n_held',1,'no_step',true); end if;
 if a.state='accepted' then return jsonb_build_object('status','done','n_unchanged',1,'no_step',true); end if;
 if a.registry_done_at is null and (a.registry_due is null or a.registry_due<=now()) then
   if a.registry_dispatches>=greatest(1,security.pipeline_num_v1('reader.dispatch_max_attempts',3)::int) then
     return security.website_discovery_stop_v1(p_run,a.id,'D67_REGISTRY_SERVICE_UNAVAILABLE',false); end if;
   ticket:=gen_random_uuid();
   update pipeline.website_discovery_attempts set registry_ticket=ticket,registry_due=now()+make_interval(mins=>ceil(security.pipeline_num_v1('workflow.lease_minutes',10))::int),
     registry_dispatches=registry_dispatches+1 where id=a.id;
   perform pipeline.svc_pilot_submit_nonce('coverage-sweep',jsonb_build_object('mode','website_registry','attempt',a.id,'ticket',ticket));
 end if;
 if a.registry_done_at is not null then
   perform security.website_course_signals_v1(a.id);
   perform security.website_queue_checks_v1(a.id);
   if security.website_accept_v1(a.id) then return jsonb_build_object('status','done','n_changed',1,'no_step',true); end if;
   if exists(select from pipeline.website_candidate_checks c join pipeline.provider_website_checks q on q.id=c.check_id where c.attempt_id=a.id and q.state<>'done') then
     return jsonb_build_object('status','wait','reason','D67_CANDIDATE_CHECK_IN_PROGRESS','no_step',true); end if;
   if not exists(select from pipeline.website_registry_reads rr where rr.attempt_id=a.id and rr.authority='wikidata') then
     return security.website_discovery_stop_v1(p_run,a.id,'D67_WIKIDATA_ROUTE_UNCONFIRMED',false); end if;
   perform security.website_search_tick_v1(a.id);
   if exists(select from pipeline.website_search_reads where attempt_id=a.id and state in ('queued','dispatched','reading')) then
     return jsonb_build_object('status','wait','reason','D67_SEARCH_IN_PROGRESS','no_step',true); end if;
   if exists(select from pipeline.website_search_reads where attempt_id=a.id and state in ('unknown','deferred')) then
     return security.website_discovery_stop_v1(p_run,a.id,'D67_SEARCH_UNAVAILABLE',false); end if;
   if exists(select from pipeline.website_candidate_checks c where c.attempt_id=a.id and
     (c.hold_reason is not null or (c.paid_at is not null and c.evidence_id is null and not exists(
       select from pipeline.provider_website_checks p where p.id=c.check_id and p.state='done' and
       (p.result->>'discovery_observation') in ('CHALLENGE','NOT_ENGLISH','HTTP_NOT_FOUND','HOST_MISMATCH'))))) then
     return security.website_discovery_stop_v1(p_run,a.id,'D67_CANDIDATE_READ_UNCONFIRMED',false); end if;
   if exists(select from pipeline.website_search_reads sr cross join lateral jsonb_array_elements(sr.regulator_reads) item
      where sr.attempt_id=a.id and item ? 'hold' and not exists(select from pipeline.website_registry_reads receipt where receipt.attempt_id=a.id and receipt.request_url=item->>'url')) then
     return security.website_discovery_stop_v1(p_run,a.id,'D67_REGULATOR_READ_UNAVAILABLE',false); end if;
   if not exists(select from pipeline.website_registry_reads where attempt_id=a.id and authority like 'register:%') then
     return security.website_discovery_stop_v1(p_run,a.id,'D67_NATIONAL_REGISTER_UNAVAILABLE',false); end if;
   if exists(select from pipeline.website_search_reads where attempt_id=a.id) then
     return security.website_discovery_stop_v1(p_run,a.id,'D67_EXHAUSTED_'||upper(coalesce((select
      security.website_signal_decision_v1(a.id,rule.weights,rule.threshold)->>'reason' from pipeline.website_rule_versions rule where rule.version=a.rule_version),
      'ADOPTION_HELD')),true); end if;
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

insert into pipeline.release_records(release,migration_version,functions)
select 's1710','20261213143000',jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure))) from unnest(array[
 'public.svc_website_check_capture_v1(uuid,text,text,integer,jsonb)',
 'public.svc_website_check_context_v1(uuid[])',
 'public.svc_website_check_spend_v1(uuid,boolean)',
 'public.svc_website_register_host_v1(uuid,uuid,uuid,text,text,text)',
 'public.svc_website_registry_complete_v1(uuid,uuid)',
 'public.svc_website_registry_evidence_v1(uuid,uuid,text,text,text,integer,jsonb)',
 'public.svc_website_registry_input_v1(uuid,uuid)',
 'public.svc_website_search_claim_v1(uuid,uuid,boolean)',
 'public.svc_website_search_record_v1(uuid,uuid,text,integer,jsonb,text,jsonb)',
 'security.ondemand_crawl_start_v1(uuid,text,text)',
 'security.provider_crawl_root_v1(uuid)',
 'security.website_accept_v1(uuid)',
 'security.website_baseline_rule_v1()',
 'security.website_course_signals_v1(uuid)',
 'security.website_directory_proposal_v1(uuid,text)',
 'security.website_discover_stage_v1(uuid,text,jsonb)',
 'security.website_discovery_stop_v1(uuid,uuid,text,boolean)',
 'security.website_exception_digest_v1()',
 'security.website_precision_tick_v1()',
 'security.website_queue_checks_v1(uuid)',
 'security.website_register_files_v1(uuid)',
 'security.website_rule_adopt_precision_v1(date)',
 'security.website_search_tick_v1(uuid)',
 'security.website_signal_decision_v1(uuid,jsonb,numeric)'
]) f;
