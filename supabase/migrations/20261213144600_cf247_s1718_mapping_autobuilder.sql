-- CF-247 s1718. Evidence-backed missing mapping blocks during AU university onboarding.
-- Replaces: security.brain_governed_work_v1(integer) and security.ondemand_page_capture_v2(uuid,text,text,text,text,text) for the owned direct-document route.
-- Retires: nothing.
do $pre$ begin
 if md5(pg_get_functiondef('security.brain_governed_work_v1(integer)'::regprocedure)) is distinct from '992dd04d031cc8f4456b3a41e4724e57'
 then raise exception 's1718: brain executor changed'; end if;
 if md5(pg_get_functiondef('security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure)) is distinct from 'd52f5d4a7aed62a6873d1bc4ac585932'
 then raise exception 's1718: capture route changed'; end if;
end $pre$;

create table pipeline.mapping_builds (
 gap_id bigint primary key references pipeline.brain_gap_progress(gap_id), provider_id uuid not null references catalogue.providers(id),
 edition integer not null, initial_version integer, saved_version integer, blocks jsonb not null default '{}',
 proofs jsonb not null default '{}', created_at timestamptz not null default now(), last_work_at timestamptz, text_jobs uuid[], field_job uuid references pipeline.reader_job_manifests(job_id),
 foreign key(provider_id,saved_version) references pipeline.uni_adapter_mapping_versions(provider_id,version)
);
comment on table pipeline.mapping_builds is 'D68 mapping build: draft components, evidence and the exact native version saved for one university gap.';
alter table pipeline.mapping_builds enable row level security;
revoke all on pipeline.mapping_builds from public,anon,authenticated,service_role;
create index mapping_builds_provider on pipeline.mapping_builds(provider_id,created_at desc);

create table pipeline.mapping_build_pages (
 gap_id bigint not null references pipeline.mapping_builds(gap_id), plan_id bigint not null references pipeline.university_fetch_plans(id),
 crawl_id uuid not null references pipeline.ondemand_crawls(id), primary key(gap_id,plan_id), unique(crawl_id)
);
comment on table pipeline.mapping_build_pages is 'Links a planned university URL to the existing governed capture request; a retry observes the original request.';
alter table pipeline.mapping_build_pages enable row level security;
revoke all on pipeline.mapping_build_pages from public,anon,authenticated,service_role;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
 ('pipeline','mapping.build_sample','Mapping evidence sample','Maximum planned or retained course pages inspected per university build.','number','12',2,200,'pages',9160,'Workflow','security.mapping_build_fetch_v1','COORD-314'),
 ('pipeline','mapping.pattern_min_hits','Minimum supporting courses','Minimum independent course identities supporting a derived course pattern or view.','number','2',2,50,'courses',9161,'Workflow','security.mapping_build_derive_v1','COORD-314'),
 ('pipeline','mapping.min_stored_pages','Minimum stored course pages','Minimum international course pages carrying evidence for a module.','number','3',1,100,'pages',9163,'Workflow','security.mapping_completeness_v1','COORD-314'),
 ('pipeline','mapping.autobuild_batch','Daily mapping build batch','Maximum new university mapping gaps per dispatcher sweep.','number','12',1,100,'providers',9164,'Workflow','security.mapping_build_sweep_v1','COORD-314'),
 ('pipeline','mapping.build_order','Priority universities','Ordered university IDs for the initial onboarding wave. Other eligible universities follow through the daily sweep.','text',
 '["fac03540-a412-4c76-a5ab-cd338d7760db","4f86e09a-557c-4544-a0a3-3eb5dc8468a9","de6d32b0-f91b-4dd0-a3da-a542f1aba5f2","1719c3ba-1ddf-483e-935e-c750124ba99c","739948f6-6338-4ee9-8d0c-a8c8e953c29d","0e1532b8-de30-4761-87fe-460684608633","dce54a01-39c1-4bdf-877d-b67da3afc81e","fe6af182-f5ca-4a3c-bfb4-b0773ff1b113","95a1f220-4617-4ea1-81e5-b50debd72404","fd815678-46ec-49f1-bcc4-ac9b5880d76c","58238b5c-07df-4140-b90f-0280f925f0c7"]',null,null,'providers',9162,'Workflow','security.mapping_build_sweep_v1','COORD-314 initial cohort');

-- An existing pilot key, including an explicit empty or disabled key, is never changed.
-- Only plain objects are traversed; an existing array is an atomic author decision.
create function security.mapping_fill_missing_v1(p_base jsonb,p_add jsonb) returns jsonb
language plpgsql immutable strict set search_path='' as $fn$
declare result jsonb:=p_base; item record;
begin
 if jsonb_typeof(p_base)<>'object' or jsonb_typeof(p_add)<>'object' then return p_base; end if;
 for item in select key,value from jsonb_each(p_add) loop
   if not (result ? item.key) then result:=jsonb_set(result,array[item.key],item.value,true);
   elsif jsonb_typeof(result->item.key)='object' and jsonb_typeof(item.value)='object' and result->item.key<>'{}' then
     result:=jsonb_set(result,array[item.key],security.mapping_fill_missing_v1(result->item.key,item.value));
   end if;
 end loop;
 return result;
end $fn$;
revoke all on function security.mapping_fill_missing_v1(jsonb,jsonb) from public,anon,authenticated,service_role;

create function security.mapping_structure_v1(p_provider uuid)
returns table(module text,version integer,active_version integer,complete boolean,missing text[])
language sql stable security definer set search_path='' as $fn$
 with latest as (
   select m.version,m.mapping from pipeline.uni_adapter_mapping_versions m where m.provider_id=p_provider and m.state<>'retired'
   order by m.version desc limit 1
 ), inventory as (
   select r.module,l.version,st.active_version,coalesce(l.mapping,'{}') m
   from pipeline.module_registry r left join latest l on true
   left join pipeline.mapping_module_state st on st.provider_id=p_provider and st.module=r.module
   where r.state='active'
 ), checks as (
   select i.*,array_remove(array[
     case when version is null then 'mapping' end,
     case when nullif(btrim(m->>'url_pattern'),'') is null then 'url_pattern' end,
     case when nullif(m#>>'{page_view,type}','') is null or m#>>'{page_view,type}'='not_found' then 'page_view' end,
     case when nullif(m#>>'{identity,rule}','') is null then 'identity' end,
     case when nullif(m#>>'{discovery,method}','') is null then 'discovery' end,
     case when module='fees' and nullif(m#>>'{fee,period}','') is null then 'fee.period' end,
     case when module='fees' and nullif(m#>>'{patterns,fee}','') is null and nullif(m#>>'{patterns,fee_page_year}','') is null
       and nullif(m#>>'{fee_schedule,url}','') is null then 'fee_pattern_or_schedule' end,
     case when module='intakes' and coalesce(m#>'{patterns,intakes}','[]') in ('[]','null','{}')
       and nullif(m#>>'{patterns,intake}','') is null and nullif(m->>'intake_block_re','') is null and not m ? 'schedule_intakes' then 'intake_pattern' end,
     case when module in ('english','entry','scholarships') and coalesce(security.workflow_requalify_block_v1(m,module),'null') in ('null','{}','[]','""') then module end,
     case when version is not null and security.uni_adapter_mapping_check_v1(m)->'ok' is distinct from 'true'::jsonb then 'invalid_mapping' end
   ]::text[],null) absent from inventory i
 ) select module,version,active_version,cardinality(absent)=0,absent from checks order by module;
$fn$;
revoke all on function security.mapping_structure_v1(uuid) from public,anon,authenticated,service_role;

create function security.mapping_build_pages_v1(p_provider uuid) returns table(course_id uuid,evidence_id uuid,sha text,url text)
language sql stable security definer set search_path='' as $fn$
 with hosts as materialized (select security.provider_hosts_v1(p_provider) allowed)
 , candidates as (
   select c.id course_id,e.id evidence_id,e.content_hash sha,e.source_url url,e.captured_at
   from catalogue.courses c join pipeline.coverage_course_pages cp on cp.course_id=c.id and cp.provider_id=c.provider_id
   join pipeline.evidence_artifacts e on e.id=cp.evidence_id and e.source_url=cp.url
   where c.provider_id=p_provider and c.lifecycle_status='active' and c.open_to_international and cp.status='bound' and cp.read_status='read'
    and e.storage_path is not null and (e.valid_to is null or e.valid_to>now())
    and (e.entity_id=c.id or e.metadata->>'course_id'=c.id::text)
    and (cp.identity_basis='cricos_code' or exists(select from catalogue.course_links l where l.course_id=c.id and l.is_primary and l.status='active' and l.url=e.source_url))
   union all
   select c.id,e.id,e.content_hash,e.source_url,e.captured_at from pipeline.university_fetch_plans f
   join catalogue.courses c on c.id=f.course_id and c.provider_id=f.provider_id and c.lifecycle_status='active' and c.open_to_international
   join pipeline.evidence_artifacts e on e.id=f.evidence_id and e.source_url=f.url and e.storage_path is not null
   where f.provider_id=p_provider and f.state='stored' and f.kind='course' and (e.valid_to is null or e.valid_to>now())
    and (exists(select from catalogue.course_links l where l.course_id=c.id and l.url=f.url and l.is_primary and l.status='active')
     or exists(select from pipeline.reader_job_item_results r join pipeline.reader_job_items i using(job_id,evidence_id,route)
       where r.evidence_id=e.id and r.route='page_text_v1' and r.status='ok' and i.fenced and r.evidence_sha256=e.content_hash
         and ((c.course_code~'^[0-9]{6}[A-Za-z0-9]$' and (r.output->>'text')~*('(^|[^a-z0-9])'||c.course_code||'([^a-z0-9]|$)'))
           or (length(c.canonical_title)>12 and
              (lower(split_part(r.output->>'title',' | ',1))=lower(c.canonical_title)
              or exists(select from jsonb_array_elements(case when jsonb_typeof(r.output->'headings')='array' then r.output->'headings' else '[]' end) hd
                where hd->>'level'='1' and lower(hd->>'text')=lower(c.canonical_title)))
              and not exists(select from catalogue.courses c2 where c2.provider_id=c.provider_id and c2.id<>c.id and c2.lifecycle_status='active' and lower(c2.canonical_title)=lower(c.canonical_title))))))
 ) select distinct on(f.course_id) f.course_id,f.evidence_id,f.sha,f.url from candidates f
 where f.sha~'^[0-9a-f]{64}$' and exists(select from hosts,unnest(allowed) h where security.site_host_v1(f.url)=h or security.site_host_v1(f.url) like '%.'||h)
 order by f.course_id,f.captured_at desc nulls last,f.evidence_id;
$fn$;
revoke all on function security.mapping_build_pages_v1(uuid) from public,anon,authenticated,service_role;

create table pipeline.mapping_build_sample (
 gap_id bigint not null references pipeline.mapping_builds(gap_id), course_id uuid not null references catalogue.courses(id),
 evidence_id uuid not null references pipeline.evidence_artifacts(id),sha text not null check(sha~'^[0-9a-f]{64}$'),
 url text not null, primary key(gap_id,course_id), unique(gap_id,evidence_id)
);
comment on table pipeline.mapping_build_sample is 'Course-bound retained input, pinned to its URL and byte hash for this mapping build.';
alter table pipeline.mapping_build_sample enable row level security;
revoke all on pipeline.mapping_build_sample from public,anon,authenticated,service_role;

create function security.mapping_build_fetch_v1(p_gap bigint) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare b pipeline.mapping_builds; planned record; cap int:=greatest(2,security.pipeline_num_v1('mapping.build_sample',12)::int);
  used int; remaining int; new_slots int:=0; ids uuid[]; ans jsonb; open_crawls int; call_cap numeric:=security.pipeline_num_v1('ondemand.scrape_worst_credits',5);
begin
 select * into strict b from pipeline.mapping_builds where gap_id=p_gap for update;
 -- Reserve room for distinct target-edition URLs that still have no retained copy.
 select least(security.pipeline_num_v1('mapping.pattern_min_hits',2)::int,
   count(distinct f.course_id)::int,greatest(0,cap-security.pipeline_num_v1('mapping.min_stored_pages',3)::int)) into new_slots
 from pipeline.university_fetch_plans f where f.provider_id=b.provider_id and f.kind='course' and f.state='planned' and f.evidence_id is null
   and f.url~('(^|[^0-9])'||b.edition||'([^0-9]|$)') and f.match_by in ('code','title_slug') and not exists(
   select from pipeline.evidence_artifacts e where e.source_url=f.url and e.storage_path is not null and (e.valid_to is null or e.valid_to>now()));
 -- Prefer pages with an existing signed text result; use one immutable page per course.
 insert into pipeline.mapping_build_sample(gap_id,course_id,evidence_id,sha,url)
 select p_gap,f.course_id,f.evidence_id,f.sha,f.url from security.mapping_build_pages_v1(b.provider_id) f
 where not exists(select from pipeline.mapping_build_sample pinned where pinned.gap_id=p_gap and pinned.course_id=f.course_id)
 order by exists(select from pipeline.reader_job_item_results r join pipeline.reader_job_items i on i.job_id=r.job_id and i.evidence_id=r.evidence_id and i.route=r.route
  where r.evidence_id=f.evidence_id and r.evidence_sha256=f.sha and r.route='page_text_v1' and r.status='ok' and i.fenced) desc,
  md5(f.course_id::text) limit greatest(0,cap-new_slots-(select count(*) from pipeline.mapping_build_sample where gap_id=p_gap)
 -(select count(*) from pipeline.mapping_build_pages bp where bp.gap_id=p_gap)) on conflict do nothing;
 select count(*) into used from pipeline.mapping_build_sample where gap_id=p_gap;
 select count(*) into remaining from pipeline.mapping_build_pages where gap_id=p_gap;
 -- A bounded set of 2027 candidates is captured only when retained course evidence does not fill the sample.
 for planned in select choices.* from (select distinct on(f.course_id) f.id,f.url,f.course_id,
     (f.url~('(^|[^0-9])'||b.edition||'([^0-9]|$)')) edition_match,(f.match_by='code') code_match from pipeline.university_fetch_plans f
   join catalogue.courses c on c.id=f.course_id and c.provider_id=f.provider_id and c.lifecycle_status='active' and c.open_to_international
   where not exists(select from pipeline.mapping_build_pages bp join pipeline.university_fetch_plans pinned on pinned.id=bp.plan_id
     where bp.gap_id=p_gap and pinned.course_id=f.course_id) and f.provider_id=b.provider_id and f.kind='course' and f.state='planned' and f.evidence_id is null and f.match_by in ('code','title_slug')
   and not exists(select from pipeline.mapping_build_sample pinned where pinned.gap_id=p_gap and pinned.course_id=f.course_id)
   and not exists(select from pipeline.evidence_artifacts e where e.source_url=f.url and e.storage_path is not null and (e.valid_to is null or e.valid_to>now()))
   and not exists(select from pipeline.ondemand_crawls x where x.provider_id=b.provider_id and x.page_url=f.url
    and (x.state in ('starting','running') or x.created_at>=now()-make_interval(days=>security.pipeline_num_v1('fetch.remap_days',30)::int)))
   and security.provider_page_host_v1(b.provider_id,f.url)='own'
   order by f.course_id,(f.url~('(^|[^0-9])'||b.edition||'([^0-9]|$)')) desc,(f.match_by='code') desc,f.updated_at desc,f.id
   ) choices order by edition_match desc,code_match desc,id limit greatest(0,cap-used-remaining)
 loop
   -- The signed direct-document reader cannot spend vendor credits. The native capture still requires its normal reservation.
   if not security.small_provider_budget_room_v1(call_cap,0) then exit; end if;
   ans:=security.ondemand_page_capture_v2(b.provider_id,planned.url,'mapping build '||p_gap,'mapping_build','direct_first',null);
   if ans ? 'crawl_id' then insert into pipeline.mapping_build_pages values(p_gap,planned.id,(ans->>'crawl_id')::uuid) on conflict do nothing; end if;
 end loop;
 select count(*) into open_crawls from pipeline.mapping_build_pages bp join pipeline.ondemand_crawls c on c.id=bp.crawl_id
 where bp.gap_id=p_gap and c.state in ('starting','running');
 if open_crawls>0 then return jsonb_build_object('status','wait','reason','CAPTURE_PENDING','count',open_crawls); end if;
 if b.text_jobs is null then
   with candidates as (
    select evidence_id,sha from pipeline.mapping_build_sample where gap_id=p_gap union
    select cp.evidence_id,cp.sha256 from pipeline.mapping_build_pages bp join pipeline.ondemand_crawl_pages cp on cp.crawl_id=bp.crawl_id
     join pipeline.university_fetch_plans f on f.id=bp.plan_id and f.url=cp.url
     where bp.gap_id=p_gap and cp.evidence_id is not null
   ) select array_agg(c.evidence_id order by c.evidence_id) into ids from candidates c where not exists(
     select from pipeline.reader_job_item_results r join pipeline.reader_job_items i on i.job_id=r.job_id and i.evidence_id=r.evidence_id and i.route=r.route
      where r.evidence_id=c.evidence_id and r.evidence_sha256=c.sha and r.route='page_text_v1' and r.status='ok' and i.fenced
      and nullif(r.output->>'text','') is not null);
   if cardinality(ids)>0 then
     ans:=public.svc_ondemand_submit_v1(b.provider_id,'page_text_v1',ids,'mapping-build',null,b.edition,'mapping build '||p_gap);
     if jsonb_typeof(ans->'jobs') is distinct from 'array' or jsonb_array_length(ans->'jobs')=0 then
       return jsonb_build_object('status','wait','reason','TEXT_DISPATCH_REFUSED','detail',ans); end if;
   end if;
   update pipeline.mapping_builds set text_jobs=array(select value::uuid from jsonb_array_elements_text(coalesce(ans->'jobs','[]'))) where gap_id=p_gap returning * into b;
 end if;
 if exists(select from pipeline.reader_jobs r where r.id=any(b.text_jobs) and r.finished_at is null and r.state not in ('refused','failed','done')) then
   return jsonb_build_object('status','wait','reason','SIGNED_TEXT_PENDING'); end if;
 -- A map match alone cannot bind a fresh capture. Require its current primary URL or its course code as printed text.
 insert into pipeline.mapping_build_sample(gap_id,course_id,evidence_id,sha,url)
 select distinct on(f.course_id) p_gap,f.course_id,e.id,e.content_hash,e.source_url from pipeline.mapping_build_pages bp
 join pipeline.ondemand_crawl_pages cp on cp.crawl_id=bp.crawl_id join pipeline.university_fetch_plans f on f.id=bp.plan_id and f.url=cp.url
 join catalogue.courses c on c.id=f.course_id and c.provider_id=b.provider_id
 join pipeline.evidence_artifacts e on e.id=cp.evidence_id and e.content_hash=cp.sha256 and e.source_url=cp.url and e.storage_path is not null
 join pipeline.reader_job_item_results r on r.evidence_id=e.id and r.evidence_sha256=e.content_hash and r.route='page_text_v1' and r.status='ok'
 join pipeline.reader_job_items i on i.job_id=r.job_id and i.evidence_id=r.evidence_id and i.route=r.route
 where bp.gap_id=p_gap and i.fenced and (exists(select from catalogue.course_links l where l.course_id=c.id and l.url=cp.url and l.is_primary and l.status='active')
    or (c.course_code~'^[0-9]{6}[A-Za-z0-9]$' and (r.output->>'text')~*('(^|[^a-z0-9])'||c.course_code||'([^a-z0-9]|$)')))
 order by f.course_id,cp.stored_at desc on conflict do nothing;
 select count(*) into used from pipeline.mapping_build_sample where gap_id=p_gap;
 return jsonb_build_object('status','advance','stored_courses',used,'text_jobs',b.text_jobs);
end $fn$;
revoke all on function security.mapping_build_fetch_v1(bigint) from public,anon,authenticated,service_role;

create function security.mapping_build_text_v1(p_gap bigint) returns table(course_id uuid,evidence_id uuid,sha text,url text,body text)
language sql stable security definer set search_path='' as $fn$
 select s.course_id,s.evidence_id,s.sha,s.url,signed.body from pipeline.mapping_build_sample s
 join pipeline.evidence_artifacts e on e.id=s.evidence_id and e.content_hash=s.sha and e.source_url=s.url and e.storage_path is not null
 cross join lateral (select r.output->>'text' body from pipeline.reader_job_item_results r join pipeline.reader_job_items i on i.job_id=r.job_id and i.evidence_id=r.evidence_id and i.route=r.route
  where r.evidence_id=s.evidence_id and r.evidence_sha256=s.sha and r.route='page_text_v1' and r.status='ok' and i.fenced and nullif(btrim(r.output->>'text'),'') is not null
  order by r.recorded_at desc,r.job_id limit 1) signed where s.gap_id=p_gap;
$fn$;
revoke all on function security.mapping_build_text_v1(bigint) from public,anon,authenticated,service_role;

create function security.mapping_build_regex_literal_v1(p text) returns text language sql immutable strict set search_path='' as $fn$
 select coalesce(string_agg(case when position(ch in E'\\.^$|?*+()[]{}')>0 then chr(92)||ch else ch end,'' order by pos),'')
 from regexp_split_to_table(p,'') with ordinality s(ch,pos);
$fn$;
revoke all on function security.mapping_build_regex_literal_v1(text) from public,anon,authenticated,service_role;

create function security.mapping_build_derive_v1(p_gap bigint,p_action text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare b pipeline.mapping_builds; fragments jsonb:='{}'; evidence jsonb:='[]'; n int; checked int;
  min_courses int:=security.pipeline_num_v1('mapping.pattern_min_hits',2)::int; pattern text; candidate record; picked jsonb;
begin
 select * into strict b from pipeline.mapping_builds where gap_id=p_gap for update;
 if p_action='derive_url_pattern' then
   -- A shared course directory requires multiple distinct bound course IDs. Exclude bare hosts and search queries.
   with pages as (
    select s.*,regexp_replace(rtrim(url,'/'),'/[^/]+$','/') prefix from pipeline.mapping_build_sample s
    where gap_id=p_gap and url ~ '^https://[A-Za-z0-9.-]+/[^?#]+/[^/?#]+/?$'
   ), dirs as (
    select prefix from pages group by prefix having count(distinct course_id)>=min_courses
   ) select string_agg('^'||security.mapping_build_regex_literal_v1(prefix)||'[^/?#]+/?$','|' order by prefix) into pattern from dirs;
   if pattern is not null then
     select jsonb_agg(jsonb_build_object('course',course_id,'evidence_id',evidence_id,'sha256',sha,'url',url) order by course_id) into evidence
     from pipeline.mapping_build_sample where gap_id=p_gap and url~pattern;
     select jsonb_agg(distinct regexp_replace(substring(url from '^https://[^/]+(/[^?#]*)'),'/[^/]+/?$','/')) into picked
     from pipeline.mapping_build_sample where gap_id=p_gap and url~pattern;
     fragments:=jsonb_build_object('url_pattern',pattern,'discovery',jsonb_build_object('method','map','include_paths',picked));
   end if;
 elsif p_action='derive_intl_view' then
   with matched as (
    select t.*,c.course_code, t.body~*('(^|[^a-z0-9])'||c.course_code||'([^a-z0-9]|$)') printed_code
    from security.mapping_build_text_v1(p_gap) t join catalogue.courses c on c.id=t.course_id where c.course_code~'^[0-9]{6}[A-Za-z0-9]$'
    and t.body~*'international (student(s| tuition)? fees|tuition fees|student tuition|students.{0,42}(tuition|indicative fee|entry requirements))'
   ) select count(*) filter(where printed_code),count(*) filter(where printed_code and url~*'([/?&=])(international|international-students|int)([/&#?]|$)'),
     coalesce(jsonb_agg(jsonb_build_object('course',course_id,'evidence_id',evidence_id,'sha256',sha,'code',course_code) order by course_id) filter(where printed_code),'[]')
   into n,checked,evidence from matched;
   if n>=min_courses then
     -- Pin a query switch only if the same printed international fee scope is tied to the same URL parameter on distinct courses.
     with switches as (select distinct t.course_id,part.param from security.mapping_build_text_v1(p_gap) t
       cross join lateral regexp_split_to_table(split_part(split_part(t.url,'?',2),'#',1),'&') part(param)
       where t.body~*'international (students?|tuition).{0,50}(fees?|tuition)'
        and part.param~*'^(international(=true|=1)?|audience=international|student[_-]?type=international)$')
     select param into pattern from switches group by param having count(*)>=min_courses
       order by count(*) desc,param limit 1;
     fragments:=jsonb_build_object('page_view',jsonb_build_object('type',case when checked=n then 'intl_url' else 'none' end),
       'identity',jsonb_build_object('rule','cricos_or_title'));
     if pattern is not null then fragments:=jsonb_set(fragments,'{page_view}',jsonb_build_object('type','query','query',pattern)); end if;
     if (select count(distinct t.course_id) from security.mapping_build_text_v1(p_gap) t join catalogue.courses c on c.id=t.course_id
         where c.course_code~'^[0-9]{6}[A-Za-z]$' and t.body~*('CRICOS[[:space:]]+(course[[:space:]]+)?code[:[:space:]]+'||c.course_code||'([^[:alnum:]]|$)'))>=min_courses then
       fragments:=fragments||jsonb_build_object('identity',jsonb_build_object('rule','cricos_on_page'),'patterns',jsonb_build_object('cricos','CRICOS\s+(?:course\s+)?code[:\s]+([0-9]{6}[A-Za-z])\b'));
     end if;

   end if;
 elsif p_action='mine_patterns' then
   -- Derive the literal printed tuition label, then require independent courses to prove the same structure.
   with samples as (
     select t.course_id,t.evidence_id,t.sha,hit[1] label from security.mapping_build_text_v1(p_gap) t
     cross join lateral regexp_matches(t.body,'(international (?:student )?(?:annual tuition fees?|tuition fees? per year))[: ]+'
        ||b.edition||'[ :]+(?:AUD|A\$|\$)[ ]*[0-9][0-9,]+','gi') hit
   ), winners as (
     select lower(label) label,count(distinct course_id) courses,jsonb_agg(distinct jsonb_build_object('id',evidence_id,'sha256',sha)) proofs
     from samples group by lower(label) having count(distinct course_id)>=min_courses order by courses desc,lower(label) limit 1
   ) select * into candidate from winners;
   if found then
     pattern:=security.mapping_build_regex_literal_v1(candidate.label)||'[: ]+{year}[ :]+(?:AUD|A\$|\$)[ ]*([0-9][0-9,]+)';
     fragments:=jsonb_build_object('fee',jsonb_build_object('period','year'),'patterns',jsonb_build_object('fee',pattern),
       'year_context',jsonb_build_array(jsonb_build_object('source','text','re',security.mapping_build_regex_literal_v1(candidate.label)||'[: ]+{year}')));
     evidence:=evidence||candidate.proofs;
   end if;
   with samples as (
     select t.course_id,t.evidence_id,t.sha,hit[1] label from security.mapping_build_text_v1(p_gap) t
     cross join lateral regexp_matches(t.body,'(course start date|intake date|commencement date)[: ]+[0-9]{1,2} (January|February|March|April|May|June|July|August|September|October|November|December) '||b.edition||'([^0-9]|$)','gi') hit
   ) select lower(label) label,count(distinct course_id) courses,jsonb_agg(distinct jsonb_build_object('id',evidence_id,'sha256',sha)) proofs into candidate
     from samples group by lower(label) having count(distinct course_id)>=min_courses order by courses desc,lower(label) limit 1;
   if found then
     pattern:=security.mapping_build_regex_literal_v1(candidate.label)||'[: ]+(?<day>[0-9]{1,2}) (?<month>January|February|March|April|May|June|July|August|September|October|November|December) (?<year>{year})\b';
     fragments:=security.mapping_fill_missing_v1(fragments,jsonb_build_object('patterns',jsonb_build_object('intakes',jsonb_build_array(jsonb_build_object('kind','dated','re',pattern)))));
     evidence:=evidence||candidate.proofs;
   end if;
   with starts as (
     select t.course_id,t.evidence_id,t.sha,m[1] line from security.mapping_build_text_v1(p_gap) t
     cross join lateral regexp_matches(t.body,'((?:Start dates?|Intakes?)[:[:space:]]+Semester [12] [(](?:January|February|March|April|May|June|July|August|September|October|November|December) '||b.edition||'[)])','gi') m
   ) select count(distinct course_id),jsonb_agg(distinct jsonb_build_object('id',evidence_id,'sha256',sha,'quote',line)) into n,picked from starts;
   if n>=min_courses then
     fragments:=security.mapping_fill_missing_v1(fragments,jsonb_build_object(
       'year_context',jsonb_build_array(jsonb_build_object('source','text','re','(?:Start dates?|Intakes?)[:\s]+Semester [12] \([A-Za-z]+ {year}\)')),
       'patterns',jsonb_build_object('intakes',jsonb_build_array(jsonb_build_object('kind','month','re',
        '(?:Start dates?|Intakes?)[:\s]+(?<period>Semester [12]) \((?<month>January|February|March|April|May|June|July|August|September|October|November|December) {year}\)')))));
     evidence:=evidence||picked;
   end if;
   -- Reuse course-bound English observations only when a single, literal IELTS passage and a unique catalogue title agree.
   with samples as (
     select t.*,c.canonical_title title,r.output#>>'{ielts,quote}' quote,r.output#>'{ielts,overall}' overall,
       security.engine_english_policy_observation_v1(t.body,r.output#>>'{ielts,quote}','IELTS') observation
     from security.mapping_build_text_v1(p_gap) t join catalogue.courses c on c.id=t.course_id and c.provider_id=b.provider_id
     join pipeline.reader_job_item_results r on r.evidence_id=t.evidence_id and r.evidence_sha256=t.sha and r.route='fields_v1' and r.status='ok'
     join pipeline.reader_job_items i on (i.job_id,i.evidence_id,i.route)=(r.job_id,r.evidence_id,r.route) and i.fenced
     where r.output->'international_view'='true'::jsonb and nullif(r.output#>>'{ielts,quote}','') is not null
      and strpos(t.body,r.output#>>'{ielts,quote}')>0
      and not exists(select from catalogue.courses dup where dup.provider_id=c.provider_id and dup.lifecycle_status='active' and dup.id<>c.id and dup.canonical_title=c.canonical_title)
   ), unambiguous as (
    select course_id,title,evidence_id,sha,min(quote) quote,(jsonb_agg(observation)->0) observed from samples
    where observation->'overall'=overall group by course_id,title,evidence_id,sha having count(distinct observation)=1
   ) select jsonb_build_object('english',jsonb_build_object('evidence',jsonb_agg(jsonb_build_object('id',evidence_id,'sha256',sha) order by course_id),
    'rules',jsonb_agg(jsonb_build_object('rule_id',course_id,'level',course_id,'precedence',1,
      'match',jsonb_build_object('exact_titles',jsonb_build_array(title))) order by course_id),
    'levels',jsonb_object_agg(course_id::text,jsonb_build_object('IELTS',observed,'quote',quote)))) into picked
    from unambiguous having count(*)>=min_courses;
   fragments:=security.mapping_fill_missing_v1(fragments,coalesce(picked,'{}'));
   -- Entry tables use exact official source, edition, signed layout and column-proved comparison records.
   select jsonb_build_object('entry',jsonb_build_object('route','entry_tables_v1','edition',b.edition,
     'evidence',jsonb_agg(distinct jsonb_build_object('id',src.evidence_id,'sha256',src.content_hash,'url',src.url)))) into picked
   from pipeline.entry_matrix_sources src join pipeline.evidence_artifacts e on e.id=src.evidence_id and e.content_hash=src.content_hash and e.source_url=src.url
   join pipeline.current_module_comparison_cases c on c.provider_id=src.provider_id and c.module='entry'
     and c.evidence_id=e.id and c.evidence_sha256=e.content_hash and c.expected->>'intake_year'=b.edition::text
   where src.provider_id=b.provider_id and e.storage_path is not null and security.provider_page_host_v1(b.provider_id,src.url)='own'
     and exists(select from pipeline.reader_job_item_results r join pipeline.reader_job_items i using(job_id,evidence_id,route)
       where r.evidence_id=e.id and r.evidence_sha256=e.content_hash and r.route='entry_tables_v1' and r.status='ok' and i.fenced
        and r.output->'proven'='true'::jsonb and r.output#>>'{result,intake_year}'=b.edition::text)
   having count(distinct c.subject_key)>=min_courses;
   fragments:=security.mapping_fill_missing_v1(fragments,coalesce(picked,'{}'));
 elsif p_action='calendar_lookup' then
   -- Preserve calendar scope and refuse conflicting dates for a printed period across approved sources.
   with decisions as (
     select d.*,x->>'period' period,x->>'date' starts from pipeline.calendar_qualify_decisions d
     join pipeline.evidence_artifacts e on e.id=d.evidence_id and e.content_hash=d.content_hash and e.source_url=d.source_url and e.storage_path is not null
     cross join lateral jsonb_array_elements(d.quotes) x where d.provider_id=b.provider_id and d.edition_year=b.edition and d.verdict='approved'
     and d.approved_at is not null and d.withdrawn_at is null and d.detail->>'scope'='main_teaching' and security.provider_page_host_v1(b.provider_id,d.source_url)='own'
     and nullif(x->>'quote','') is not null and nullif(x->>'period','') is not null and (x->>'date')~('^'||b.edition||'-[0-9]{2}-[0-9]{2}$')
   ), periods as (select period,min(starts) starts,count(distinct starts) variants from decisions group by period)
   select case when (select bool_and(variants=1) from periods) then
     jsonb_build_object('calendar',jsonb_build_object('year',b.edition,'periods',(select jsonb_object_agg(period,starts) from periods))) end,
     coalesce(jsonb_agg(distinct jsonb_build_object('id',evidence_id,'sha256',content_hash,'source',source_url)),'[]') into picked,evidence from decisions;
   fragments:=coalesce(picked,'{}');
   if fragments ? 'calendar' then
     fragments:=jsonb_set(fragments,'{calendar}',(fragments->'calendar')||jsonb_build_object('scope','main_teaching','evidence',evidence,
       'months',(select jsonb_object_agg(mon,periods) from (
         select to_char(value::date,'FMMonth') mon,case when count(*)=1 then to_jsonb(min(key)) else jsonb_agg(key order by key) end periods
         from jsonb_each_text(fragments#>'{calendar,periods}') group by 1) months)));
   end if;
 elsif p_action='fee_schedule_lookup' then
   select s.* into candidate from catalogue.provider_identifiers i join pipeline.fee_schedule_registrations s on s.provider_cricos=i.identifier
   where i.provider_id=b.provider_id and lower(i.scheme) like '%cricos%' and (i.valid_to is null or i.valid_to>=current_date)
   and s.fee_year=b.edition and s.state='active' and s.skip_vet and not s.capture_only and security.provider_page_host_v1(b.provider_id,s.url)='own'
   and not exists(select from pipeline.fee_schedule_registrations other where other.provider_cricos=s.provider_cricos
      and other.fee_year=s.fee_year and other.state='active' and not other.capture_only and other.skip_vet and other.url<>s.url)
   order by s.updated_at desc,s.schedule_key limit 1;
   if found then
     fragments:=jsonb_build_object('fee_schedule',jsonb_build_object('key','cricos','edition',b.edition,'url',candidate.url,'skip_vet',true,'registration',candidate.schedule_key));
     if candidate.fee_period in ('year','total','first_year') or (candidate.fee_period in ('term','semester','session','trimester') and candidate.periods_per_year>0) then
       fragments:=fragments||jsonb_build_object('fee',jsonb_strip_nulls(jsonb_build_object('period',candidate.fee_period,'periods_per_year',candidate.periods_per_year))); end if;
     evidence:=jsonb_build_array(jsonb_build_object('schedule_key',candidate.schedule_key,'url',candidate.url,'edition',b.edition));
   end if;
 else raise exception 'unknown mapping evidence step %',p_action;
 end if;
 update pipeline.mapping_builds set blocks=security.mapping_fill_missing_v1(blocks,fragments),
  proofs=proofs||jsonb_build_object(p_action,jsonb_build_object('evidence',evidence,'reason',case when fragments='{}' then 'NO_PROVEN_BLOCK' end)),
  last_work_at=now() where gap_id=p_gap;
 return jsonb_build_object('status','advance','added',array(select jsonb_object_keys(fragments)),'evidence_count',jsonb_array_length(evidence));
end $fn$;
revoke all on function security.mapping_build_derive_v1(bigint,text) from public,anon,authenticated,service_role;

create function security.mapping_build_save_v1(p_gap bigint) returns jsonb language plpgsql security definer set search_path='' as $fn$
declare b pipeline.mapping_builds; latest pipeline.uni_adapter_mapping_versions; proposed jsonb; checks jsonb; answer jsonb; ver int;
begin
 select * into strict b from pipeline.mapping_builds where gap_id=p_gap for update;
 if b.saved_version is not null then return jsonb_build_object('status','advance','version',b.saved_version,'reused',true); end if;
 perform pg_advisory_xact_lock(hashtext('uni_mapping:'||b.provider_id::text));
 select * into latest from pipeline.uni_adapter_mapping_versions where provider_id=b.provider_id and state<>'retired' order by version desc limit 1;
 proposed:=security.mapping_fill_missing_v1(coalesce(latest.mapping,'{}'),b.blocks);
 if proposed is distinct from coalesce(latest.mapping,'{}') and not proposed ? 'author' then proposed:=jsonb_set(proposed,'{author}','"brain"'); end if;
 checks:=security.uni_adapter_mapping_check_v1(proposed);
 if b.blocks='{}' and latest.version is null then return jsonb_build_object('status','failed','reason','NO_PROVEN_BLOCK','proofs',b.proofs); end if;
 -- A partial draft is permitted by the native save API. The missing evidence remains visible and cannot qualify or activate it.
 if latest.mapping is not distinct from proposed then ver:=latest.version;
 else
   answer:=security.uni_adapter_mapping_save_v1(b.provider_id,proposed,'draft',jsonb_build_object('brain_gap',p_gap,'proofs',b.proofs),
        'Fill evidenced missing blocks for university onboarding','brain:mapping-build:'||p_gap);
   ver:=(answer->>'version')::int;
   update pipeline.uni_adapter_mapping_versions set created_by='brain' where provider_id=b.provider_id and version=ver and source_ref='brain:mapping-build:'||p_gap;
 end if;
 update pipeline.mapping_builds set saved_version=ver,last_work_at=now() where gap_id=p_gap;
 return jsonb_build_object('status','advance','version',ver,'reused',latest.version is not distinct from ver);
end $fn$;
revoke all on function security.mapping_build_save_v1(bigint) from public,anon,authenticated,service_role;

create table pipeline.mapping_build_row_checks (
 gap_id bigint not null references pipeline.mapping_builds(gap_id), module text not null references pipeline.module_registry(module),
 job_id uuid not null, result jsonb not null, checked_at timestamptz not null default now(), primary key(gap_id,module,job_id)
);
comment on table pipeline.mapping_build_row_checks is 'Native D74 batch and read-back responses for the exact manifest of a mapping draft.';
alter table pipeline.mapping_build_row_checks enable row level security;
revoke all on pipeline.mapping_build_row_checks from public,anon,authenticated,service_role;

create function security.mapping_build_qualify_v1(p_gap bigint) returns jsonb language plpgsql security definer set search_path='' as $fn$
declare b pipeline.mapping_builds; v pipeline.uni_adapter_mapping_versions; ids uuid[]; response jsonb; job uuid; previous jsonb;
 module_key text; target text; results jsonb:='{}'; open_count int:=0; refused_count int:=0; incomplete jsonb; submitted jsonb;
begin
 select * into strict b from pipeline.mapping_builds where gap_id=p_gap for update;
 select * into strict v from pipeline.uni_adapter_mapping_versions where provider_id=b.provider_id and version=b.saved_version;
 if v.state='retired' then return jsonb_build_object('status','failed','reason','DRAFT_RETIRED'); end if;
 if nullif(v.mapping->>'url_pattern','') is null or coalesce(v.mapping#>>'{page_view,type}','not_found')='not_found' then
   return jsonb_build_object('status','failed','reason','COURSE_PATTERN_OR_INTERNATIONAL_VIEW_UNPROVEN'); end if;
 if v.version is distinct from (select max(version) from pipeline.uni_adapter_mapping_versions where provider_id=b.provider_id and state<>'retired') then
   return jsonb_build_object('status','failed','reason','DRAFT_SUPERSEDED','version',v.version); end if;
 select m.job_id into job from pipeline.reader_job_manifests m where (b.field_job is null or m.job_id=b.field_job) and m.pilot_tag='module-qualification' and m.route='fields_v1'
   and m.mappings#>>'{0,provider_id}'=b.provider_id::text and m.mappings#>>'{0,mapping_version}'=b.saved_version::text
   and m.mappings#>>'{0,mapping_sha256}'=encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex') and m.fee_year=b.edition order by m.created_at desc limit 1;
 if job is null then
   select array_agg(evidence_id order by course_id) into ids from pipeline.mapping_build_sample where gap_id=p_gap and url~(v.mapping->>'url_pattern');
   if ids is null then return jsonb_build_object('status','failed','reason','NO_PINNED_COURSE_PAGES'); end if;
   ids:=ids[1:greatest(1,security.pipeline_num_v1('cloudflare_reader.job_items_max',2000)::int)];
   submitted:=public.svc_ondemand_submit_v1(b.provider_id,'fields_v1',ids,'module-qualification',v.mapping,b.edition,'mapping auto-builder '||p_gap);
   if jsonb_typeof(submitted->'jobs') is distinct from 'array' or jsonb_array_length(submitted->'jobs')<>1 then
      raise exception 'Qualification dispatch did not produce one job: %',submitted; end if;
   job:=(submitted#>>'{jobs,0}')::uuid;
   perform security.workflow_requalify_pin_v1(job,b.provider_id,v.version,encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex'));
   update pipeline.mapping_builds set field_job=job where gap_id=p_gap;
   return jsonb_build_object('status','wait','reason','QUALIFICATION_SUBMITTED','job',job);
 end if;
 if exists(select from pipeline.reader_jobs j where j.id=job and (j.state in ('failed','refused','stopped') or (j.finished_at is not null and j.state<>'done'))) then
   return jsonb_build_object('status','failed','reason','QUALIFICATION_READER_TERMINATED','job',job); end if;
 if not exists(select from pipeline.reader_jobs j where j.id=job and j.state='done') then
   return jsonb_build_object('status','wait','reason','QUALIFICATION_READER_PENDING','job',job); end if;
 foreach module_key in array array['fees','intakes','english'] loop
   if exists(select from pipeline.mapping_module_state st where st.provider_id=b.provider_id and st.module=module_key and st.active_version is not null) then
     results:=results||jsonb_build_object(module_key,'ACTIVE_MODULE_OWNS_FIELD'); continue; end if;
   target:=case module_key when 'fees' then 'd74_fee_batch_v1' when 'intakes' then 'd74_intake_batch_v1' else 'd74_english_batch_v1' end;
   if to_regprocedure('security.'||target||'(uuid,uuid,integer,integer)') is null then
     results:=results||jsonb_build_object(module_key,'D74_SERVICE_PENDING'); open_count:=open_count+1; continue; end if;
   select x.result into previous from pipeline.mapping_build_row_checks x where x.gap_id=p_gap and x.module=module_key and x.job_id=job;
   if previous->>'state' in ('done','stopped') then response:=previous;
   elsif previous ? 'batch' and previous->>'batch' is not null then
     execute 'select security.d74_validate_pending_v1($1,$2)' into response using (previous->>'batch')::uuid,security.pipeline_num_v1('brain.batch_size',20)::int;
   else execute format('select security.%I($1,$2,$3,$4)',target) into response using b.provider_id,job,b.edition,security.pipeline_num_v1('brain.batch_size',20)::int;
   end if;
   insert into pipeline.mapping_build_row_checks(gap_id,module,job_id,result) values(p_gap,module_key,job,response)
     on conflict(gap_id,module,job_id) do update set result=excluded.result,checked_at=now();
   results:=results||jsonb_build_object(module_key,response); if response->>'state'='stopped' then return jsonb_build_object('status','failed','reason','D74_BATCH_STOPPED','module',module_key,'receipt',response); end if;
   if response->>'state'='done' and coalesce((response->>'valid')::integer,0)=0 then refused_count:=refused_count+1;
   elsif response->>'state' is distinct from 'done' then open_count:=open_count+1; end if;
 end loop;
 select coalesce(jsonb_object_agg(key,value) filter(where value->>'status'<>'complete'),'{}') into incomplete
   from jsonb_each(security.mapping_completeness_v1(b.provider_id)->'modules');
 return jsonb_build_object('status',case when open_count>0 then 'wait' when refused_count>0 or incomplete<>'{}' then 'failed' else 'solved' end,
   'reason',case when open_count>0 then 'D74_ROW_CHECK_PENDING' when refused_count>0 then 'NO_VERIFIED_ROWS' when incomplete<>'{}' then 'MAPPING_BLOCKS_UNPROVEN' end,'version',v.version,
   'job',job,'row_checks',results,'missing',incomplete);
end $fn$;
revoke all on function security.mapping_build_qualify_v1(bigint) from public,anon,authenticated,service_role;

-- A new signed action fails closed on older workers. Its only reader uses the checked first-party HTTP document route.
do $wire$
declare src text:=pg_get_functiondef('security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure);
 anchor text:=$old$jsonb_build_object('action', 'page', 'crawl_id'$old$;
begin
 if strpos(src,anchor)=0 then raise exception 's1718: missing capture dispatch'; end if;
 src:=replace(src,$old$case when p_via='provider_small' then jsonb_build_object('provider_small',true,$old$,
   $new$case when p_via in ('provider_small','mapping_build') then jsonb_build_object('provider_small',p_via='provider_small',$new$);
 execute replace(src,anchor,$new$jsonb_build_object('action', case when p_via='mapping_build' then 'mapping_document' else 'page' end, 'crawl_id'$new$);
end $wire$;

-- Resolve the published validator from exact signed field and text receipts for the latest mapping.
create function security.mapping_completeness_v1(p_provider uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare v pipeline.uni_adapter_mapping_versions; yr integer:=extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int;
  min_pages int:=security.pipeline_num_v1('mapping.min_stored_pages',3)::int;
  min_hits int:=security.pipeline_num_v1('mapping.pattern_min_hits',2)::int;
  receipts jsonb; modules jsonb:='{}'; item record; state text; reason text; action text; hits int; calendar_required boolean; calendar_proven boolean;
begin
 select m.* into v from pipeline.uni_adapter_mapping_versions m where m.provider_id=p_provider and m.state<>'retired' order by version desc limit 1;
 if v.version is not null and nullif(v.mapping->>'url_pattern','') is not null then
   with pages as materialized (select * from security.mapping_build_pages_v1(p_provider) where url~(v.mapping->>'url_pattern')),
   signed as (select p.*,f.output fields,t.output->>'text' body from pages p
     join pipeline.reader_job_item_results f on f.evidence_id=p.evidence_id and f.evidence_sha256=p.sha and f.route='fields_v1' and f.status='ok'
     join pipeline.reader_job_items fi on (fi.job_id,fi.evidence_id,fi.route)=(f.job_id,f.evidence_id,f.route) and fi.fenced
     join pipeline.reader_job_manifests m on m.job_id=f.job_id and m.fee_year=yr
      and m.mappings#>>'{0,provider_id}'=p_provider::text and m.mappings#>>'{0,mapping_sha256}'=encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex')
     join pipeline.reader_job_item_results t on t.evidence_id=p.evidence_id and t.evidence_sha256=p.sha and t.route='page_text_v1' and t.status='ok'
     join pipeline.reader_job_items ti on (ti.job_id,ti.evidence_id,ti.route)=(t.job_id,t.evidence_id,t.route) and ti.fenced
     where f.output->'international_view'='true'::jsonb)
   select jsonb_build_object('stored',(select count(*) from pages),'intl',count(distinct course_id),
     'identity',count(distinct course_id) filter(where nullif(fields->>'cricos','') is not null and strpos(body,fields->>'cricos')>0),
     'fees',count(distinct course_id) filter(where fields->>'fee_status'='read' and nullif(fields#>>'{fee,quote}','') is not null and strpos(body,fields#>>'{fee,quote}')>0),
     'intakes',count(distinct course_id) filter(where exists(select from jsonb_array_elements(fields->'intakes') i where nullif(i->>'quote','') is not null and strpos(body,i->>'quote')>0)),
     'english',count(distinct course_id) filter(where nullif(fields#>>'{ielts,quote}','') is not null and strpos(body,fields#>>'{ielts,quote}')>0))
   into receipts from signed;
 end if;
 calendar_required:=exists(select from jsonb_array_elements(case when jsonb_typeof(v.mapping#>'{patterns,intakes}')='array'
    then v.mapping#>'{patterns,intakes}' else '[]' end) x where x->>'kind' in ('month','session'));
 select exists(select from pipeline.calendar_qualify_decisions d join pipeline.evidence_artifacts e on e.id=d.evidence_id and e.content_hash=d.content_hash
    where d.provider_id=p_provider and d.edition_year=yr and d.verdict='approved' and d.approved_at is not null and d.withdrawn_at is null
      and e.storage_path is not null and v.mapping#>>'{calendar,year}'=yr::text and
       (v.mapping#>>'{calendar,evidence_id}'=e.id::text or v.mapping#>'{calendar,evidence}' @> jsonb_build_array(jsonb_build_object('id',e.id)))) into calendar_proven;
 for item in select module,missing,active_version from security.mapping_structure_v1(p_provider)
   union all select 'identity',array_remove(array[case when nullif(v.mapping->>'url_pattern','') is null then 'url_pattern' end,
    case when nullif(v.mapping#>>'{identity,rule}','') is null then 'identity' end],null),null::int
   union all select 'calendar',array_remove(array[case when calendar_required and not calendar_proven then 'edition_calendar_evidence' end],null),null::int
 loop
   hits:=coalesce((receipts->>item.module)::int,0);
   if item.module in ('entry','scholarships') then
     select count(distinct c.evidence_id) into hits from pipeline.current_module_comparison_cases c
      join pipeline.mapping_module_qualifications q on (q.provider_id,q.version,q.module)=(p_provider,v.version,c.module)
      where c.provider_id=p_provider and c.module=item.module and q.result->>'passed'='true';
   end if;
   reason:=case when cardinality(item.missing)>0 then item.missing[1]
     when item.module='calendar' then null
     when coalesce((receipts->>'stored')::int,0)<min_pages then 'stored_pages'
     when coalesce((receipts->>'intl')::int,0)<min_pages then 'international_view'
     when hits<min_hits then 'pattern_hits'
     when item.module='intakes' and calendar_required and not calendar_proven then 'edition_calendar_evidence' end;
   state:=case when reason is null then 'complete' when cardinality(item.missing)>0 then 'missing:'||reason else 'unproven:'||reason end;
   action:=case when reason is null then null when reason in ('mapping','url_pattern') then 'derive_url_pattern'
     when reason in ('stored_pages','international_view') then 'fetch_planned' when reason='page_view' then 'derive_intl_view'
     when reason='edition_calendar_evidence' then 'calendar_lookup' when reason='fee_pattern_or_schedule' then 'fee_schedule_lookup'
     when reason='pattern_hits' then 'qualify_by_row' else 'mine_patterns' end;
   modules:=modules||jsonb_build_object(item.module,jsonb_build_object('status',state,'missing',item.missing,'next_action',action,'hits',hits,'active_version',item.active_version));
 end loop;
 return jsonb_build_object('provider_id',p_provider,'version',v.version,'edition',yr,'modules',modules,'receipts',coalesce(receipts,'{}'));
exception when invalid_regular_expression or invalid_parameter_value or invalid_text_representation then
 return jsonb_build_object('provider_id',p_provider,'version',v.version,'edition',yr,'modules',jsonb_build_object('identity',jsonb_build_object('status','unproven:invalid_mapping','next_action','save_draft')));
end $fn$;
revoke all on function security.mapping_completeness_v1(uuid) from public,anon,authenticated,service_role;

create function public.admin_mapping_completeness_v1(p_provider uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
begin
 if auth.uid() is null or coalesce(security.current_role_rank(),0)<6 then
   raise exception 'Signed Platform Admin required' using errcode='42501'; end if;
 return security.mapping_completeness_v1(p_provider);
end $fn$;
revoke all on function public.admin_mapping_completeness_v1(uuid) from public,anon,authenticated,service_role;
grant execute on function public.admin_mapping_completeness_v1(uuid) to authenticated;

create function security.mapping_build_open_v1(p_provider uuid) returns bigint language plpgsql security definer set search_path='' as $fn$
declare snapshot jsonb; signature text; gap bigint; flag bigint; yr int; last_source timestamptz; last_pilot int;
begin
 perform pg_advisory_xact_lock(hashtextextended('mapping-build:'||p_provider,0));
 if not exists(select from catalogue.providers p join ref.provider_types t on t.id=p.provider_type_id
   where p.id=p_provider and t.code in ('university','university_college') and p.lifecycle_status='active'
     and nullif(p.website,'') is not null and exists(select from pipeline.university_fetch_plans f where f.provider_id=p.id and f.kind='course')
     and exists(select from catalogue.courses c where c.provider_id=p.id and c.lifecycle_status='active' and c.open_to_international)) then return null; end if;
 if exists(select from pipeline.mapping_builds b join pipeline.brain_gap_progress g using(gap_id) where b.provider_id=p_provider and g.state='queued') then return null; end if;
 snapshot:=security.mapping_completeness_v1(p_provider)||jsonb_build_object('class_key','mapping_incomplete');
 if not exists(select from jsonb_each(snapshot->'modules') m where m.value->>'status'<>'complete') then return null; end if;
 yr:=(snapshot->>'edition')::int;
 select max(version) into last_pilot from pipeline.uni_adapter_mapping_versions where provider_id=p_provider and created_by is distinct from 'brain';
 select greatest(
   (select max(updated_at) from pipeline.university_fetch_plans where provider_id=p_provider),
   (select max(greatest(approved_at,withdrawn_at)) from pipeline.calendar_qualify_decisions where provider_id=p_provider and edition_year=yr)
 ) into last_source;
 signature:='mapping:'||yr||':'||coalesce(last_pilot,0)||':'||coalesce(extract(epoch from last_source)::text,'0');
 if exists(select from pipeline.gap_register where scope_kind='university' and scope_key=p_provider::text and module='mapping' and source_key=signature) then return null; end if;
 gap:=security.engine_gap_open_v1('d68_roadblock','university',p_provider::text,p_provider,'mapping',snapshot,'brain-detector',signature);
 insert into pipeline.enrichment_flags(entity,entity_key,provider_id,field,reason_code,reason,source,kind,evidence)
 values('university_mapping',gap::text,p_provider,'mapping','mapping_incomplete','Missing or unproven course mapping blocks','brain-detector','soft',snapshot) returning id into flag;
 insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version) values(gap,flag,'mapping_incomplete',1);
 insert into pipeline.mapping_builds(gap_id,provider_id,edition,initial_version) values(gap,p_provider,yr,(snapshot->>'version')::int);
 return gap;
end $fn$;
revoke all on function security.mapping_build_open_v1(uuid) from public,anon,authenticated,service_role;

create function security.mapping_build_sweep_v1() returns integer language plpgsql security definer set search_path='' as $fn$
declare target record; opened int:=0; cap int:=security.pipeline_num_v1('mapping.autobuild_batch',12)::int;
begin
 if not pg_try_advisory_xact_lock(hashtextextended('mapping-build-sweep',0)) then return 0; end if;
 for target in select p.id from catalogue.providers p join ref.provider_types t on t.id=p.provider_type_id
  left join (select a.value::uuid id,ord from pipeline.platform_toolset_settings s cross join lateral jsonb_array_elements_text(case when s.key='mapping.build_order' then s.value else '[]' end) with ordinality a(value,ord)
    where s.toolset_key='pipeline' and s.key='mapping.build_order') priority on priority.id=p.id
  where t.code in ('university','university_college') and p.lifecycle_status='active' and p.website is not null
   and exists(select from pipeline.university_fetch_plans f where f.provider_id=p.id and f.kind='course')
  order by priority.ord nulls last,p.id
 loop
   if security.mapping_build_open_v1(target.id) is not null then opened:=opened+1; end if;
   exit when opened>=cap;
 end loop;
 return opened;
end $fn$;
revoke all on function security.mapping_build_sweep_v1() from public,anon,authenticated,service_role;

create function security.mapping_build_onboard_v1() returns trigger language plpgsql security definer set search_path='' as $fn$
begin
 if tg_table_name='providers' then perform security.mapping_build_open_v1(new.id);
 else perform security.mapping_build_open_v1(new.provider_id); end if;
 return new;
end $fn$;
revoke all on function security.mapping_build_onboard_v1() from public,anon,authenticated,service_role;
create trigger mapping_onboarding after insert on pipeline.provider_onboarding for each row execute function security.mapping_build_onboard_v1();
create trigger mapping_provider_classified after insert or update of provider_type_id on catalogue.providers for each row execute function security.mapping_build_onboard_v1();

insert into pipeline.brain_roadblock_classes(class_key,label,detector,scope_kind,escalation)
 values('mapping_incomplete','University mapping incomplete','University onboarding and daily evidence check','provider','exhausted');
insert into pipeline.brain_playbooks(class_key,version,active) values('mapping_incomplete',1,true);
insert into pipeline.brain_action_routes(action_kind,toolset_key,target,execution_mode,required_gate)
select action,'pipeline',handler::regprocedure,'registered_service',proof from (values
 ('fetch_planned','security.mapping_build_fetch_v1(bigint)','Scoped existing SHA or governed first-party HTTP'),
 ('derive_url_pattern','security.mapping_build_derive_v1(bigint,text)','Multiple independently bound course paths'),
 ('derive_intl_view','security.mapping_build_derive_v1(bigint,text)','Printed course code and international fee context'),
 ('mine_patterns','security.mapping_build_derive_v1(bigint,text)','Literal matching course text and edition'),
 ('calendar_lookup','security.mapping_build_derive_v1(bigint,text)','Approved calendar with source hash and scoped dates'),
 ('fee_schedule_lookup','security.mapping_build_derive_v1(bigint,text)','Current official fee schedule registration'),
 ('save_draft','security.mapping_build_save_v1(bigint)','Add missing evidenced blocks to the current version under lock'),
 ('qualify_by_row','security.mapping_build_qualify_v1(bigint)','Exact signed draft job and native row-level D74 receipts')) x(action,handler,proof);
insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,success_test,max_attempts,enabled)
select 'mapping_incomplete',1,ord,action,'pipeline',0,action||'_receipt',2,true from unnest(array[
 'fetch_planned','derive_url_pattern','derive_intl_view','mine_patterns','calendar_lookup','fee_schedule_lookup','save_draft','qualify_by_row']) with ordinality x(action,ord);

CREATE OR REPLACE FUNCTION security.brain_governed_work_v1(p_limit integer)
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
          and step.success_test=step.action_kind||'_receipt'))
        and not exists(select from pipeline.recovery_actions e where e.rule_key='brain_stall_observe'
          and e.scope_key=a.gap_id::text and e.result->>'position'=step.position::text and e.result->>'outcome'='advance')
      order by step.position limit 1
    ) s on true
    where a.state='queued' and a.next_at<=now() and (s.position is not null
      or a.class_key in ('plan_gate_failure','qualification_dispatch_blocked','mapping_incomplete')
      or (a.class_key='stall' and not exists (
        select from pipeline.brain_playbook_steps step where (step.class_key,step.version)=(a.class_key,a.version)
          and step.enabled and (step.action_kind,step.success_test)=('observe_dispatcher','dispatch_progress'))))
    order by a.next_at,a.gap_id limit least(p_limit,200) for update of a skip locked
  loop
    started:=clock_timestamp();
    if item.action_kind='playbook_step_disabled' then
      observation:=jsonb_build_object('status','failed','reason','PLAYBOOK_STEP_DISABLED_OR_EXHAUSTED');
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
    select count(*)+1 into step_attempt from pipeline.recovery_actions e
    where e.rule_key='brain_stall_observe' and e.scope_key=item.gap_id::text and e.result->>'position'=item.position::text;
    outcome:=case observation->>'status'
      when 'solved' then 'solved'
      when 'advance' then 'advance'
      when 'wait' then case when now()<item.opened_at+make_interval(mins=>wait_minutes) then 'wait' else 'exception' end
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

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,note)
select 'mapping-build-daily',null,'select security.mapping_build_sweep_v1()',md5('select security.mapping_build_sweep_v1()'),
 schedule,rollup_group,priority+1,true,mode,expected_ms,'Open evidence-backed mapping gaps for university onboarding.'
 from pipeline.rollup_targets where target_code='provider-priority-refresh';
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('mapping-build-daily','Platform upkeep',22,'Check university mappings','Open missing university mapping blocks for the registered brain playbook.',6,true,null);

-- Only register work here. Normal dispatch owns captures, draft saves and row validation after commit.
select security.mapping_build_sweep_v1();
insert into pipeline.release_records(release,migration_version,functions)
select 's1718','20261213144600',jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure))) from unnest(array[
 'security.mapping_fill_missing_v1(jsonb,jsonb)','security.mapping_structure_v1(uuid)','security.mapping_completeness_v1(uuid)',
 'security.mapping_build_pages_v1(uuid)','security.mapping_build_fetch_v1(bigint)','security.mapping_build_text_v1(bigint)',
 'security.mapping_build_regex_literal_v1(text)','security.mapping_build_derive_v1(bigint,text)','security.mapping_build_save_v1(bigint)',
 'security.mapping_build_qualify_v1(bigint)','security.mapping_build_open_v1(uuid)','security.mapping_build_sweep_v1()',
 'security.mapping_build_onboard_v1()','public.admin_mapping_completeness_v1(uuid)','security.brain_governed_work_v1(integer)','security.ondemand_page_capture_v2(uuid,text,text,text,text,text)']) f;
-- Transaction-only cases. All samples come from exact signed reader output, under its original course and provider.
do $cases$
declare original jsonb:='{"patterns":{"fee":"pilot-explicit","skip":[],"disabled":{}},"flag":false,"empty":null}';
 expected jsonb; action text; g bigint; n int; res jsonb; v int; doc jsonb; pid uuid; active_before jsonb; active_after jsonb;
begin
 expected:=original||jsonb_build_object('patterns',original->'patterns'||'{"intake":"new"}'::jsonb);
 if security.mapping_fill_missing_v1(original,'{"patterns":{"fee":"overwrite","intake":"new","skip":[1],"disabled":{"value":1}},"flag":true,"empty":"replacement"}')
   is distinct from expected then raise exception 'pilot nested keys or explicit disable overwritten'; end if;
 if (select count(*) from pipeline.brain_playbook_steps s join pipeline.brain_action_routes r using(action_kind,toolset_key)
     where s.class_key='mapping_incomplete' and s.enabled and r.execution_mode='registered_service')<>8 then raise exception 'registered executor count'; end if;
 if exists(select from pipeline.mapping_builds group by provider_id having count(*)>1) then raise exception 'duplicate initial gap'; end if;
 if not exists(select from pipeline.rollup_targets where target_code='mapping-build-daily' and enabled) then raise exception 'daily target disabled'; end if;
 if (select count(*) from cron.job where active)>140 then raise exception 'cron ceiling'; end if;
 if has_function_privilege('authenticated','security.mapping_build_save_v1(bigint)','execute') then raise exception 'private write gate'; end if;
 select jsonb_agg(to_jsonb(x) order by x.provider_id,x.module) into active_before from pipeline.mapping_module_state x;
 update pipeline.platform_toolset_settings set value='3' where key='mapping.build_sample' and toolset_key='pipeline';
 for pid in select distinct col from (values ('4f86e09a-557c-4544-a0a3-3eb5dc8468a9'::uuid),('de6d32b0-f91b-4dd0-a3da-a542f1aba5f2'::uuid),('fac03540-a412-4c76-a5ab-cd338d7760db'::uuid)) p(col) loop
   select gap_id into strict g from pipeline.mapping_builds where provider_id=pid;
   if security.mapping_build_open_v1(pid) is not null then raise exception 'duplicate onboarding gap'; end if;
   doc:=security.mapping_completeness_v1(pid);
   if not (doc->'modules' ?& array['fees','intakes','english','entry','identity','calendar']) then raise exception 'missing validator module %',pid; end if;
   insert into pipeline.mapping_build_sample(gap_id,course_id,evidence_id,sha,url)
   select g,fixture.course_id,a.id,a.content_hash,a.source_url from (values ('fac03540-a412-4c76-a5ab-cd338d7760db'::uuid,'04608cad-30bd-47cd-941d-11222ef2c1f3'::uuid,'cf396f5f-3157-44b9-afd5-e7c8b6fbb820'::uuid,'42a739a0e87509f3e14e80260735178974f1d0197fd2bfe2aa02a6aabd8dfb51','37afb9f03624c1d98d65afab19422139540caf20c323c504bf68adfc921d2e05'),
('fac03540-a412-4c76-a5ab-cd338d7760db'::uuid,'14de089d-c96d-4a16-9e13-8434683fb4f6'::uuid,'e9325311-67fd-468c-b322-ca81453e5e31'::uuid,'52d23b6915ef36bc37e0cfc4874cb9f3de8a400174d05a23cc9063303cc49e6b','e00f8d677503096b2fa777dc252f06bf0f6b006dad52f9103de178b42dacecad'),
('fac03540-a412-4c76-a5ab-cd338d7760db'::uuid,'1d815508-0562-47fa-85bd-9baab5abe7da'::uuid,'ea9b26e7-2421-47ae-9f00-98574fe1e003'::uuid,'8368cfb0d84d41ff2e71545971b28897dfefa788a42ed8d9c0ee6b7fd2988cbf','57841f679107b845db01b9b0f9f8edc7767b046e85d2c0a020ad385abaf42566'),
('4f86e09a-557c-4544-a0a3-3eb5dc8468a9'::uuid,'45e2987a-45db-4d69-8025-7e6bbdb3a9bd'::uuid,'98bd328e-ff02-4ad4-91dd-8e82ca776703'::uuid,'2154b9dda0ae0a72eb3d2d84e05623aac227e7cbd182a9022d632016d714dea7','f2f2839a9544729bb5874fc9fc3d18f6a774e39e5f507b282fda60d9970e529f'),
('4f86e09a-557c-4544-a0a3-3eb5dc8468a9'::uuid,'0406c0c9-8848-425d-bebf-52eef8bedfe9'::uuid,'bd99f86e-caf8-4829-9240-b2c5fd810bb1'::uuid,'f90a714b90902b97e97910bfbff444ea6fff0caf7b6f969315786572ccced4c8','5f7d5aecfd0f086d66909dd6fca882d9d1697c8b629e95f0e447ab5be735aa90'),
('4f86e09a-557c-4544-a0a3-3eb5dc8468a9'::uuid,'04bb220f-1bb4-43a6-85ca-05d23bca586d'::uuid,'1bf9e8bb-75b8-40cf-a39d-eefee60019d8'::uuid,'4f57257270debd05721c8a33e4dada5fa1b23e568bdfa9db83a6a10027371e71','fb8a0f3be6cd4ef5449ed38ecbcd1a4edc21387a08a4ba6730a93aeb411dfcbc'),
('de6d32b0-f91b-4dd0-a3da-a542f1aba5f2'::uuid,'3656bbea-3453-4abf-8e7a-023d474dc039'::uuid,'38369497-4558-4ca7-9762-8a8bf0a46fa5'::uuid,'0a4060e549a2aed1653a087c0bbdd4c777bb5dd764654b3b3a59726d37b95ae8','9528266e96daeb3d35160af9201bfa7ad5447005f31d5078574e2fa8b4dec683'),
('de6d32b0-f91b-4dd0-a3da-a542f1aba5f2'::uuid,'73b24bef-026f-4e67-8acf-74616e633380'::uuid,'11e635b3-131a-403a-a660-76e338d1f91f'::uuid,'56cac3a5e27fc7baaafec5c4badb1918c9e9cab9e4fcc9c2bc4fca0e5296a140','cf3f3da13e8b499e1adf40f0c43f2b63e616907677da6b0f4043be3f129e4989'),
('de6d32b0-f91b-4dd0-a3da-a542f1aba5f2'::uuid,'b6a98c3a-7a5d-4b9a-ae62-3155e9e64d1b'::uuid,'096139e9-f635-4052-b9a9-e63eff9c21b2'::uuid,'fe0befbbb22a1016288b0e964d5cbc2ff361617fad9b736da9078ab9c845887e','45a7201a197176bf0ac1ceda121749d2efeddda0e2ff4bb8dfaf334c3d2454d2')) fixture(provider_id,course_id,evidence_id,sha,txt_sha)
    join catalogue.courses c on (c.id,c.provider_id)=(fixture.course_id,fixture.provider_id)
    join pipeline.evidence_artifacts a on (a.id,a.content_hash)=(fixture.evidence_id,fixture.sha)
    where fixture.provider_id=pid and exists(select from pipeline.reader_job_item_results rr join pipeline.reader_job_items i using(job_id,route,evidence_id)
      where rr.evidence_id=a.id and rr.evidence_sha256=a.content_hash and rr.route='page_text_v1' and rr.status='ok' and i.fenced
       and encode(sha256(convert_to(rr.output->>'text','UTF8')),'hex')=fixture.txt_sha);
   get diagnostics n=row_count; if n<>3 then raise exception 'byte-for-byte fixture mismatch for %: %',pid,n; end if;
   res:=security.mapping_build_fetch_v1(g);
   if res->>'status'<>'advance' or (res->>'stored_courses')::int<>3 or exists(select from pipeline.mapping_build_pages where gap_id=g) then raise exception 'stored sample was refetched %',res; end if;
   foreach action in array array['derive_url_pattern','derive_intl_view','mine_patterns','calendar_lookup','fee_schedule_lookup'] loop
     res:=security.mapping_build_derive_v1(g,action);
     if res->>'status'<>'advance' then raise exception 'evidence step failed % %',action,res; end if;
   end loop;
   res:=security.mapping_build_save_v1(g);
   if pid='fac03540-a412-4c76-a5ab-cd338d7760db' then
     if res->>'version' is null then raise exception 'ECU draft was not saved: %',res; end if;
     v:=(res->>'version')::int;
     select mapping into strict doc from pipeline.uni_adapter_mapping_versions where provider_id=pid and version=v and state='draft' and created_by='brain';
     if doc->>'url_pattern' is null or doc#>>'{page_view,type}' is null then raise exception 'ECU URL and international view unproved %',doc; end if;
     if (security.mapping_build_save_v1(g)->>'version')::int is distinct from v then raise exception 'duplicate saved version'; end if;
     res:=security.mapping_build_qualify_v1(g);
     if res->>'reason' is distinct from 'QUALIFICATION_SUBMITTED' or res->>'job' is null then raise exception 'ECU did not submit exact draft: %',res; end if;
     if security.mapping_build_qualify_v1(g)->>'job' is distinct from res->>'job' then raise exception 'qualification retry scheduled another job'; end if;
     if not exists(select from pipeline.reader_job_manifests m where m.job_id=(res->>'job')::uuid and m.items_count=3 and m.pilot_tag='module-qualification'
       and m.mappings#>>'{0,mapping_version}'=v::text and m.mappings#>>'{0,mapping_sha256}'=encode(sha256(convert_to(doc::text,'UTF8')),'hex'))
       then raise exception 'unbound qualification manifest'; end if;
   end if;
 end loop;
 select jsonb_agg(to_jsonb(x) order by x.provider_id,x.module) into active_after from pipeline.mapping_module_state x;
 if active_after is distinct from active_before then raise exception 'drafting changed D56 activation'; end if;
end $cases$;
