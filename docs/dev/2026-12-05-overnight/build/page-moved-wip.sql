-- B-2 shared core. The detector supplies an observed old URL and a provider. Several tables
-- can corroborate a course. Never choose between courses that share an address.
create function security.page_moved_courses_v1(p_provider uuid,p_url text) returns table(course_id uuid)
language sql stable security definer set search_path='' as $fn$
 with ids as (
   select cp.course_id from pipeline.coverage_course_pages cp where cp.provider_id=p_provider and cp.url=p_url
   union select f.course_id from pipeline.university_fetch_plans f where f.provider_id=p_provider and f.url=p_url and f.kind='course'
   union select c.id from catalogue.courses c where c.provider_id=p_provider and c.course_url=p_url
   union select l.course_id from catalogue.course_links l join catalogue.courses c on c.id=l.course_id
     where c.provider_id=p_provider and l.url=p_url and l.status='active' and l.is_primary
 )
 select c.id from ids join catalogue.courses c on c.id=ids.course_id
 where c.provider_id=p_provider and c.lifecycle_status='active' and c.open_to_international order by c.id
$fn$;
revoke all on function security.page_moved_courses_v1(uuid,text) from public,anon,authenticated,service_role;

-- A separate URL, current edition and a single printed course code are required for a repair.
-- This returns a candidate for the normal binding verifier. A title or a filename alone cannot qualify it.
create function security.page_moved_proof_v1(p_course uuid,p_old_url text,p_year int)
returns table(url text,evidence_id uuid,sha256 text,job_id uuid,quote text)
language sql stable security definer set search_path='' as $fn$
 with course as materialized (
  select c.id,c.provider_id,upper(c.course_code) code from catalogue.courses c
  where c.id=p_course and c.lifecycle_status='active' and c.open_to_international and c.course_code~*'^[0-9]{6}[a-z0-9]$'
  and not exists(select from catalogue.courses other where other.provider_id=c.provider_id and other.id<>c.id
    and other.lifecycle_status='active' and upper(other.course_code)=upper(c.course_code))
 ), urls as (
  select f.url from course c join pipeline.university_fetch_plans f on f.provider_id=c.provider_id and f.kind='course'
    and f.course_id=c.id and f.map_id is not null
  union select mapped.url from course c join pipeline.university_site_maps m on m.provider_id=c.provider_id and m.state='done'
    join pipeline.site_map_returns b on b.map_id=m.id cross join lateral unnest(b.urls) mapped(url)
 ), receipts as (
  select distinct on(e.source_url) e.source_url,e.id,e.content_hash,r.job_id,t.line
  from course c cross join urls u join pipeline.evidence_artifacts e on e.source_url=u.url and e.storage_path is not null
   and e.content_hash~'^[0-9a-f]{64}$' and (e.valid_to is null or e.valid_to>now())
  join pipeline.reader_job_item_results r on r.evidence_id=e.id and r.route='page_text_v1' and r.evidence_sha256=e.content_hash and r.status='ok'
  join pipeline.reader_job_items i on i.job_id=r.job_id and i.evidence_id=r.evidence_id and i.route=r.route
  cross join lateral (select line from regexp_split_to_table(r.output->>'text',E'\n') line
    where line~*('\mCRICOS(?: course)?(?: code)?[^[:alnum:]\n]{1,18}'||c.code||'\M') order by length(line),line limit 1) t
  where i.fenced and u.url~'^https://' and security.course_relink_url_norm_v1(u.url) is distinct from security.course_relink_url_norm_v1(p_old_url) and security.provider_page_host_v1(c.provider_id,u.url)='own'
   and not exists(select from security.page_hosts_retired_v1() h where h.provider_id=c.provider_id and h.host=security.site_host_v1(u.url))
   and not security.page_refused_v1(c.id,u.url) and r.output->'text_truncated'='false'::jsonb
   and not exists(select from regexp_matches(u.url,'(?:^|[^0-9])((?:19|20)[0-9]{2})(?=[^0-9]|$)','g') y where y[1]<>p_year::text)
   and (u.url~('(^|[^0-9])'||p_year||'([^0-9]|$)') or r.output->>'title'~*('\m('||p_year||' (course|handbook|intake|entry)|course handbook '||p_year||')\M'))
   and not exists(select from regexp_matches(t.line,'\m([0-9]{6}[a-z0-9])\M','gi') other where upper(other[1])<>c.code)
   and not exists(select from regexp_matches(r.output->>'text','\mCRICOS(?: course)?(?: code)?[^[:alnum:]\n]{1,18}([0-9]{6}[a-z0-9])\M','gi') printed where upper(printed[1])<>c.code)
   and not exists(select from pipeline.manual_locks l where l.entity='course' and l.entity_id=c.id and l.field='course_url')
   and not exists(select from pipeline.layer4_review_items v where v.entity_type='course' and v.entity_id=c.id and v.field_code='official_course_url' and v.status='pending')
  order by e.source_url,e.captured_at desc,r.recorded_at desc,r.job_id
 ) select source_url,id,content_hash,job_id,line from receipts order by source_url
$fn$;
revoke all on function security.page_moved_proof_v1(uuid,text,int) from public,anon,authenticated,service_role;

-- Plan-only WIP. This file is outside the migration path while the numbered release is being allocated.
-- A provider-level relink firing is broader than a gap. This handler retains the one course, and
-- only recognises a verified native binding for the same current, retained page.
create table pipeline.page_moved_jobs (
 gap_id bigint primary key references pipeline.brain_gap_progress(gap_id),
 provider_id uuid not null references catalogue.providers(id), old_url text not null, edition int not null,
 course_id uuid references catalogue.courses(id), candidate_url text, evidence_id uuid references pipeline.evidence_artifacts(id),
 sha256 text check(sha256~'^[0-9a-f]{64}$'), reader_job uuid references pipeline.reader_job_manifests(job_id),
 bound_evidence_id uuid references pipeline.evidence_artifacts(id), planned_url text, capture_id uuid references pipeline.ondemand_crawls(id), text_job uuid references pipeline.reader_job_manifests(job_id),
 detail jsonb not null default '{}', updated_at timestamptz not null default now()
);
alter table pipeline.page_moved_jobs enable row level security;
revoke all on pipeline.page_moved_jobs from public,anon,authenticated,service_role;

-- Reuse a single course-specific address from the stored map, including a year-normalised
-- path only if the map actually returned that address. Never send a constructed URL.
create function security.page_moved_prepare_v1(p_gap bigint) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare j pipeline.page_moved_jobs; urls text[]; stored pipeline.evidence_artifacts; capture jsonb; request jsonb; state_now text;
begin
 select * into strict j from pipeline.page_moved_jobs where gap_id=p_gap for update;
 if j.planned_url is null then
  with mapped as (
   select f.url from pipeline.university_fetch_plans f where f.provider_id=j.provider_id and f.course_id=j.course_id and f.map_id is not null and f.kind='course'
   union select u.url from pipeline.university_site_maps m join pipeline.site_map_returns b on b.map_id=m.id cross join lateral unnest(b.urls) u(url)
    join catalogue.courses c on c.id=j.course_id where m.provider_id=j.provider_id and m.state='done'
    and (u.url~*('(^|[^a-z0-9])'||case when c.course_code~*'^[0-9]{6}[a-z0-9]$' then c.course_code else '(?!)' end||'([^a-z0-9]|$)')
      or regexp_replace(u.url,'([/&?=])(?:19|20)[0-9]{2}(?=[/&?.#]|$)','\1{edition}','g') =
         regexp_replace(j.old_url,'([/&?=])(?:19|20)[0-9]{2}(?=[/&?.#]|$)','\1{edition}','g'))
  ) select array_agg(url order by url) into urls from mapped where url~'^https://' and security.provider_page_host_v1(j.provider_id,url)='own'
    and security.course_relink_url_norm_v1(url)<>security.course_relink_url_norm_v1(j.old_url)
    and not security.page_refused_v1(j.course_id,url)
    and not exists(select from regexp_matches(url,'(?:^|[^0-9])((?:19|20)[0-9]{2})(?=[^0-9]|$)','g') y where y[1]<>j.edition::text);
  if cardinality(urls) is distinct from 1 then return jsonb_build_object('status','failed','reason','NO_UNIQUE_MAPPED_CAPTURE_TARGET','count',coalesce(cardinality(urls),0)); end if;
  update pipeline.page_moved_jobs set planned_url=urls[1],updated_at=now() where gap_id=p_gap returning * into j;
 end if;
 select * into stored from pipeline.evidence_artifacts where source_url=j.planned_url and mime_type='text/html' and storage_path is not null
  and content_hash~'^[0-9a-f]{64}$' and (valid_to is null or valid_to>now()) order by captured_at desc,id limit 1;
 if stored.id is null then
  if j.capture_id is null then
   select id into j.capture_id from pipeline.ondemand_crawls where provider_id=j.provider_id and page_url=j.planned_url
    and created_at>=now()-make_interval(days=>security.pipeline_num_v1('fetch.remap_days',30)::int) order by created_at desc limit 1;
   if j.capture_id is null then
    capture:=security.ondemand_page_capture_v2(j.provider_id,j.planned_url,'Moved course page '||p_gap,'mapping_build','direct_first',null);
    j.capture_id:=(capture->>'crawl_id')::uuid;
   end if;
   if j.capture_id is null then return jsonb_build_object('status','failed','reason','DIRECT_CAPTURE_REFUSED','detail',capture); end if;
   update pipeline.page_moved_jobs set capture_id=j.capture_id,updated_at=now() where gap_id=p_gap;
  end if;
  select state into state_now from pipeline.ondemand_crawls where id=j.capture_id;
  return jsonb_build_object('status',case when state_now in ('starting','running') then 'wait' else 'failed' end,'reason','DIRECT_CAPTURE_'||upper(coalesce(state_now,'MISSING')),'crawl_id',j.capture_id);
 end if;
 if exists(select from pipeline.reader_job_item_results r join pipeline.reader_job_items i using(job_id,evidence_id,route)
    where r.evidence_id=stored.id and r.evidence_sha256=stored.content_hash and r.route='page_text_v1' and r.status='ok' and i.fenced) then
  return jsonb_build_object('status','failed','reason','SIGNED_PAGE_HAS_NO_CURRENT_UNIQUE_COURSE_PROOF','evidence_id',stored.id); end if;
 if j.text_job is null then
  request:=public.svc_ondemand_submit_v1(j.provider_id,'page_text_v1',array[stored.id],'brain-page-moved',null,j.edition,'Exact course code check '||p_gap);
  if jsonb_typeof(request->'jobs') is distinct from 'array' or jsonb_array_length(request->'jobs')<>1 then raise exception 'Move text read refused'; end if;
  update pipeline.page_moved_jobs set text_job=(request#>>'{jobs,0}')::uuid,updated_at=now() where gap_id=p_gap returning * into j;
 end if;
 select state into state_now from pipeline.reader_jobs where id=j.text_job;
 return jsonb_build_object('status',case when state_now in ('done','failed','refused','stopped') then 'failed' else 'wait' end,'reason','SIGNED_COURSE_READ_'||upper(coalesce(state_now,'QUEUED')),'job_id',j.text_job);
end $fn$;
revoke all on function security.page_moved_prepare_v1(bigint) from public,anon,authenticated,service_role;

create function security.page_moved_step_v1(p_gap bigint,p_action text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare j pipeline.page_moved_jobs; g pipeline.gap_register; old_address text; ids uuid[]; found_urls text[]; proof record;
 verified record; bound pipeline.coverage_course_pages; retained pipeline.evidence_artifacts; recorded jsonb; fetching_method text;
 yr int:=extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int;
begin
 select * into strict g from pipeline.gap_register where id=p_gap;
 if g.provider_id is null then return jsonb_build_object('status','failed','reason','GAP_PROVIDER_MISSING'); end if;
 select * into j from pipeline.page_moved_jobs where gap_id=p_gap for update;
 if not found then
  if p_action<>'map' then return jsonb_build_object('status','failed','reason','OLD_ADDRESS_NOT_PINNED'); end if;
  if g.evidence ? 'crawl_id' then
    select c.page_url into old_address from pipeline.ondemand_crawls c where c.id=(g.evidence->>'crawl_id')::uuid and c.provider_id=g.provider_id;
  else
    select cp.url into old_address from pipeline.coverage_course_pages cp where cp.provider_id=g.provider_id and cp.course_id=(g.evidence->>'course_id')::uuid
     and cp.url=g.evidence->>'old_url';
  end if;
  if old_address is null then return jsonb_build_object('status','failed','reason','OLD_ADDRESS_UNVERIFIED'); end if;
  insert into pipeline.page_moved_jobs(gap_id,provider_id,old_url,edition) values(p_gap,g.provider_id,old_address,yr) on conflict do nothing;
  select * into strict j from pipeline.page_moved_jobs where gap_id=p_gap for update;
 end if;
 if p_action='map' then
  select array_agg(course_id order by course_id) into ids from security.page_moved_courses_v1(j.provider_id,j.old_url);
  if cardinality(ids) is distinct from 1 then return jsonb_build_object('status','failed','reason','OLD_ADDRESS_COURSE_UNBOUND_OR_AMBIGUOUS',
    'old_url',j.old_url,'distinct_courses',coalesce(cardinality(ids),0)); end if;
  if not exists(select from pipeline.university_fetch_plans where provider_id=j.provider_id and course_id=ids[1] and map_id is not null)
   and not exists(select from pipeline.university_site_maps m join pipeline.site_map_returns r on r.map_id=m.id where m.provider_id=j.provider_id and m.state='done' and cardinality(r.urls)>0) then
   return jsonb_build_object('status','failed','reason','NO_RETAINED_OWNED_COURSE_MAP','course_id',ids[1]); end if;
  update pipeline.page_moved_jobs set course_id=ids[1],updated_at=now() where gap_id=p_gap;
  return jsonb_build_object('status','advance','course_id',ids[1],'old_url',j.old_url);
 end if;
 if j.course_id is null then return jsonb_build_object('status','failed','reason','MISSING_COURSE'); end if;
 select array_agg(url order by url) into found_urls from security.page_moved_proof_v1(j.course_id,j.old_url,j.edition);
 if coalesce(cardinality(found_urls),0)=0 and p_action='course_code_filter' then return security.page_moved_prepare_v1(p_gap); end if;
 if cardinality(found_urls) is distinct from 1 then return jsonb_build_object('status','failed','reason','EXACT_SIGNED_CURRENT_COURSE_URL_NOT_UNIQUE',
   'course_id',j.course_id,'candidate_count',coalesce(cardinality(found_urls),0)); end if;
 select * into strict proof from security.page_moved_proof_v1(j.course_id,j.old_url,j.edition) where url=found_urls[1];
 if p_action='course_code_filter' then
  update pipeline.page_moved_jobs set candidate_url=proof.url,evidence_id=proof.evidence_id,sha256=proof.sha256,reader_job=proof.job_id,
    detail=jsonb_build_object('quote',proof.quote),updated_at=now() where gap_id=p_gap;
  return jsonb_build_object('status','advance','url',proof.url,'evidence_id',proof.evidence_id,'sha256',proof.sha256,'job_id',proof.job_id);
 end if;
 if p_action<>'course_relink' then raise exception 'Unknown moved-page action %',p_action; end if;
 if (j.candidate_url,j.evidence_id,j.sha256,j.reader_job) is distinct from (proof.url,proof.evidence_id,proof.sha256,proof.job_id) then
   return jsonb_build_object('status','failed','reason','MOVED_PAGE_PROOF_CHANGED'); end if;
 select * into bound from pipeline.coverage_course_pages cp where cp.course_id=j.course_id and cp.provider_id=j.provider_id for update;
 if not found then return jsonb_build_object('status','failed','reason','NO_NATIVE_BINDING'); end if;
 if bound.url is distinct from j.candidate_url then
  if bound.url is distinct from j.old_url or bound.basis='manual' or bound.leased_until>now() then
    return jsonb_build_object('status','failed','reason','ORIGINAL_BINDING_CHANGED_OR_LOCKED'); end if;
  if not security.coverage_identity_allowed(j.provider_id,'cricos_code','official_url') then
    return jsonb_build_object('status','failed','reason','COURSE_IDENTITY_GATE_REFUSED'); end if;
  if exists(select from pipeline.course_link_search s where s.course_id=j.course_id and s.state in ('queued','sent','found')) then
    return jsonb_build_object('status','wait','reason','NATIVE_RELINK_IN_FLIGHT'); end if;
  if exists(select from pipeline.page_refind r where r.course_id=j.course_id and r.state='open'
    and (r.old_url is distinct from j.old_url or r.new_domain is distinct from security.site_host_v1(j.candidate_url))) then
    return jsonb_build_object('status','wait','reason','DIFFERENT_OPEN_REFIND'); end if;
  select * into retained from pipeline.evidence_artifacts e where e.id=j.evidence_id and e.content_hash=j.sha256 and e.source_url=j.candidate_url
   and e.mime_type='text/html' and e.storage_path~'[.]html[.]gz$' and (e.valid_to is null or e.valid_to>now());
  if not found then return jsonb_build_object('status','failed','reason','ORIGINAL_HTML_BYTES_REQUIRED'); end if;
  if retained.source_id=security.coverage_sweep_source(j.provider_id) and retained.metadata->>'kind'='provider_course_page'
    and (retained.entity_id=j.course_id or retained.metadata->>'course_id'=j.course_id::text) and retained.metadata->>'identity_basis'='cricos_code' then
   fetching_method:=nullif(retained.metadata->>'fetched_via','');
  elsif exists(select from pipeline.ondemand_crawl_pages cp join pipeline.ondemand_crawls oc on oc.id=cp.crawl_id
    where oc.provider_id=j.provider_id and oc.requested_via='mapping_build' and oc.page_read='direct_first' and oc.state='done'
      and cp.evidence_id=retained.id and cp.sha256=retained.content_hash and cp.storage_path=retained.storage_path and cp.url=j.candidate_url
      and oc.page_url=j.candidate_url and oc.redirected_to is null and coalesce(oc.credits_used,0)=0) then
   fetching_method:='direct';
  end if;
  if fetching_method is null then return jsonb_build_object('status','failed','reason','CAPTURE_OR_NATIVE_PROVENANCE_MISSING','evidence_id',j.evidence_id); end if;
  -- A finished or different native request is another owner's history. Only reopen via its normal request path.
  if exists(select from pipeline.page_refind where course_id=j.course_id and state<>'open') then
    return jsonb_build_object('status','failed','reason','EXISTING_REFIND_REQUIRES_NEW_NATIVE_REQUEST'); end if;
  insert into pipeline.page_refind(course_id,provider_id,old_url,old_basis,new_domain,reason,state)
   values(j.course_id,j.provider_id,j.old_url,bound.basis,security.site_host_v1(j.candidate_url),'Retained CRICOS-verified current-edition course page','open')
   on conflict(course_id) do nothing;
  perform security.course_link_bind_v1(j.course_id,j.provider_id,j.candidate_url,'cricos_code_on_page');
  if not exists(select from pipeline.coverage_course_pages where course_id=j.course_id and provider_id=j.provider_id and url=j.candidate_url and status='bound') then
    raise exception 'Native course bind declined the pinned candidate'; end if;
  recorded:=public.svc_coverage_read_record(j.course_id,'read',case when retained.metadata->>'page_status'~'^[0-9]{3}$' then (retained.metadata->>'page_status')::int end,
    fetching_method,'cricos_code',retained.storage_path,j.sha256,jsonb_build_object('final_url',j.candidate_url,'reused_reader_job',j.reader_job,'original_evidence_id',j.evidence_id));
  -- The native reader may create its own source registration for the identical stored file.
  if not exists(select from pipeline.evidence_artifacts e where e.id=(recorded->>'evidence_id')::uuid and e.source_url=j.candidate_url
   and e.content_hash=retained.content_hash and e.storage_path=retained.storage_path
   and (e.entity_id=j.course_id or e.metadata->>'course_id'=j.course_id::text) and (e.valid_to is null or e.valid_to>now()))
   then raise exception 'Native reader did not bind the same official stored bytes'; end if;
  update pipeline.page_moved_jobs set bound_evidence_id=(recorded->>'evidence_id')::uuid,updated_at=now() where gap_id=p_gap returning * into j;
  update pipeline.page_refind set state='replaced',decided_at=now(),result_url=j.candidate_url
    where course_id=j.course_id and old_url=j.old_url and state='open' and new_domain=security.site_host_v1(j.candidate_url);
 end if;
 select cp.evidence_id,cp.identity_basis,cp.url into verified from pipeline.coverage_course_pages cp
 join pipeline.evidence_artifacts e on e.id=cp.evidence_id and e.content_hash=j.sha256 and e.source_url=j.candidate_url and e.storage_path is not null
 where cp.course_id=j.course_id and cp.provider_id=j.provider_id and cp.status='bound' and cp.read_status='read'
  and cp.identity_basis='cricos_code' and cp.url=j.candidate_url and cp.evidence_id=coalesce(j.bound_evidence_id,j.evidence_id);
 if found then return jsonb_build_object('status','solved','course_id',j.course_id,'old_url',j.old_url,'current_url',verified.url,
   'evidence_id',verified.evidence_id,'sha256',j.sha256,'identity_basis',verified.identity_basis); end if;
 return jsonb_build_object('status','wait','reason','EXACT_NATIVE_RELINK_RECEIPT_PENDING','course_id',j.course_id,'url',j.candidate_url);
end $fn$;
revoke all on function security.page_moved_step_v1(bigint,text) from public,anon,authenticated,service_role;

-- Only an edition path segment or an explicit handbook-year parameter is an old-year address.
create function security.page_moved_stale_edition_v1(p_url text,p_edition int) returns boolean
language sql immutable set search_path='' as $fn$
 select exists(select from regexp_matches(split_part(p_url,'#',1),
  '(?:/|[?&](?:year|handbook_year|academic_year)=)((?:19|20)[0-9]{2})(?=[/?&#.]|$)','gi') y
  where y[1]::int<p_edition)
 and not exists(select from regexp_matches(split_part(p_url,'#',1),
  '(?:/|[?&](?:year|handbook_year|academic_year)=)((?:19|20)[0-9]{2})(?=[/?&#.]|$)','gi') y
  where y[1]::int>=p_edition)
$fn$;
revoke all on function security.page_moved_stale_edition_v1(text,int) from public,anon,authenticated,service_role;

create function security.page_moved_sweep_v1() returns int
language plpgsql security definer set search_path='' as $fn$
declare yr int:=extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int;
 cap int:=security.pipeline_num_v1('brain.batch_size',20)::int; item record; flag bigint; gap bigint; proof jsonb; created int:=0;
begin
 if not pg_try_advisory_xact_lock(hashtextextended('page-moved-sweep',0)) then return 0; end if;
 for item in
  with priority as materialized (select provider_id,pos from security.course_relink_order_v1())
  select cp.course_id,cp.provider_id,cp.url,'old-course-url:'||yr||':'||cp.course_id||':'||md5(cp.url) signature from pipeline.coverage_course_pages cp
  join catalogue.courses c on c.id=cp.course_id and c.provider_id=cp.provider_id and c.lifecycle_status='active' and c.open_to_international
  join catalogue.providers p on p.id=c.provider_id and p.lifecycle_status='active'
  join ref.provider_types t on t.id=p.provider_type_id and t.code in ('university','university_college')
  join ref.countries country on country.id=p.country_id and country.iso_alpha2='AU'
  left join priority on priority.provider_id=p.id
  where cp.url~'^https?://' and security.page_moved_stale_edition_v1(cp.url,yr)
   and not exists(select from pipeline.gap_register g where g.gap_kind='d68_roadblock' and g.scope_kind='university'
    and g.scope_key=p.id::text and g.module='links' and g.source_key='old-course-url:'||yr||':'||cp.course_id||':'||md5(cp.url))
  order by priority.pos nulls last,cp.provider_id,cp.course_id limit cap
 loop
  proof:=jsonb_build_object('class_key','page_moved','course_id',item.course_id,'old_url',item.url,'edition',yr);
  gap:=security.engine_gap_open_v1('d68_roadblock','university',item.provider_id::text,item.provider_id,'links',proof,'brain-detector',item.signature);
  if exists(select from pipeline.brain_gap_progress where gap_id=gap) then continue; end if;
  insert into pipeline.enrichment_flags(entity,entity_key,provider_id,field,reason_code,reason,source,kind,evidence)
  values('course',item.course_id::text,item.provider_id,'official_course_url','page_moved','Coverage link points to an older teaching edition','brain-detector','soft',proof) returning id into flag;
  insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version)
  select gap,flag,'page_moved',version from pipeline.brain_playbooks where class_key='page_moved' and active;
  if not found then raise exception 'No active moved-page playbook'; end if;
  created:=created+1;
 end loop;
 return created;
end $fn$;
revoke all on function security.page_moved_sweep_v1() from public,anon,authenticated,service_role;
