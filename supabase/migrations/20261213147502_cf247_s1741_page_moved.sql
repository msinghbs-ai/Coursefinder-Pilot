-- Replaces: security.brain_governed_classes_v1(integer,text[]) adds the scoped moved-page executor and preserves the deployed fee, calendar and mapping routes.
-- Retires: nothing.
do $pre$ begin
 if md5(pg_get_functiondef('security.brain_governed_classes_v1(integer,text[])'::regprocedure)) is distinct from '6aa3261c2b2613a743632b4fa457b15b'
 then raise exception 'B-2 governed dispatcher predecessor changed'; end if;
end $pre$;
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
   and not exists(select from pipeline.manual_locks l where l.entity='course' and l.entity_id=c.id and l.field in ('all','official_url','course_url'))
   and not exists(select from pipeline.layer4_review_items v where v.entity_type='course' and v.entity_id=c.id and v.field_code='official_course_url' and v.status='pending')
  order by e.source_url,e.captured_at desc,r.recorded_at desc,r.job_id
 ) select source_url,id,content_hash,job_id,line from receipts order by source_url
$fn$;
revoke all on function security.page_moved_proof_v1(uuid,text,int) from public,anon,authenticated,service_role;

-- A moved-page execution retains its course, candidate and receipts across dispatcher ticks.
-- A provider-level relink firing is broader than a gap. This handler retains the one course, and
-- only recognises a verified native binding for the same current, retained page.
create table pipeline.page_moved_jobs (
 gap_id bigint primary key references pipeline.brain_gap_progress(gap_id),
 provider_id uuid not null references catalogue.providers(id), old_url text not null, edition int not null,
 course_id uuid references catalogue.courses(id), candidate_url text, evidence_id uuid references pipeline.evidence_artifacts(id),
 sha256 text check(sha256~'^[0-9a-f]{64}$'), reader_job uuid references pipeline.reader_job_manifests(job_id),
 bound_evidence_id uuid references pipeline.evidence_artifacts(id), planned_url text, capture_id uuid references pipeline.ondemand_crawls(id), text_job uuid references pipeline.reader_submissions(job_id),
 detail jsonb not null default '{}', updated_at timestamptz not null default now(), map_id uuid references pipeline.university_site_maps(id)
);
alter table pipeline.page_moved_jobs enable row level security;
revoke all on pipeline.page_moved_jobs from public,anon,authenticated,service_role;

-- Reuse a single course-specific address from the stored map, including a year-normalised
-- path only if the map actually returned that address. Never send a constructed URL.
create function security.page_moved_prepare_v1(p_gap bigint) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare j pipeline.page_moved_jobs; pattern text; urls text[]; stored pipeline.evidence_artifacts; capture jsonb; request jsonb; state_now text;
begin
 select * into strict j from pipeline.page_moved_jobs where gap_id=p_gap for update;
 if j.planned_url is null then
  select b.blocks->>'url_pattern' into pattern from pipeline.mapping_builds b where b.provider_id=j.provider_id and b.edition=j.edition
   and nullif(b.blocks->>'url_pattern','') is not null and jsonb_typeof(b.proofs#>'{derive_url_pattern,evidence}')='array'
   and jsonb_array_length(b.proofs#>'{derive_url_pattern,evidence}')>=security.pipeline_num_v1('mapping.pattern_min_hits',2)
   order by b.last_work_at desc,b.gap_id desc limit 1;
  with mapped as (
   select f.url from pipeline.university_fetch_plans f where f.provider_id=j.provider_id and f.course_id=j.course_id and f.map_id is not null and f.kind='course'
   union select u.url from pipeline.university_site_maps m join pipeline.site_map_returns b on b.map_id=m.id cross join lateral unnest(b.urls) u(url)
    join catalogue.courses c on c.id=j.course_id where m.provider_id=j.provider_id and m.state='done'
    and (u.url~*('(^|[^a-z0-9])'||case when c.course_code~*'^[0-9]{6}[a-z0-9]$' then c.course_code else '(?!)' end||'([^a-z0-9]|$)')
      or regexp_replace(u.url,'([/&?=])(?:19|20)[0-9]{2}(?=[/&?.#]|$)','\1{edition}','g') =
         regexp_replace(j.old_url,'([/&?=])(?:19|20)[0-9]{2}(?=[/&?.#]|$)','\1{edition}','g'))
  ) select array_agg(url order by url) into urls from mapped where (pattern is null or url~pattern) and url~'^https://' and security.provider_page_host_v1(j.provider_id,url)='own'
    and security.course_relink_url_norm_v1(url)<>security.course_relink_url_norm_v1(j.old_url)
    and not security.page_refused_v1(j.course_id,url)
    and not exists(select from regexp_matches(url,'(?:^|[^0-9])((?:19|20)[0-9]{2})(?=[^0-9]|$)','g') y where y[1]<>j.edition::text);
  if cardinality(urls) is distinct from 1 then return jsonb_build_object('status','failed','reason','NO_UNIQUE_MAPPED_CAPTURE_TARGET','count',coalesce(cardinality(urls),0)); end if;
  update pipeline.page_moved_jobs set planned_url=urls[1],updated_at=now() where gap_id=p_gap returning * into j;
 end if;
 select * into stored from pipeline.evidence_artifacts where source_url=j.planned_url and coalesce(pipeline.evidence_provider_v1(entity_id,metadata,id),j.provider_id)=j.provider_id and mime_type='text/html' and storage_path is not null
  and content_hash~'^[0-9a-f]{64}$' and (valid_to is null or valid_to>now()) order by captured_at desc,id limit 1;
 if stored.id is null then
  if j.capture_id is null then
   select id into j.capture_id from pipeline.ondemand_crawls where provider_id=j.provider_id and page_url=j.planned_url
    and created_at>=now()-make_interval(days=>security.pipeline_num_v1('fetch.remap_days',30)::int) order by created_at desc limit 1;
   if j.capture_id is null then
    if not security.small_provider_budget_room_v1(security.pipeline_num_v1('ondemand.scrape_worst_credits',5),0) then
     return jsonb_build_object('status','wait','reason','CAPTURE_RESERVATION_UNAVAILABLE'); end if;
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

-- D74's signed field result can lack a course key. Resolve only a unique printed
-- registration on the exact retained, mapped page. Keep unresolved observations visible.
create function security.page_moved_held_identity_v1(p_provider uuid,p_evidence uuid,p_year int)
returns table(reason text,course_id uuid,url text,evidence_id uuid,sha256 text,job_id uuid,quote text)
language sql stable security definer set search_path='' as $fn$
 with held as materialized (
  select distinct b.job_id,d.sha256,d.course_id from pipeline.d74_field_batches b
  join pipeline.d74_row_dispositions d on d.batch_id=b.id
  where b.provider_id=p_provider and b.reporting_year=p_year and d.evidence_id=p_evidence and d.reason='OFFICIAL_COURSE_BINDING_MISSING'
 ), page as materialized (
  select e.*, t.job_id text_job,t.output->>'text' printed,t.output->>'title' title from pipeline.evidence_artifacts e
  left join lateral (select r.job_id,r.output from pipeline.reader_job_item_results r join pipeline.reader_job_items i on (i.job_id,i.evidence_id,i.route)=(r.job_id,r.evidence_id,r.route)
    where r.evidence_id=e.id and r.evidence_sha256=e.content_hash and r.route='page_text_v1' and r.status='ok' and i.fenced
      and r.output->'text_truncated'='false'::jsonb order by r.recorded_at desc,r.job_id limit 1)t on true
  where e.id=p_evidence and exists(select from held)
 ), codes as (
  select distinct upper(m.code[1]) code,ln.line from page p cross join lateral regexp_split_to_table(p.printed,E'\n') ln(line)
  cross join lateral regexp_matches(ln.line,'\mCRICOS(?: course)?(?: code)?[^[:alnum:]\n]{1,18}([0-9]{6}[a-z0-9])\M','gi') m(code)
 ), key as (
  select case when count(distinct code)=1 then min(code) end code,min(line) quote from codes
 ), matches as (
  select distinct c.id from catalogue.course_registrations r join catalogue.courses c on c.id=r.course_id cross join key k
   where c.provider_id=p_provider and c.lifecycle_status='active' and c.open_to_international and lower(r.scheme)='cricos'
    and upper(btrim(r.registration_code))=k.code and r.status='active'
    and (r.valid_from is null or r.valid_from<=make_date(p_year,12,31)) and (r.valid_to is null or r.valid_to>=make_date(p_year,1,1))
 ), candidate as (
  select case when count(*)=1 then (array_agg(id))[1] end id from matches
 )
 select case
  when p.storage_path is null or p.content_hash!~'^[0-9a-f]{64}$' or (p.valid_to is not null and p.valid_to<=now())
    or exists(select from held h where h.sha256 is distinct from p.content_hash) then 'HELD_EVIDENCE_CHANGED'
  when p.source_url!~'^https://' or security.provider_page_host_v1(p_provider,p.source_url) is distinct from 'own' then 'OFFICIAL_HOST_REQUIRED'
  when p.source_url~*'([?&#/])(studentType|audience|student_type)=(dom|domestic|local)([&#/]|$)' then 'DOMESTIC_COURSE_VIEW'
  when not exists(select from pipeline.university_fetch_plans f where f.provider_id=p_provider and f.map_id is not null and f.kind='course' and f.url=p.source_url)
    and not exists(select from pipeline.university_site_maps m join pipeline.site_map_returns s on s.map_id=m.id
      where m.provider_id=p_provider and m.state='done' and p.source_url=any(s.urls)) then 'EXACT_RETAINED_URL_NOT_MAPPED'
  when p.text_job is null then 'SIGNED_PAGE_TEXT_MISSING'
  when k.code is null or exists(select from codes c cross join lateral regexp_matches(c.line,'\m([0-9]{6}[a-z0-9])\M','gi') other where upper(other[1])<>k.code) then 'NO_UNIQUE_PRINTED_CRICOS'
  when c.id is null or exists(select from held h where h.course_id is not null and h.course_id<>c.id) then 'NO_UNIQUE_REGISTERED_COURSE'
  when exists(select from held h join pipeline.reader_job_item_results r on r.job_id=h.job_id and r.evidence_id=p.id
    where nullif(r.output->>'cricos','') is not null and upper(btrim(r.output->>'cricos'))<>k.code) then 'CONFLICTING_READER_CRICOS'
  when exists(select from regexp_matches(p.source_url,'(?:^|[^0-9])((?:19|20)[0-9]{2})(?=[^0-9]|$)','g') y where y[1]<>p_year::text)
    or not coalesce(p.source_url~('(^|[^0-9])'||p_year||'([^0-9]|$)') or p.title~*('\m('||p_year||' (course|handbook|intake|entry)|course handbook '||p_year||')\M'),false) then 'CURRENT_EDITION_UNPROVED'
  when not exists(select from held h join pipeline.reader_job_item_results r on r.job_id=h.job_id and r.evidence_id=p.id
   join pipeline.reader_job_items i on (i.job_id,i.evidence_id,i.route)=(r.job_id,r.evidence_id,r.route)
   where r.route='fields_v1' and r.evidence_sha256=p.content_hash and r.status='ok' and i.fenced and r.output->'international_view'='true'::jsonb)
    then 'INTERNATIONAL_VIEW_UNPROVED'
  when security.page_refused_v1(c.id,p.source_url) or exists(select from security.page_hosts_retired_v1() h where h.provider_id=p_provider and h.host=security.site_host_v1(p.source_url))
    then 'REFUSED_COURSE_PAGE'
  else 'EXACT_HELD_COURSE' end,c.id,p.source_url,p.id,p.content_hash,p.text_job,k.quote
 from page p cross join key k cross join candidate c
$fn$;
revoke all on function security.page_moved_held_identity_v1(uuid,uuid,int) from public,anon,authenticated,service_role;

-- A coverage binding alone is invisible to D74. Read back the exact active official course link at this URL.
create function security.page_moved_official_v1(p_gap bigint) returns jsonb language plpgsql security definer set search_path='' as $fn$
declare j pipeline.page_moved_jobs; ev pipeline.evidence_artifacts; link catalogue.course_links; event bigint; quality text; newest text; publish jsonb; result jsonb;
begin
 select * into strict j from pipeline.page_moved_jobs where gap_id=p_gap for update;
 perform 1 from catalogue.courses where id=j.course_id and provider_id=j.provider_id and lifecycle_status='active' and open_to_international for update;
 if not found then return jsonb_build_object('status','failed','reason','COURSE_NO_LONGER_IN_SCOPE'); end if;
 if j.detail ? 'held_evidence' then
   -- A retained D74 field page has its own evidence chain, even when coverage points to a different URL.
   select e.* into ev from security.page_moved_held_identity_v1(j.provider_id,j.evidence_id,j.edition) h
    join pipeline.evidence_artifacts e on e.id=h.evidence_id
    where h.reason='EXACT_HELD_COURSE' and (h.course_id,h.url,h.sha256,h.job_id)=(j.course_id,j.candidate_url,j.sha256,j.reader_job);
 else
 select e.* into ev from pipeline.coverage_course_pages cp join pipeline.evidence_artifacts e on e.id=cp.evidence_id
 where cp.course_id=j.course_id and cp.provider_id=j.provider_id and cp.url=j.candidate_url and cp.status='bound' and cp.read_status='read'
   and cp.identity_basis='cricos_code' and e.content_hash=j.sha256 and e.source_url=cp.url and e.storage_path is not null
   and (e.valid_to is null or e.valid_to>now());
 end if;
 if ev.id is null or security.provider_page_host_v1(j.provider_id,j.candidate_url) is distinct from 'own' then return jsonb_build_object('status','failed','reason','NATIVE_OFFICIAL_BINDING_REQUIRED'); end if;
 if exists(select from pipeline.manual_locks l where l.entity='course' and l.entity_id=j.course_id and l.field in ('all','official_url','course_url'))
 or exists(select from pipeline.layer4_review_items v where v.entity_type='course' and v.entity_id=j.course_id and v.field_code='official_course_url' and v.status='pending')
 or not coalesce(security.coverage_identity_allowed(j.provider_id,'cricos_code','official_url'),false)
 or security.layer4_entity_or_parent_blocked('course',j.course_id,'operational') then return jsonb_build_object('status','failed','reason','COURSE_LINK_LOCKED'); end if;
 select l.* into link from catalogue.course_links l where l.course_id=j.course_id and l.url=j.candidate_url and l.link_type in ('official','official_course')
 order by (l.status='active') desc,l.id limit 1 for update;
 event:=(j.detail->>'link_receipt')::bigint;
 if found and link.status='active' and event is null then
   return jsonb_build_object('status','solved','course_id',j.course_id,'current_url',j.candidate_url,'course_link_id',link.id,'unchanged',true,'evidence_id',ev.id); end if;
 if link.id is not null and link.status is distinct from 'active' then return jsonb_build_object('status','failed','reason','EXISTING_LINK_INACTIVE'); end if;
 select validator_md5 into quality from pipeline.pilot_write_validator_qualifications where verdict='pass' order by id desc limit 1;
 if quality is distinct from security.pilot_write_validator_md5_v1() then return jsonb_build_object('status','wait','reason','VALIDATOR_QUALIFICATION_REQUIRED'); end if;
 if event is null then
   -- This native writer marks the link international. Require either the signed reader's international-view
   -- flag or an explicit unambiguous international course heading on the retained edition page.
   if not exists(select from pipeline.reader_job_item_results r join pipeline.reader_job_items it on (it.job_id,it.evidence_id,it.route)=(r.job_id,r.evidence_id,r.route)
      where r.evidence_id=j.evidence_id and r.evidence_sha256=j.sha256 and r.status='ok' and it.fenced and
        ((r.route='fields_v1' and r.output->'international_view'='true'::jsonb) or (r.route='page_text_v1' and r.job_id=j.reader_job and
          r.output->>'title'~*'\minternational (student|course|applicant)s?\M' and r.output->>'title'!~*'\m(domestic|local)\M'))) then
     return jsonb_build_object('status','failed','reason','INTERNATIONAL_LINK_VIEW_UNPROVED'); end if;
   result:=security.coverage_apply_course_v1(j.course_id,ev.source_id,ev.id,j.candidate_url,j.sha256,jsonb_build_object('course_url',j.candidate_url));
   if result->>'links_applied' is distinct from '1' then return jsonb_build_object('status','failed','reason','OFFICIAL_LINK_WRITER_HELD','writer',result); end if;
   select * into strict link from catalogue.course_links where course_id=j.course_id and url=j.candidate_url and link_type='official_course' and status='active';
   insert into pipeline.admin_control_events(area,action,target,detail) values('ondemand_pilot','pilot_write_v1',link.id::text,
    jsonb_build_object('contract','pilot_write_v1','lane','BUILD','by','page_moved','field','official_url','table','catalogue.course_links',
     'row_id',link.id,'course_id',j.course_id,'provider_id',j.provider_id,'source_id',ev.source_id,'quote',j.detail->>'quote',
     'write','insert','reason','Signed current-edition course CRICOS from the stored official map','before',null,'after',to_jsonb(link),
     'evidence',jsonb_build_object('id',ev.id,'url',ev.source_url,'sha256',ev.content_hash,'storage_path',ev.storage_path),
     'reversible',true,'reverse',jsonb_build_object('status','inactive'))) returning id into event;
   update pipeline.page_moved_jobs set detail=detail||jsonb_build_object('link_receipt',event),updated_at=now() where gap_id=p_gap;
 elsif link.id is null then return jsonb_build_object('status','failed','reason','PREVIOUS_LINK_DISAPPEARED','receipt',event); end if;
 if coalesce((j.detail#>>'{publication,acknowledged}')::int,0)<>1 then
   if not pg_try_advisory_xact_lock(hashtext('cf247:search_course_documents_writer')) then return jsonb_build_object('status','wait','reason','PUBLISHER_BUSY'); end if;
   publish:=security.gdam_publish_v1(array[j.course_id],'courses','official_url');
   update pipeline.page_moved_jobs set detail=detail||jsonb_build_object('publication',publish),updated_at=now() where gap_id=p_gap;
   if publish->>'acknowledged' is distinct from '1' then return jsonb_build_object('status','wait','reason','PUBLICATION_PENDING','receipt',event); end if;
 end if;
 perform security.pilot_write_validate_v1(event,0,true);
 select o.state into newest from pipeline.pilot_write_outcomes o where o.receipt_event_id=event order by o.id desc limit 1;
 return jsonb_build_object('status',case newest when 'valid' then 'solved' when 'invalid' then 'failed' else 'wait' end,
   'validator_state',newest,'receipt',event,'course_id',j.course_id,'current_url',j.candidate_url,'course_link_id',link.id,'evidence_id',ev.id);
end $fn$;
revoke all on function security.page_moved_official_v1(bigint) from public,anon,authenticated,service_role;

create function security.page_moved_step_v1(p_gap bigint,p_action text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare j pipeline.page_moved_jobs; g pipeline.gap_register; old_address text; ids uuid[]; found_urls text[]; proof record;
 verified record; bound pipeline.coverage_course_pages; retained pipeline.evidence_artifacts; recorded jsonb; fetching_method text; root text; mapped pipeline.university_site_maps; submitted jsonb;
 yr int:=extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int;
begin
 select * into strict g from pipeline.gap_register where id=p_gap;
 if g.provider_id is null then return jsonb_build_object('status','failed','reason','GAP_PROVIDER_MISSING'); end if;
 select * into j from pipeline.page_moved_jobs where gap_id=p_gap for update;
 if g.evidence ? 'held_evidence' then
  select * into proof from security.page_moved_held_identity_v1(g.provider_id,(g.evidence->>'held_evidence')::uuid,yr);
  if not found then return jsonb_build_object('status','failed','reason','D74_HELD_EVIDENCE_MISSING'); end if;
  if proof.reason='SIGNED_PAGE_TEXT_MISSING' and p_action='map' then
   -- A deterministic read of existing bytes. Reuse another lane's matching manifest at every state.
   perform pg_advisory_xact_lock(hashtextextended('retained-page-text:'||proof.evidence_id,0));
   select m.job_id,coalesce(r.state,'queued') state into verified from pipeline.reader_job_manifests m
    left join pipeline.reader_jobs r on r.id=m.job_id where m.route='page_text_v1'
    and m.items @> jsonb_build_array(jsonb_build_object('evidence_id',proof.evidence_id,'sha256',proof.sha256))
    order by m.created_at desc,m.job_id limit 1;
   if found then
    return jsonb_build_object('status',case when verified.state in ('done','failed','refused','stopped') then 'failed' else 'wait' end,
     'reason','RETAINED_COURSE_TEXT_'||upper(verified.state),'job_id',verified.job_id,'evidence_id',proof.evidence_id);
   end if;
   submitted:=public.svc_ondemand_submit_v1(g.provider_id,'page_text_v1',array[proof.evidence_id],'brain-page-moved',null,yr,
     'Signed text of retained D74 course evidence for gap '||p_gap);
   if jsonb_typeof(submitted->'jobs') is distinct from 'array' or jsonb_array_length(submitted->'jobs')<>1 then
    raise exception 'Signed held course text submission refused'; end if;
   return jsonb_build_object('status','wait','reason','RETAINED_COURSE_TEXT_REQUESTED','job_id',submitted#>>'{jobs,0}','evidence_id',proof.evidence_id);
  end if;
  if proof.reason<>'EXACT_HELD_COURSE' then return jsonb_build_object('status','failed','reason',proof.reason,'evidence_id',proof.evidence_id); end if;
  if p_action='map' then
   insert into pipeline.page_moved_jobs(gap_id,provider_id,old_url,edition,course_id,candidate_url,evidence_id,sha256,reader_job,detail)
   values(p_gap,g.provider_id,proof.url,yr,proof.course_id,proof.url,proof.evidence_id,proof.sha256,proof.job_id,
    jsonb_build_object('held_evidence',proof.evidence_id,'quote',proof.quote)) on conflict(gap_id) do nothing;
   return jsonb_build_object('status','advance','evidence_id',proof.evidence_id,'url',proof.url);
  end if;
  if j.gap_id is null or (j.course_id,j.candidate_url,j.evidence_id,j.sha256,j.reader_job) is distinct from
     (proof.course_id,proof.url,proof.evidence_id,proof.sha256,proof.job_id) then
   return jsonb_build_object('status','failed','reason','D74_HELD_IDENTITY_CHANGED'); end if;
  if p_action='course_code_filter' then return jsonb_build_object('status','advance','course_id',proof.course_id,'quote',proof.quote); end if;
  if p_action='course_relink' then return security.page_moved_official_v1(p_gap); end if;
  raise exception 'Unknown held-page action %',p_action;
 end if;
 if j.gap_id is null then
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
   perform pg_advisory_xact_lock(hashtextextended('page-moved-map:'||j.provider_id,0));
   select * into mapped from pipeline.university_site_maps where provider_id=j.provider_id and
     (id=j.map_id or j.map_id is null) order by (id=j.map_id) desc,started_at desc limit 1;
   if mapped.id is not null then
     return jsonb_build_object('status',case when mapped.state='starting' then 'wait' else 'failed' end,'reason','OFFICIAL_MAP_'||upper(mapped.state),'map',mapped.id); end if;
   select website into root from catalogue.providers where id=j.provider_id;
   if root is null or security.provider_page_host_v1(j.provider_id,root) is distinct from 'own' then
     return jsonb_build_object('status','failed','reason','REGISTERED_OWNED_ROOT_REQUIRED'); end if;
   if not security.small_provider_budget_room_v1(1,0) then return jsonb_build_object('status','wait','reason','MAP_BUDGET_HELD'); end if;
   submitted:=security.ondemand_site_map_v2(j.provider_id,security.site_host_v1(root),null,'D68 moved-page official map '||p_gap,'claude_session',null);
   if submitted->>'map_id' is null then return jsonb_build_object('status','failed','reason','MAP_REFUSED','receipt',submitted); end if;
   update pipeline.page_moved_jobs set map_id=(submitted->>'map_id')::uuid where gap_id=p_gap;
   return jsonb_build_object('status','wait','reason','OFFICIAL_MAP_PENDING','map',submitted->'map_id'); end if;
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
 if found then return security.page_moved_official_v1(p_gap); end if;
 return jsonb_build_object('status','wait','reason','EXACT_NATIVE_RELINK_RECEIPT_PENDING','course_id',j.course_id,'url',j.candidate_url);
end $fn$;
revoke all on function security.page_moved_step_v1(bigint,text) from public,anon,authenticated,service_role;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values('pipeline','relink.gap_provider_order','Priority course-link repairs','Prioritise registered providers with D74 official-link binding holds. Other eligible providers follow in the native relink order.','text',
 '["4f86e09a-557c-4544-a0a3-3eb5dc8468a9","1719c3ba-1ddf-483e-935e-c750124ba99c","dce54a01-39c1-4bdf-877d-b67da3afc81e","fe6af182-f5ca-4a3c-bfb4-b0773ff1b113","fac03540-a412-4c76-a5ab-cd338d7760db","739948f6-6338-4ee9-8d0c-a8c8e953c29d","de6d32b0-f91b-4dd0-a3da-a542f1aba5f2"]',
 null,null,'providers',9172,'Workflow','security.page_moved_sweep_v1','COORD-318');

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
  with priority as materialized (select provider_id,pos from security.course_relink_order_v1()),
  candidates as (
  select distinct d.course_id,b.provider_id,e.source_url as url,'d74-binding:'||yr||':'||e.id signature,e.id as held_evidence
   from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id=d.batch_id join pipeline.evidence_artifacts e on e.id=d.evidence_id
   where b.reporting_year=yr and d.reason='OFFICIAL_COURSE_BINDING_MISSING'
   and not exists(select from catalogue.course_links l where l.course_id=d.course_id and l.url=e.source_url and l.status='active' and l.link_type in ('official','official_course'))
  union all
  select cp.course_id,cp.provider_id,cp.url,'old-course-url:'||yr||':'||cp.course_id||':'||md5(cp.url) signature,null::uuid from pipeline.coverage_course_pages cp
  join catalogue.courses c on c.id=cp.course_id and c.provider_id=cp.provider_id and c.lifecycle_status='active' and c.open_to_international
  join catalogue.providers p on p.id=c.provider_id and p.lifecycle_status='active'
  join ref.provider_types t on t.id=p.provider_type_id and t.code in ('university','university_college')
  join ref.countries country on country.id=p.country_id and country.iso_alpha2='AU'
  where cp.url~'^https?://' and security.page_moved_stale_edition_v1(cp.url,yr)
  ), awaiting as (select distinct on (wave.pos,priority.pos,c.provider_id,(c.held_evidence is null),c.signature)
    wave.pos as wave_rank,priority.pos as native_rank,
    c.course_id,c.provider_id,c.url,c.signature,c.held_evidence
  from candidates c left join priority on priority.provider_id=c.provider_id
  left join lateral (select min(pos) pos from jsonb_array_elements_text(security.toolset_setting('pipeline','relink.gap_provider_order'))
    with ordinality ranks(id,pos) where ranks.id=c.provider_id::text) wave on true
  where not exists(select from pipeline.gap_register g where g.gap_kind='d68_roadblock' and g.scope_kind='university'
    and g.scope_key=c.provider_id::text and g.module='links' and g.source_key=c.signature)
  order by wave.pos nulls last,priority.pos nulls last,c.provider_id,(c.held_evidence is null),c.signature
  ), ranked as (
   select a.*,row_number() over(partition by a.provider_id order by (a.held_evidence is null),a.signature) as provider_turn from awaiting a
  ) select * from ranked order by (coalesce(wave_rank,2147483647)>2),provider_turn,wave_rank nulls last,native_rank nulls last,provider_id limit cap
 loop
  proof:=jsonb_build_object('class_key','page_moved','course_id',item.course_id,'old_url',item.url,'edition',yr);
  if item.held_evidence is not null then proof:=proof||jsonb_build_object('held_evidence',item.held_evidence); end if;
  gap:=security.engine_gap_open_v1('d68_roadblock','university',item.provider_id::text,item.provider_id,'links',proof,'brain-detector',item.signature);
  if exists(select from pipeline.brain_gap_progress where gap_id=gap) then continue; end if;
  insert into pipeline.enrichment_flags(entity,entity_key,provider_id,field,reason_code,reason,source,kind,evidence)
  values(case when item.held_evidence is not null then 'evidence_artifact' else 'course' end,coalesce(item.held_evidence,item.course_id)::text,item.provider_id,'official_course_url','page_moved',case when item.held_evidence is null then 'Coverage link points to an older teaching edition' else 'D74 retained evidence needs an exact active official course link' end,'brain-detector','soft',proof)
  on conflict(entity,entity_key,field,reason_code) do nothing returning id into flag;
  if flag is null then
   select id into strict flag from pipeline.enrichment_flags f where f.entity=case when item.held_evidence is not null then 'evidence_artifact' else 'course' end
     and f.entity_key=coalesce(item.held_evidence,item.course_id)::text and f.field='official_course_url' and f.reason_code='page_moved';
  end if;
  insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version)
  select gap,flag,'page_moved',version from pipeline.brain_playbooks where class_key='page_moved' and active;
  if not found then raise exception 'No active moved-page playbook'; end if;
  created:=created+1;
 end loop;
 return created;
end $fn$;
revoke all on function security.page_moved_sweep_v1() from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION security.brain_governed_classes_v1(p_limit integer, p_classes text[])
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
  if p_classes is null or p_classes && array['fee_year_missing','fee_schedule_source_missing','fee_list_missing'] then
    perform security.brain_fee_schedule_cohort_v1();
  end if;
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
         or (a.class_key='page_moved' and r.execution_mode='registered_service' and
          ((step.action_kind='map' and r.toolset_key='firecrawl' and r.target='security.ondemand_site_map_v1(uuid,text[],text,text,uuid)'::regprocedure)
            or (step.action_kind in ('course_code_filter','course_relink') and r.toolset_key='pipeline' and r.target='security.page_moved_step_v1(bigint,text)'::regprocedure)) and (step.action_kind,step.success_test) in
             (('map','official_map_available'),('course_code_filter','one_exact_course_code'),('course_relink','bound_url_verified')))
         or (a.class_key='mapping_incomplete' and r.execution_mode='registered_service'
          and step.action_kind=any(array['fetch_planned','derive_url_pattern','derive_intl_view','mine_patterns','calendar_lookup','fee_schedule_lookup','save_draft','qualify_by_row'])
          and step.success_test=step.action_kind||'_receipt')
         or (a.class_key='calendar_missing' and r.execution_mode='registered_service'
           and r.target='security.calendar_gap_step_v1(bigint,text)'::regprocedure
           and step.action_kind in ('calendar_official_source_lookup','calendar_stored_read','calendar_read','calendar_qualify')
           and step.success_test=step.action_kind||'_receipt')
          or (a.class_key in ('fee_year_missing','fee_schedule_source_missing','fee_list_missing')
            and r.execution_mode='registered_service'
            and (step.action_kind,step.success_test) in (
              ('year_context_read','fee_year_and_basis_proven'),('schedule_preview','official_cricos_schedule_previewed'),
              ('registration_row','exact_schedule_source_qualified'),('schedule_apply','qualified_schedule_applied')))
          or (a.class_key='hold_rate' and r.execution_mode='registered_service'
            and r.target='security.d74_hold_cohort_read_v1(bigint)'::regprocedure
            and (step.action_kind,step.success_test)=('hold_cohort_read','exact_d74_stopped_batch_read')))
        and not exists(select from pipeline.recovery_actions e where e.rule_key='brain_stall_observe'
          and e.scope_key=a.gap_id::text and e.result->>'position'=step.position::text and e.result->>'outcome'='advance')
      order by step.position limit 1
    ) s on true
    where a.state='queued' and (p_classes is null or a.class_key=any(p_classes)) and a.next_at<=now() and (s.position is not null
      or a.class_key in ('plan_gate_failure','qualification_dispatch_blocked','mapping_incomplete','calendar_missing','page_moved')
      or (a.class_key='stall' and not exists (
        select from pipeline.brain_playbook_steps step where (step.class_key,step.version)=(a.class_key,a.version)
          and step.enabled and (step.action_kind,step.success_test)=('observe_dispatcher','dispatch_progress'))))
    order by a.next_at,a.gap_id limit least(p_limit,200) for update of a skip locked
  loop
    started:=clock_timestamp();
    if item.action_kind='playbook_step_disabled' then
      observation:=jsonb_build_object('status','failed','reason','PLAYBOOK_STEP_DISABLED_OR_EXHAUSTED');
    elsif item.class_key='page_moved' then
      begin
        observation:=security.page_moved_step_v1(item.gap_id,item.action_kind);
      exception when others then
        observation:=jsonb_build_object('status','failed','reason','PAGE_MOVED_EXECUTOR_ERROR','sqlstate',sqlstate,'detail',left(sqlerrm,300));
      end;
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
    elsif item.action_kind in ('year_context_read','schedule_preview','registration_row','schedule_apply') then
      begin
        observation:=security.brain_fee_schedule_step_v1(item.gap_id,item.action_kind);
      exception when others then
        observation:=jsonb_build_object('status','failed','reason','FEE_SCHEDULE_EXECUTOR_ERROR',
          'sqlstate',sqlstate,'detail',left(sqlerrm,300));
      end;
    elsif item.action_kind='hold_cohort_read' then
      observation:=security.d74_hold_cohort_read_v1(item.gap_id);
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
      when 'wait' then case when now()<(case when item.class_key in ('mapping_incomplete','calendar_missing','page_moved') then coalesce(wait_since,now()) else item.opened_at end)+make_interval(mins=>wait_minutes) then 'wait' else 'exception' end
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

update pipeline.brain_action_routes set target='security.page_moved_step_v1(bigint,text)'::regprocedure,
 execution_mode='registered_service' where toolset_key='pipeline' and action_kind in ('course_code_filter','course_relink');
update pipeline.brain_playbooks set active=true where class_key='page_moved' and version=1
 and not exists(select from pipeline.brain_playbooks other where other.class_key='page_moved' and other.version<>1 and other.active);
update pipeline.brain_playbook_steps set enabled=true where class_key='page_moved' and version=1
 and version=(select version from pipeline.brain_playbooks where class_key='page_moved' and active)
 and (action_kind,success_test) in (('map','official_map_available'),('course_code_filter','one_exact_course_code'),('course_relink','bound_url_verified'));
do $registered$ begin
 if (select count(*) from pipeline.brain_playbook_steps s join pipeline.brain_action_routes r using(action_kind,toolset_key) join pipeline.brain_playbooks b using(class_key,version)
  where s.class_key='page_moved' and b.active and s.enabled and ((s.action_kind='map' and r.target='security.ondemand_site_map_v1(uuid,text[],text,text,uuid)'::regprocedure)
    or (s.action_kind in ('course_code_filter','course_relink') and r.target='security.page_moved_step_v1(bigint,text)'::regprocedure)))<>3 then raise exception 'B-2 registration incomplete'; end if;
end $registered$;
do $cadence$ declare cmd text;
begin
 update pipeline.rollup_targets set call_sql=replace(call_sql,$old$array['calendar_missing','mapping_incomplete']$old$,$new$array['calendar_missing','mapping_incomplete','page_moved']$new$),
 call_md5=md5(replace(call_sql,$old$array['calendar_missing','mapping_incomplete']$old$,$new$array['calendar_missing','mapping_incomplete','page_moved']$new$))
 where target_code='university-evidence-steps' and enabled and call_sql like '%calendar_missing%mapping_incomplete%'
 and strpos(call_sql,$old$array['calendar_missing','mapping_incomplete']$old$)>0 returning call_sql into cmd;
 if cmd is null then raise exception 'University evidence cadence changed'; end if;
end $cadence$;
insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,note)
select 'page-moved-daily',null,'select security.page_moved_sweep_v1()',md5('select security.page_moved_sweep_v1()'),schedule,rollup_group,priority+1,true,mode,expected_ms,
 'Queue old official course addresses in the configured provider order' from pipeline.rollup_targets where target_code='calendar-gap-daily';
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
 values('page-moved-daily','Platform upkeep',25,'Repair moved course links','Recheck confirmed old-edition course addresses against owned map and signed course evidence.',6,true,null);
select security.page_moved_sweep_v1();

insert into pipeline.release_records(release,migration_version,functions)
select 's1741','20261213147502',jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure)))
from unnest(array[
 'security.page_moved_courses_v1(uuid,text)',
 'security.page_moved_proof_v1(uuid,text,int)',
 'security.page_moved_prepare_v1(bigint)',
 'security.page_moved_held_identity_v1(uuid,uuid,int)',
 'security.page_moved_official_v1(bigint)',
 'security.page_moved_step_v1(bigint,text)',
 'security.page_moved_stale_edition_v1(text,int)',
 'security.page_moved_sweep_v1()',
 'security.brain_governed_classes_v1(integer,text[])']) f;
-- Disposable transactional rehearsal companion to the moved-page migration.
do $case$
declare t record;
begin
 for t in select * from (values
 ('https://example.edu/2026/course',true),
 ('https://example.edu/handbook?year=2026',true),
 ('https://example.edu/handbook?year=2027',false),
 ('https://example.edu/courses/2026018',false),
 ('https://example.edu/2026/course?year=2027',false),
 ('https://example.edu/courses/arts#2025',false)) v(url,expected)
 loop
  if security.page_moved_stale_edition_v1(t.url,2027) is distinct from t.expected then raise exception 'edition case %',t.url; end if;
 end loop;
end $case$;

-- No URL identity means no capture, no search and no canonical write, even with a real queued D68 gap.
do $held$
declare example bigint; observation jsonb; before_captures bigint; after_captures bigint;
begin
 select a.gap_id into example from pipeline.brain_gap_progress a
 join pipeline.gap_register g on g.id=a.gap_id join pipeline.ondemand_crawls c on c.provider_id=g.provider_id and c.id=(g.evidence->>'crawl_id')::uuid
 where a.class_key='page_moved' and a.state='queued' and c.page_url is not null
  and not exists(select from security.page_moved_courses_v1(c.provider_id,c.page_url)) order by a.gap_id limit 1;
 if example is null then raise exception 'No unbound original crawl in the rollback cohort'; end if;
 select count(*) into before_captures from pipeline.ondemand_crawls;
 observation:=security.page_moved_step_v1(example,'map');
 select count(*) into after_captures from pipeline.ondemand_crawls;
 if observation->>'reason' is distinct from 'OLD_ADDRESS_COURSE_UNBOUND_OR_AMBIGUOUS' or before_captures<>after_captures
    or exists(select from pipeline.page_moved_jobs j where j.gap_id=example and (j.candidate_url is not null or j.capture_id is not null)) then
  raise exception 'Unbound crawl opened a capture or bound a course %',observation; end if;
end $held$;

-- The catalogue row is the D74 consumer contract. Replaying an existing exact link creates no canonical row or receipt.
do $official$
declare sample record; gp bigint; seen jsonb; before_events bigint;
begin
 select cp.course_id,cp.provider_id,cp.url,e.id evidence_id,e.content_hash,l.id link_id into strict sample
 from pipeline.coverage_course_pages cp join catalogue.courses c on c.id=cp.course_id and c.lifecycle_status='active' and c.open_to_international
 join catalogue.course_links l on l.course_id=c.id and l.url=cp.url and l.link_type in ('official','official_course') and l.status='active'
 join pipeline.evidence_artifacts e on e.id=cp.evidence_id and e.source_url=cp.url and e.content_hash~'^[0-9a-f]{64}$'
 where cp.status='bound' and cp.read_status='read' and cp.identity_basis='cricos_code' and e.storage_path is not null and (e.valid_to is null or e.valid_to>now())
 and security.provider_page_host_v1(cp.provider_id,cp.url)='own' and not security.layer4_entity_or_parent_blocked('course',c.id,'operational')
 and not exists(select from pipeline.manual_locks m where m.entity='course' and m.entity_id=c.id and m.field in ('all','official_url','course_url'))
 limit 1;
 select p.gap_id into strict gp from pipeline.brain_gap_progress p where p.class_key='page_moved' and not exists(select from pipeline.page_moved_jobs j where j.gap_id=p.gap_id) limit 1;
 insert into pipeline.page_moved_jobs(gap_id,provider_id,old_url,edition,course_id,candidate_url,evidence_id,sha256)
 values(gp,sample.provider_id,sample.url,2027,sample.course_id,sample.url,sample.evidence_id,sample.content_hash);
 select count(*) into before_events from pipeline.admin_control_events where target=sample.link_id::text;
 seen:=security.page_moved_official_v1(gp);
 if seen->>'status' is distinct from 'solved' or seen->>'unchanged' is distinct from 'true' or not exists(
   select from catalogue.course_links where id=(seen->>'course_link_id')::uuid and course_id=sample.course_id and url=sample.url and status='active')
 or before_events<>(select count(*) from pipeline.admin_control_events where target=sample.link_id::text)
 then raise exception 'existing-link read-back or replay failed %',seen; end if;
 update pipeline.page_moved_jobs set sha256=repeat('0',64) where gap_id=gp;
 if security.page_moved_official_v1(gp)->>'reason' is distinct from 'NATIVE_OFFICIAL_BINDING_REQUIRED' then raise exception 'wrong retained bytes accepted'; end if;
end $official$;

-- Provider isolation, the exact retained URL and the international view are independent checks.
do $held_view$
declare observation record; sample record;
begin
 select b.provider_id,d.evidence_id,b.reporting_year into strict sample from pipeline.d74_field_batches b
 join pipeline.d74_row_dispositions d on d.batch_id=b.id join pipeline.evidence_artifacts e on e.id=d.evidence_id
 where d.reason='OFFICIAL_COURSE_BINDING_MISSING' and e.source_url ilike '%studentType=dom&%' limit 1;
 select * into strict observation from security.page_moved_held_identity_v1(sample.provider_id,sample.evidence_id,sample.reporting_year);
 if observation.reason is distinct from 'DOMESTIC_COURSE_VIEW' then raise exception 'Domestic retained page escaped: %',observation.reason; end if;
 if exists(select from security.page_moved_held_identity_v1(gen_random_uuid(),sample.evidence_id,sample.reporting_year)) then
   raise exception 'Held evidence crossed providers'; end if;
end $held_view$;
