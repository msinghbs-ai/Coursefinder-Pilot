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
  where i.fenced and u.url~'^https://' and u.url<>p_old_url and security.provider_page_host_v1(c.provider_id,u.url)='own'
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
 detail jsonb not null default '{}', updated_at timestamptz not null default now()
);
alter table pipeline.page_moved_jobs enable row level security;
revoke all on pipeline.page_moved_jobs from public,anon,authenticated,service_role;

create function security.page_moved_step_v1(p_gap bigint,p_action text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare j pipeline.page_moved_jobs; g pipeline.gap_register; old_address text; ids uuid[]; found_urls text[]; proof record;
 verified record; result jsonb; service_active boolean;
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
 select cp.evidence_id,cp.identity_basis,cp.url into verified from pipeline.coverage_course_pages cp
 join pipeline.evidence_artifacts e on e.id=cp.evidence_id and e.content_hash=j.sha256 and e.source_url=j.candidate_url and e.storage_path is not null
 where cp.course_id=j.course_id and cp.provider_id=j.provider_id and cp.status='bound' and cp.read_status='read'
  and cp.identity_basis='cricos_code' and cp.url=j.candidate_url and cp.evidence_id=j.evidence_id;
 if found then return jsonb_build_object('status','solved','course_id',j.course_id,'old_url',j.old_url,'current_url',verified.url,
   'evidence_id',verified.evidence_id,'sha256',j.sha256,'identity_basis',verified.identity_basis); end if;
 return jsonb_build_object('status','wait','reason','EXACT_NATIVE_RELINK_RECEIPT_PENDING','course_id',j.course_id,'url',j.candidate_url);
end $fn$;
revoke all on function security.page_moved_step_v1(bigint,text) from public,anon,authenticated,service_role;
