-- Replaces: rollback-only reader-gap integration.
-- Retires: nothing.
-- Replaces: security.field_extract_frame_v1(), security.field_extract_agreement_v1(), security.field_extract_sample_v1(), security.field_extract_tick_v1(), security.field_extract_dispatch_fields_v1(uuid), public.admin_ai_qualification_set_v1(text,text,text,text,text), security.field_extract_coverage_v1(text).

-- Retires: nothing.

do $pre$ begin

 if md5(pg_get_functiondef('security.field_extract_frame_v1()'::regprocedure)) is distinct from '4b87f053d3dfab95831a46a3d37f3051' then raise exception 'D73 predecessor changed: security.field_extract_frame_v1()'; end if;

 if md5(pg_get_functiondef('security.field_extract_agreement_v1()'::regprocedure)) is distinct from '4347f42be1cc208e073bed8628b5aa98' then raise exception 'D73 predecessor changed: security.field_extract_agreement_v1()'; end if;

 if md5(pg_get_functiondef('security.field_extract_sample_v1()'::regprocedure)) is distinct from '75ff38b0db4588f6908189a110707cac' then raise exception 'D73 predecessor changed: security.field_extract_sample_v1()'; end if;

 if md5(pg_get_functiondef('security.field_extract_tick_v1()'::regprocedure)) is distinct from '29d0715680854cf3dd272e72ad5714b3' then raise exception 'D73 predecessor changed: security.field_extract_tick_v1()'; end if;

 if md5(pg_get_functiondef('security.field_extract_dispatch_fields_v1(uuid)'::regprocedure)) is distinct from 'c8617d0402a535b700859b561ae0b451' then raise exception 'D73 predecessor changed: security.field_extract_dispatch_fields_v1(uuid)'; end if;

 if md5(pg_get_functiondef('public.admin_ai_qualification_set_v1(text,text,text,text,text)'::regprocedure)) is distinct from 'ca994788b4c7e63851781f1afc67b18b' then raise exception 'D73 predecessor changed: public.admin_ai_qualification_set_v1(text,text,text,text,text)'; end if;

 if md5(pg_get_functiondef('security.field_extract_coverage_v1(text)'::regprocedure)) is distinct from '2df9df84581816a4cd20e03db3e7afa1' then raise exception 'D73 predecessor changed: security.field_extract_coverage_v1(text)'; end if;

end $pre$;

-- The shared priority request identifies the approved institutions even after its capture window closes.
alter table pipeline.field_extract_pages add unique(id,provider_id), add unique(id,course_id);
create table pipeline.field_extract_sample_slots (
 slot integer primary key check (slot > 0),
 required_provider uuid unique references catalogue.providers(id),
 page_id uuid unique references pipeline.field_extract_pages(id),
 course_id uuid unique references catalogue.courses(id),
 foreign key(page_id,required_provider) references pipeline.field_extract_pages(id,provider_id),
 foreign key(page_id,course_id) references pipeline.field_extract_pages(id,course_id),
 check ((page_id is null) = (course_id is null))
);
alter table pipeline.field_extract_sample_slots enable row level security;
revoke all on pipeline.field_extract_sample_slots from public, anon, authenticated, service_role;
comment on table pipeline.field_extract_sample_slots is 'Fixed sample positions. An unfilled named position is visible and cannot be used by another provider.';

insert into pipeline.field_extract_sample_slots(slot,required_provider)
select p.pos,p.id from pipeline.on_demand_requests r
cross join lateral unnest(r.provider_ids) with ordinality p(id,pos)
where r.id='4effa5c5-4dfa-4219-9d9f-760ee100d9bd';
do $cohort$
declare wanted integer:=security.pipeline_num_v1('ai_reader.sample_pages',200)::integer;
begin
 if wanted<>200 or (select count(*) from pipeline.field_extract_sample_slots)<>19 then
   raise exception 'D73 requires 19 named providers in a 200-page sample';
 end if;
 -- Changing a billed or graded comparison frame needs explicit reconciliation.
 if exists(select from pipeline.field_extract_reads r join pipeline.field_extract_pages p on p.id=r.page_id
    where p.phase='sample' and (r.reserved_at is not null or r.claimed_at is not null))
 or exists(select from pipeline.field_extract_verdicts) then raise exception 'sample already has reservations or verdicts'; end if;
 insert into pipeline.field_extract_sample_slots(slot) select n from generate_series(20,wanted) n;
end $cohort$;



-- A registered course URL supplies a candidate. Only current signed text printing that course's own code binds it.
create function security.field_extract_link_candidates_v1(p_provider uuid)
returns table(course_id uuid,code text,evidence_id uuid,sha text,url text)
language sql stable security definer set search_path='' as $fn$
 with urls as (
   select c.id,c.course_code,l.url from catalogue.courses c join catalogue.course_links l on l.course_id=c.id and l.status='active'
   where c.provider_id=p_provider and c.lifecycle_status='active' and c.open_to_international
   union
   select c.id,c.course_code,f.url from catalogue.courses c join pipeline.university_fetch_plans f on f.course_id=c.id and f.provider_id=c.provider_id
   where c.provider_id=p_provider and c.lifecycle_status='active' and c.open_to_international and f.kind='course' and f.match_by in ('code','title_slug')
 ), owned as materialized (
   select u.* from urls u where u.course_code~'^[0-9]{6}[A-Za-z0-9]$' and security.provider_page_host_v1(p_provider,u.url)='own'
 ) select u.id,u.course_code,latest.id,latest.content_hash,latest.source_url from owned u cross join lateral (
   select e.id,e.content_hash,e.source_url from pipeline.evidence_artifacts e where e.source_url=u.url and e.mime_type like 'text/%'
     and e.content_hash~'^[0-9a-f]{64}$' and e.storage_path is not null and (e.valid_to is null or e.valid_to>now())
     and coalesce(pipeline.evidence_provider_v1(e.entity_id,e.metadata,e.id),p_provider)=p_provider
   order by e.captured_at desc nulls last,e.id limit 1
 ) latest;
$fn$;
revoke all on function security.field_extract_link_candidates_v1(uuid) from public,anon,authenticated,service_role;

create function security.field_extract_bound_pages_v1(p_provider uuid)
returns table(course_id uuid,evidence_id uuid,sha text,url text)
language sql stable security definer set search_path='' as $fn$
 with mapped as materialized (select * from security.mapping_build_pages_v1(p_provider)),
 linked as (
  select c.course_id,c.evidence_id,c.sha,c.url from security.field_extract_link_candidates_v1(p_provider) c
  where not exists(select from mapped) and exists(
   select from pipeline.reader_job_item_results r join pipeline.reader_job_items i on (i.job_id,i.evidence_id,i.route)=(r.job_id,r.evidence_id,r.route)
   join pipeline.reader_job_manifests m on m.job_id=r.job_id and m.route=r.route
   where r.route='page_text_v1' and r.status='ok' and i.fenced and r.evidence_id=c.evidence_id and r.evidence_sha256=c.sha
    and m.items @> jsonb_build_array(jsonb_build_object('evidence_id',c.evidence_id,'sha256',c.sha))
    and (r.output->>'text')~*('(^|[^a-z0-9])'||c.code||'([^a-z0-9]|$)'))
 ) select * from mapped union all
   (select distinct on(l.course_id) l.* from linked l order by l.course_id,l.url,l.evidence_id);
$fn$;
revoke all on function security.field_extract_bound_pages_v1(uuid) from public,anon,authenticated,service_role;

create table pipeline.field_extract_binding_jobs (
 provider_id uuid not null references catalogue.providers(id),evidence_id uuid not null references pipeline.evidence_artifacts(id),
 sha text not null,job_id uuid not null references pipeline.reader_submissions(job_id),
 primary key(provider_id,evidence_id,sha)
);
comment on table pipeline.field_extract_binding_jobs is 'Tracks retained official page checks for named D73 sample providers without bound course evidence.';
alter table pipeline.field_extract_binding_jobs enable row level security;
revoke all on table pipeline.field_extract_binding_jobs from public,anon,authenticated,service_role;

create function security.field_extract_bind_missing_v1() returns integer
language plpgsql security definer set search_path='' as $fn$
declare item record; submission jsonb; total integer:=0;
begin
 for item in
   select distinct on(s.slot) s.required_provider provider_id,c.evidence_id,c.sha from pipeline.field_extract_sample_slots s
   cross join lateral security.field_extract_link_candidates_v1(s.required_provider) c
   where s.required_provider is not null and s.page_id is null and
    not exists(select from pipeline.field_extract_binding_jobs b where b.provider_id=s.required_provider and b.evidence_id=c.evidence_id and b.sha=c.sha)
    and not exists(select from pipeline.reader_job_item_results r join pipeline.reader_job_items i on (i.job_id,i.evidence_id,i.route)=(r.job_id,r.evidence_id,r.route)
      where r.evidence_id=c.evidence_id and r.evidence_sha256=c.sha and r.route='page_text_v1' and i.fenced and r.status='ok')
    and not exists(select from pipeline.reader_job_manifests m join pipeline.reader_jobs j on j.id=m.job_id
     where m.route='page_text_v1' and j.finished_at is null and m.items @> jsonb_build_array(jsonb_build_object('evidence_id',c.evidence_id,'sha256',c.sha)))
   order by s.slot,c.course_id,c.url,c.evidence_id
 loop
   submission:=public.svc_ondemand_submit_v1(item.provider_id,'page_text_v1',array[item.evidence_id],'field-extract-binding',null,null,'D73 verify printed course code in retained evidence');
   if jsonb_array_length(submission->'jobs')=1 then
    insert into pipeline.field_extract_binding_jobs values(item.provider_id,item.evidence_id,item.sha,(submission->'jobs'->>0)::uuid);
    total:=total+1;
   end if;
 end loop;
 return total;
end $fn$;
revoke all on function security.field_extract_bind_missing_v1() from public,anon,authenticated,service_role;


CREATE FUNCTION security.field_extract_provider_frame_v1(p_provider uuid)
 RETURNS TABLE(provider_id uuid, course_id uuid, evidence_id uuid, sha text, source_url text, priority boolean, wave integer, rank_position integer, refs text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select p.id,c.id,g.evidence_id,g.sha,g.url,rank.provider_id is not null,coalesce(rank.wave,3),coalesce(rank.position,2147483647),
 concat_ws(',',case when exists(select from catalogue.course_fees f where f.course_id=c.id and f.status='active' and f.audience='international' and f.amount>0 and f.fee_year=2027) then 'fee' end,
   case when exists(select from catalogue.course_intakes i where i.course_id=c.id and i.status='active' and extract(year from i.start_date)=2027) then 'intakes' end,
   case when exists(select from catalogue.course_english_requirements e where e.course_id=c.id and e.status='active' and (e.overall_score is not null or e.score_grade is not null)) then 'english' end)
 from catalogue.providers p join ref.countries country on country.id=p.country_id and country.iso_alpha2='AU'
 join ref.provider_types t on t.id=p.provider_type_id left join pipeline.field_extract_priorities rank on rank.provider_id=p.id
 cross join lateral security.field_extract_bound_pages_v1(p.id) g join catalogue.courses c on c.id=g.course_id and c.provider_id=p.id
 join pipeline.evidence_artifacts e on e.id=g.evidence_id and e.mime_type like 'text/%'
 where (p_provider is null or p.id=p_provider) and p.lifecycle_status='active' and
   (t.code='university' or rank.wave=1 or exists(select from pipeline.field_extract_sample_slots slot where slot.required_provider=p.id));
$function$;


revoke all on function security.field_extract_provider_frame_v1(uuid) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION security.field_extract_frame_v1()
 RETURNS TABLE(provider_id uuid, course_id uuid, evidence_id uuid, sha text, source_url text, priority boolean, wave integer, rank_position integer, refs text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select * from security.field_extract_provider_frame_v1(null)
$function$;

create function security.field_extract_reference_values_v1(p_course uuid) returns jsonb language sql stable security definer set search_path='' as $ref$ select jsonb_strip_nulls(jsonb_build_object(
   'fee',(select jsonb_agg(to_jsonb(f) order by f.id) from catalogue.course_fees f where f.course_id=p_course and f.status='active'
     and f.audience='international' and f.amount is not null and f.fee_year=2027),
   'intakes',(select jsonb_agg(to_jsonb(i) order by i.id) from catalogue.course_intakes i where i.course_id=p_course and i.status='active'
     and extract(year from i.start_date)=2027),
   'english',(select jsonb_agg(to_jsonb(e) order by e.id) from catalogue.course_english_requirements e where e.course_id=p_course and e.status='active')
  )) $ref$;

revoke all on function security.field_extract_reference_values_v1(uuid) from public,anon,authenticated,service_role;

create or replace function security.field_extract_sample_v1() returns integer
language plpgsql security definer set search_path='' as $fn$
declare filled integer:=0; assigned integer;
begin
 perform pg_advisory_xact_lock(hashtext('field_extract.sample'));
 if not exists(select from pipeline.field_extract_sample_slots where page_id is null) then return 0; end if;

 -- Fill named positions first. Prefer a prepared sample from this course, then the deterministic hash order.
 with needed as materialized (
   select slot,required_provider from pipeline.field_extract_sample_slots where required_provider is not null and page_id is null
 ), choices as materialized (
   select n.slot,f.* from needed n cross join lateral (
     select frame.* from security.field_extract_provider_frame_v1(n.required_provider) frame
     left join pipeline.field_extract_pages old on old.course_id=frame.course_id and old.page_sha256=frame.sha
       and old.prompt_version='field-extract-ai-v1' and old.phase='sample'
     where frame.refs<>'' and not exists(select from pipeline.field_extract_sample_slots used where used.course_id=frame.course_id)
     order by (old.id is not null) desc,md5(frame.course_id::text||frame.sha),frame.course_id limit 1
   ) f
 ), pinned as (
   insert into pipeline.field_extract_pages as p(course_id,provider_id,evidence_id,page_sha256,source_url,prompt_version,phase,requested_fields,reference_fields,reference_values,priority)
   select course_id,provider_id,evidence_id,sha,source_url,'field-extract-ai-v1','sample',array['fee','intakes','english'],
    string_to_array(refs,','),security.field_extract_reference_values_v1(course_id),true from choices
   on conflict(course_id,page_sha256,prompt_version) do update set priority=true where p.phase='sample'
   returning id,course_id
 ) update pipeline.field_extract_sample_slots s set page_id=p.id,course_id=p.course_id from choices c join pinned p using(course_id)
   where s.slot=c.slot and s.page_id is null and s.required_provider=c.provider_id;
 get diagnostics filled=row_count;

 -- Keep as many previously selected pages as possible, spread across providers. Reserve all empty named places.
 with free as (
   select slot,row_number() over(order by slot) seq from pipeline.field_extract_sample_slots where page_id is null and required_provider is null
 ), ranked as (
   select p.id,p.course_id,p.provider_id,rank.wave,rank.position,row_number() over(partition by p.provider_id order by md5(p.course_id::text||p.page_sha256),p.id)
     +(select count(*) from pipeline.field_extract_sample_slots s where s.page_id is not null and s.required_provider=p.provider_id) pos
   from pipeline.field_extract_pages p left join pipeline.field_extract_priorities rank on rank.provider_id=p.provider_id
   where p.phase='sample' and p.prompt_version='field-extract-ai-v1' and cardinality(p.reference_fields)>0
     and not exists(select from pipeline.field_extract_sample_slots s where s.course_id=p.course_id)
 ), ordered as (
   select id,course_id,row_number() over(order by pos,wave nulls last,position nulls last,md5(provider_id::text),course_id) seq from ranked
 ) update pipeline.field_extract_sample_slots s set page_id=o.id,course_id=o.course_id from free f join ordered o using(seq) where s.slot=f.slot;
 get diagnostics assigned=row_count;
 return filled+assigned;
end $fn$;


create function security.field_extract_field_passed_v1(expected bigint,assessed bigint,agreed bigint,threshold numeric) returns boolean
language sql immutable strict set search_path='' as $fn$
 select expected>0 and assessed=expected and agreed between 0 and assessed and agreed::numeric>=expected*greatest(0.95,threshold);
$fn$;
revoke all on function security.field_extract_field_passed_v1(bigint,bigint,bigint,numeric) from public,anon,authenticated,service_role;

create function security.field_extract_sample_measured_v1() returns boolean language sql stable security definer set search_path='' as $fn$
 select count(*)=200 and count(required_provider)=19 and count(page_id)=200 and bool_and(
   exists(select from pipeline.field_extract_reads r where r.page_id=s.page_id and r.state='done' and r.claimed_at is not null)
   and not exists(select from pipeline.field_extract_reads r where r.page_id=s.page_id and r.state not in ('done','held')))
 from pipeline.field_extract_sample_slots s;
$fn$;
revoke all on function security.field_extract_sample_measured_v1() from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION security.field_extract_agreement_v1()
 RETURNS TABLE(field text, expected bigint, assessed bigint, agreed bigint, eligible boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 with grades as (
   select f.field,count(*) expected,count(v.page_id) assessed,count(*) filter(where v.verdict='agree') agreed
   from pipeline.field_extract_sample_slots s join pipeline.field_extract_pages p on p.id=s.page_id cross join lateral unnest(p.reference_fields) f(field)
   left join pipeline.field_extract_verdicts v on v.page_id=p.id and v.field=f.field
   where p.phase='sample' and p.prompt_version='field-extract-ai-v1' group by f.field
 )
 select field,expected,assessed,agreed,security.field_extract_sample_measured_v1()
   and security.field_extract_field_passed_v1(expected,assessed,agreed,security.pipeline_num_v1('ai_reader.agreement_min',0.95))
   and field=any(security.field_extract_fields_v1()) from grades;
$function$;


create table pipeline.field_extract_sample_reports(
 relay_id text primary key references pipeline.chat_relays(msg_id),
 prompt_version text not null,grades jsonb not null,reported_at timestamptz not null default now()
);
comment on table pipeline.field_extract_sample_reports is 'Records the independently measured field results and the relay for the complete reserved D73 sample.';
alter table pipeline.field_extract_sample_reports enable row level security;
revoke all on pipeline.field_extract_sample_reports from public,anon,authenticated,service_role;

create function security.field_extract_report_v1() returns boolean language plpgsql security definer set search_path='' as $fn$
declare grades jsonb; previous jsonb; lines text; cost numeric; unpriced integer; stamp text; relay text; result jsonb;
begin
 if not exists(select from pipeline.field_extract_verdicts)
   or not exists(select from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='ai_reader.authorised_until'
      and now()<(s.value#>>'{}')::timestamptz)
   or exists(select from pipeline.chat_relays where from_code='BUILD' and type='CLOSE BUILD' and created_at>='2026-12-06T12:30:00+11:00')
   or not pg_try_advisory_xact_lock(hashtext('field_extract.report')) then return false; end if;
 if not security.field_extract_sample_measured_v1() then return false; end if;
 select jsonb_object_agg(a.field,jsonb_build_object('agreed',a.agreed,'assessed',a.assessed,'expected',a.expected,'eligible',a.eligible)),
   string_agg(format('%s %s/%s agree (%s%%), %s',a.field,a.agreed,a.expected,round(100*a.agreed::numeric/a.expected,2),
     case when a.eligible then 'qualified for coverage' else 'held as proposals' end),E'\n' order by a.field)
 into grades,lines from security.field_extract_agreement_v1() a where a.expected>0 and a.assessed=a.expected;
 if grades is null then return false; end if;
 select r.grades into previous from pipeline.field_extract_sample_reports r where prompt_version='field-extract-ai-v1' order by reported_at desc,relay_id desc limit 1;
 if previous is not distinct from grades then return false; end if;
 select coalesce(sum(r.actual_usd),0),count(*) filter(where r.claimed_at is not null and r.actual_usd is null)
 into cost,unpriced from pipeline.field_extract_sample_slots s join pipeline.field_extract_reads r on r.page_id=s.page_id;
 select to_char(now() at time zone 'Australia/Sydney','YYYYMMDD-HH24MI') into stamp;
 relay:='BUILD-'||stamp;
 result:=security.relay_post_v1('BUILD','COORD',relay,'COORD-20261206-300','RESULT: D73 measured sample agreement',
   format(E'FROM: BUILD  TO: COORD  AT: %s AEDT\nDONE 200 sampled courses, all 19 named providers represented.\nLIVE READ-BACK\n%s\nNEXT 3 dispatch eligible fields, verify D74 blank-only receipts, read back Website and Zoho.\nSPEND sample US$%s actual recorded, %s claims awaiting final cost.',stamp,lines,cost,unpriced));
 if result->>'ok' is distinct from 'true' or result->>'duplicate'='true' then return false; end if;
 insert into pipeline.field_extract_sample_reports(relay_id,prompt_version,grades) values(relay,'field-extract-ai-v1',grades);
 return true;
end $fn$;
revoke all on function security.field_extract_report_v1() from public,anon,authenticated,service_role;

create function security.field_extract_verdict_report_v1() returns trigger language plpgsql security definer set search_path='' as $fn$
begin
 perform security.field_extract_report_v1();
 return null;
end $fn$;
revoke all on function security.field_extract_verdict_report_v1() from public,anon,authenticated,service_role;
create trigger field_extract_verdict_report after insert or update on pipeline.field_extract_verdicts
for each statement execute function security.field_extract_verdict_report_v1();


create or replace function security.field_extract_coverage_v1(p_scope text) returns integer
language plpgsql security definer set search_path='' as $fn$
declare qualified text[]; item record; original pipeline.field_extract_pages; chosen_id uuid; added text[]; changes integer:=0;
begin
 if p_scope is null or p_scope not in ('priority','all') then return 0; end if;
 select array_agg(field order by field) into qualified from security.field_extract_agreement_v1() where eligible;
 if qualified is null then return 0; end if;
 for item in
   with candidates as (
     select f.*,p.id prior,p.phase,p.requested_fields,p.state,
       array(select unnest(qualified) except select unnest(string_to_array(f.refs,',')) order by 1) missing
     from security.field_extract_frame_v1() f left join pipeline.field_extract_pages p
       on p.course_id=f.course_id and p.page_sha256=f.sha and p.prompt_version='field-extract-ai-v1'
     where (p_scope='all' or f.priority)
       and not exists(select from pipeline.field_extract_sample_slots s where s.page_id=p.id)
   ) select * from candidates where cardinality(missing)>0 and
       (prior is null or (phase='sample' and not exists(select from pipeline.field_extract_reads r where r.page_id=prior and r.reserved_at is not null))
        or (phase='coverage' and not missing <@ requested_fields)) and state is distinct from 'held'
   order by wave,rank_position,provider_id,course_id limit security.pipeline_num_v1('fetch.batch_per_tick',10)::integer
 loop
   insert into pipeline.field_extract_pages(course_id,provider_id,evidence_id,page_sha256,source_url,prompt_version,phase,requested_fields,reference_fields,reference_values,priority)
   values(item.course_id,item.provider_id,item.evidence_id,item.sha,item.source_url,'field-extract-ai-v1','coverage',item.missing,'{}','{}',item.priority)
   on conflict do nothing returning id into chosen_id;
   if chosen_id is not null then changes:=changes+1; continue; end if;
   select * into strict original from pipeline.field_extract_pages where course_id=item.course_id and page_sha256=item.sha and prompt_version='field-extract-ai-v1' for update;
   if exists(select from pipeline.field_extract_sample_slots where page_id=original.id) then continue; end if;
   if original.phase='sample' then
     if exists(select from pipeline.field_extract_reads where page_id=original.id and reserved_at is not null) then continue; end if;
     update pipeline.field_extract_pages set phase='coverage',requested_fields=item.missing where id=original.id;
     update pipeline.field_extract_reads set fields=item.missing where page_id=original.id and state='queued';
   else
     added:=array(select unnest(item.missing) except select unnest(original.requested_fields) order by 1);
     if cardinality(added)=0 then continue; end if;
     update pipeline.field_extract_pages set requested_fields=requested_fields||added where id=original.id;
     -- The original part numbers are immutable. A field qualified later gets each original span once.
     if original.state='ready' then
       insert into pipeline.field_extract_reads(page_id,part,first_char,char_count,fields,model)
       select original.id,(select max(part) from pipeline.field_extract_reads where page_id=original.id)
          +row_number() over(order by span.first_char),span.first_char,span.char_count,added,span.model
       from (select distinct on(first_char) first_char,char_count,model from pipeline.field_extract_reads
          where page_id=original.id order by first_char,part) span;
     end if;
   end if;
   changes:=changes+1;
 end loop;
 return changes;
end $fn$;


CREATE OR REPLACE FUNCTION security.field_extract_dispatch_fields_v1(p_page uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare p pipeline.field_extract_pages; scope_setting text;
begin
 select * into p from pipeline.field_extract_pages where id=p_page;
 if not found or security.pipeline_num_v1('ai_reader.on',0)<>1 then return '{}'; end if;
 if not exists(select from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='ai_reader.authorised_until'
    and now()<(s.value#>>'{}')::timestamptz) then return '{}'; end if;
 if not exists(select from catalogue.providers v join ref.countries c on c.id=v.country_id and c.iso_alpha2='AU'
    join ref.provider_types t on t.id=v.provider_type_id join catalogue.courses course on course.id=p.course_id and course.provider_id=v.id
    join pipeline.evidence_artifacts e on e.id=p.evidence_id and e.content_hash=p.page_sha256 and e.source_url=p.source_url and e.storage_path is not null
    where v.id=p.provider_id and v.lifecycle_status='active' and course.lifecycle_status='active' and course.open_to_international
    and (t.code='university' or exists(select from pipeline.field_extract_sample_slots s where s.required_provider=v.id) or exists(select from pipeline.field_extract_priorities r where r.provider_id=v.id and r.wave=1))
    and (e.valid_to is null or e.valid_to>now()) and security.provider_page_host_v1(v.id,e.source_url)='own') then return '{}'; end if;
 if p.phase='sample' then
   if exists(select from pipeline.field_extract_sample_slots where page_id=p.id) then return security.field_extract_fields_v1(); end if;
   return '{}';
 end if;
 select s.value#>>'{}' into scope_setting from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='ai_reader.coverage_scope';
 if scope_setting is null or scope_setting not in ('priority','all') then return '{}'; end if;
 if scope_setting='priority' then
   if not exists(select from pipeline.field_extract_priorities rank where rank.provider_id=p.provider_id) then return '{}'; end if;
 end if;
 return coalesce((select array_agg(a.field order by a.field) from security.field_extract_agreement_v1() a
   where a.eligible and a.field=any(p.requested_fields) and not (security.field_extract_reference_values_v1(p.course_id) ? a.field)),'{}');
end $function$;


CREATE OR REPLACE FUNCTION security.field_extract_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare page record; pending record; ticket uuid; selected int:=0; prepares int:=0; reads int:=0; active_fields text[];
  per_tick int:=greatest(0,security.pipeline_num_v1('fetch.batch_per_tick',10)::int);
  byte_limit int:=security.pipeline_num_v1('entry.pdf_max_bytes',0)::int;
  sydney_day timestamptz:=date_trunc('day',now() at time zone 'Australia/Sydney') at time zone 'Australia/Sydney'; sydney_spent numeric;
  scope_setting text; coverage_count int:=0; route pipeline.ai_service_routes; gate jsonb; cap numeric; spent numeric; calls int;
  boundary timestamptz:=date_trunc('day',now() at time zone 'UTC') at time zone 'UTC';
begin
 if security.pipeline_num_v1('ai_reader.on',0)<>1 then return jsonb_build_object('state','off'); end if;
 if not exists(select from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='ai_reader.authorised_until'
    and now()<(s.value#>>'{}')::timestamptz) then return jsonb_build_object('state','approval_expired'); end if;
 if not pg_try_advisory_xact_lock(hashtext('field_extract.dispatch')) then return jsonb_build_object('state','busy'); end if;
 if exists(select from pipeline.field_extract_sample_slots where page_id is null) then selected:=security.field_extract_sample_v1(); perform security.field_extract_bind_missing_v1(); end if;
 select s.value#>>'{}' into scope_setting from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='ai_reader.coverage_scope';
 perform security.field_extract_report_v1(); -- retry a minute collision or a verdict received before the last settlement
 coverage_count:=security.field_extract_coverage_v1(scope_setting);
 update pipeline.field_extract_pages set state='queued',lease=null where state='preparing' and sent_at<now()-interval '10 minutes'; -- fixed: replay only a free retained-object read
 for page in select p.id,e.storage_path,p.page_sha256 from pipeline.field_extract_pages p join pipeline.evidence_artifacts e on e.id=p.evidence_id
   and e.content_hash=p.page_sha256 and e.source_url=p.source_url left join pipeline.field_extract_priorities rank on rank.provider_id=p.provider_id
   where p.state='queued' and (p.phase='coverage' or exists(select from pipeline.field_extract_sample_slots s where s.page_id=p.id)) order by coalesce(rank.wave,3),rank.position nulls last,p.selected_at,p.id
   limit per_tick for update of p skip locked loop
   ticket:=gen_random_uuid();
   update pipeline.field_extract_pages set state='preparing',lease=ticket,sent_at=now() where id=page.id;
   perform pipeline.svc_pilot_submit_nonce('ondemand-reader-callback',jsonb_build_object('action','field_extract_prepare','id',page.id,
     'path',page.storage_path,'sha256',page.page_sha256,'byte_limit',byte_limit,'lease',ticket));
   prepares:=prepares+1;
 end loop;
 perform pg_advisory_xact_lock(hashtext('fc_spend:root'));
 update pipeline.field_extract_reads set state='held',reason='CALLBACK_TIMEOUT',ticket_hash=null,
   actual_usd=case when claimed_at is null then 0 end where state in ('reserved','claimed') and reserved_at<now()-interval '10 minutes'; -- fixed: never replay a possibly billed call
 gate:=security.ai_route_gate_v1('field_extract_ai_v1');
 select * into route from pipeline.ai_service_routes where service_code='field_extract_ai_v1' and enabled and cascade=array['qwen3-30b'];
 if not found or not exists(select from pipeline.ai_route_qualifications q where q.service_code='field_extract_ai_v1' and q.model_code='qwen3-30b'
     and q.status='qualified' and q.provisional is false and q.prompt_version='field-extract-ai-v1') or gate->'held' is distinct from 'false'::jsonb or gate->>'model' is distinct from 'qwen/qwen3-30b-a3b-instruct-2507' then
   return jsonb_build_object('state','route_held','prepared_requests',prepares); end if;
 active_fields:=security.field_extract_fields_v1();
 select count(*),coalesce(sum(coalesce(actual_usd,cap_usd)),0) into calls,spent from pipeline.field_extract_reads where reserved_at>=boundary;
 select coalesce(sum(coalesce(actual_usd,cap_usd)),0) into sydney_spent from pipeline.field_extract_reads where reserved_at>=sydney_day;
 for pending in select r.id, live.fields
   from pipeline.field_extract_reads r join pipeline.field_extract_pages p on p.id=r.page_id left join pipeline.field_extract_priorities rank on rank.provider_id=p.provider_id
   cross join lateral (select array(select unnest(r.fields) intersect select unnest(security.field_extract_dispatch_fields_v1(r.page_id)) order by 1) fields) live
   where cardinality(live.fields)>0 and r.state='queued' and r.fields && active_fields and p.state='ready' and (p.phase='coverage' or exists(select from pipeline.field_extract_sample_slots s where s.page_id=p.id))
   order by coalesce(rank.wave,3),rank.position nulls last,p.selected_at,p.id,r.part limit per_tick for update of r skip locked loop
   cap:=least(security.pipeline_num_v1('ai_reader.call_cap_usd',0),least(200,route.daily_usd_cap)-spent,200-sydney_spent,(gate->>'room_usd')::numeric);
   exit when cap<=0 or calls>=route.daily_calls_cap or not security.small_provider_budget_room_v1(0,cap);
   ticket:=gen_random_uuid();
   update pipeline.field_extract_reads set state='reserved',fields=pending.fields,cap_usd=cap,reserved_at=now(),
     ticket_hash=sha256(convert_to(ticket::text,'UTF8')) where id=pending.id;
   perform pipeline.svc_pilot_submit_nonce('ondemand-reader-callback',jsonb_build_object('action','field_extract','id',pending.id,'ticket',ticket));
   reads:=reads+1; spent:=spent+cap; sydney_spent:=sydney_spent+cap; calls:=calls+1;
 end loop;
 return jsonb_build_object('state','ready','selected',selected,'coverage_selected',coverage_count,'prepared_requests',prepares,'model_requests',reads);
end $function$;


CREATE OR REPLACE FUNCTION public.admin_ai_qualification_set_v1(p_service text, p_code text, p_evidence text, p_reason text, p_status text DEFAULT 'qualified'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- Records whether a model is qualified for a service, with the evidence. Platform Admin only; logged. It switches nothing on and never changes a
-- route's switch: a service with no qualified model is seeded switched off, and switching it on is its own step (public.admin_ai_route_set_v1,
-- rank 5, with a reason). A qualified model is handed out only if the route's cascade names it and the route is on.
declare v_reason text := btrim(coalesce(p_reason, '')); v_before jsonb; v_prompt text;
begin
  if auth.uid() is null or security.current_role_rank() < 6 then raise exception 'Platform Admin required' using errcode = '42501'; end if;
  if length(v_reason) < 4 then raise exception 'give a reason (kept in the log)'; end if;
  if p_status is null or p_status not in ('qualified', 'unqualified', 'pending') then raise exception 'status must be qualified, unqualified or pending'; end if;
  if not exists (select 1 from pipeline.ai_service_routes r where r.service_code = p_service) then raise exception 'service % is not in the list', p_service; end if;
  if not exists (select 1 from pipeline.ai_model_catalogue m where m.code = p_code) then raise exception 'model % is not in the list', p_code; end if;
  if p_status = 'qualified' and length(btrim(coalesce(p_evidence, ''))) < 10 then raise exception 'say what the qualification rests on (the evidence)'; end if;
  if p_service='field_extract_ai_v1' and p_status='qualified' then
    -- The gateway owns this version and digest; the browser contract hashes its deployed source.
    if p_code<>'qwen3-30b' or not exists(select from pipeline.ai_model_catalogue m where m.code=p_code
        and m.model_identifier='qwen/qwen3-30b-a3b-instruct-2507') then
      raise exception 'D73 qualification requires the deployed single-model pin';
    end if;
    v_prompt:='field-extract-ai-v1';
  end if;
  select to_jsonb(q) into v_before from pipeline.ai_route_qualifications q where q.service_code = p_service and q.model_code = p_code;
  insert into pipeline.ai_route_qualifications (service_code, model_code, status, provisional, evidence, qualified_at, qualified_by, note, changed_at, prompt_version)
  values (p_service, p_code, p_status, false, nullif(btrim(coalesce(p_evidence, '')), ''), case when p_status = 'qualified' then now() end, case when p_status = 'qualified' then auth.uid() end, v_reason, now(), v_prompt)
  on conflict (service_code, model_code) do update set status = excluded.status, provisional = false, evidence = coalesce(excluded.evidence, pipeline.ai_route_qualifications.evidence),
        prompt_version = case when p_service='field_extract_ai_v1' then excluded.prompt_version else pipeline.ai_route_qualifications.prompt_version end,
        qualified_at = excluded.qualified_at, qualified_by = excluded.qualified_by, note = excluded.note, changed_at = now();
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('ai_models', 'route_qualification', p_service || ' / ' || p_code, jsonb_build_object('before', v_before - 'evidence_detail', 'after', p_status, 'evidence', p_evidence, 'prompt_version', v_prompt, 'prompt_sha256', case when v_prompt is not null then '2119dc1cbf7a8a1534f9eb9705ae1fdfd7bd38437acc845cc342bc5972a8adeb' end, 'reason', v_reason), auth.uid());
  return public.admin_ai_overview_v1();
end $function$;


select security.field_extract_sample_v1();

insert into pipeline.release_records(release,migration_version,functions)
select 's1750','20261213148001',jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure)))
from unnest(array[
 'security.field_extract_link_candidates_v1(uuid)',
 'security.field_extract_bound_pages_v1(uuid)',
 'security.field_extract_bind_missing_v1()',
 'security.field_extract_provider_frame_v1(uuid)',
 'security.field_extract_frame_v1()',
 'security.field_extract_reference_values_v1(uuid)',
 'security.field_extract_sample_v1()',
 'security.field_extract_field_passed_v1(bigint,bigint,bigint,numeric)',
 'security.field_extract_sample_measured_v1()',
 'security.field_extract_agreement_v1()',
 'security.field_extract_report_v1()',
 'security.field_extract_verdict_report_v1()',
 'security.field_extract_coverage_v1(text)',
 'security.field_extract_dispatch_fields_v1(uuid)',
 'security.field_extract_tick_v1()',
 'public.admin_ai_qualification_set_v1(text,text,text,text,text)']) f;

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
comment on table pipeline.page_moved_jobs is 'Pins the original address, signed course evidence and native official-link receipt for each moved-page repair.';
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
select 's1751','20261213148002',jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure)))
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

-- The D73 worker owns preparation, reservations, pin selection, gateway I/O and the callback.
-- Jobs here retain the identity of a single requested course field across immutable signed reads.
create table pipeline.brain_reader_gap_jobs (
 gap_id bigint primary key references pipeline.brain_gap_progress(gap_id),
 page_id uuid not null references pipeline.field_extract_pages(id),
 field text not null check(field in ('fee','intakes','english')),
 opened_at timestamptz not null default now()
);
comment on table pipeline.brain_reader_gap_jobs is 'Pins each course-specific D68 reader gap to its D73 coverage page and field for independent D74 receipt checks.';
alter table pipeline.brain_reader_gap_jobs enable row level security;
revoke all on pipeline.brain_reader_gap_jobs from public,anon,authenticated,service_role;

create function security.brain_reader_gap_queue_v1(p_gap bigint) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare g pipeline.gap_register; flag pipeline.enrichment_flags; f text; course uuid; ev uuid; candidate record;
 page pipeline.field_extract_pages; job pipeline.brain_reader_gap_jobs; scope_setting text;
begin
 select * into strict g from pipeline.gap_register where id=p_gap;
 select fl.* into strict flag from pipeline.brain_gap_progress s join pipeline.enrichment_flags fl on fl.id=s.flag_id
  where s.gap_id=p_gap and s.class_key='reader_gap';
 select * into job from pipeline.brain_reader_gap_jobs where gap_id=p_gap;
 if found then return jsonb_build_object('status','advance','page_id',job.page_id,'field',job.field); end if;
 f:=coalesce(g.evidence->>'field',flag.evidence->>'field',nullif(flag.field,'reader_gap'),g.module);
 f:=case f when 'fees' then 'fee' when 'intake' then 'intakes' else f end;
 if f is null or f not in ('fee','intakes','english') then return jsonb_build_object('status','failed','reason','D73_FIELD_NOT_SCOPED'); end if;
 select c.id into course from catalogue.courses c where c.provider_id=g.provider_id and c.lifecycle_status='active' and c.open_to_international
  and c.id::text=coalesce(g.evidence->>'course_id',flag.evidence->>'course_id',case when flag.entity='course' then flag.entity_key end);
 if course is null then return jsonb_build_object('status','failed','reason','READER_GAP_COURSE_REQUIRED'); end if;
 select e.id into ev from pipeline.evidence_artifacts e where e.id::text=coalesce(g.evidence->>'evidence_id',flag.evidence->>'evidence_id');
 if coalesce(g.evidence->>'evidence_id',flag.evidence->>'evidence_id') is not null and ev is null then
  return jsonb_build_object('status','failed','reason','READER_GAP_EVIDENCE_UNKNOWN'); end if;
 select fr.* into candidate from (
  select raw.*,count(*) over() candidates from security.field_extract_provider_frame_v1(g.provider_id) raw
   where raw.course_id=course and (ev is null or raw.evidence_id=ev)
 ) fr where fr.candidates=1;
 if not found then return jsonb_build_object('status','failed','reason','EXACT_D73_OFFICIAL_COURSE_PAGE_REQUIRED'); end if;
 if f=any(string_to_array(candidate.refs,',')) then return jsonb_build_object('status','failed','reason','FIELD_ALREADY_FILLED'); end if;
 if not exists(select from security.field_extract_agreement_v1() a where a.field=f and a.eligible) then
  return jsonb_build_object('status','wait','reason','D73_FIELD_SAMPLE_UNQUALIFIED','field',f); end if;
 select s.value#>>'{}' into scope_setting from pipeline.platform_toolset_settings s where s.toolset_key='pipeline' and s.key='ai_reader.coverage_scope';
 if security.pipeline_num_v1('ai_reader.on',0)<>1 or not coalesce(scope_setting='all' or (scope_setting='priority' and candidate.priority),false) then
  return jsonb_build_object('status','wait','reason','D73_COVERAGE_SCOPE_HELD'); end if;
 insert into pipeline.field_extract_pages(course_id,provider_id,evidence_id,page_sha256,source_url,prompt_version,phase,requested_fields,reference_fields,reference_values,priority)
 values(course,g.provider_id,candidate.evidence_id,candidate.sha,candidate.source_url,'field-extract-ai-v1','coverage',array[f],'{}','{}',candidate.priority)
 on conflict(course_id,page_sha256,prompt_version) do nothing;
 select * into strict page from pipeline.field_extract_pages where course_id=course and page_sha256=candidate.sha and prompt_version='field-extract-ai-v1' for update;
 if (page.provider_id,page.evidence_id,page.source_url) is distinct from (g.provider_id,candidate.evidence_id,candidate.source_url) then
  return jsonb_build_object('status','failed','reason','PINNED_READER_PAGE_CHANGED'); end if;
 if page.phase='sample' then return jsonb_build_object('status','wait','reason','D73_SAMPLE_SLOT_RESERVED'); end if;
 -- The shared coverage scheduler adds newly qualified fields and any needed passage rows atomically.
 if not f=any(page.requested_fields) then return jsonb_build_object('status','wait','reason','D73_SUPPLEMENTAL_FIELD_PENDING'); end if;
 insert into pipeline.brain_reader_gap_jobs(gap_id,page_id,field) values(p_gap,page.id,f) on conflict(gap_id) do nothing;
 return jsonb_build_object('status','advance','page_id',page.id,'field',f);
end $fn$;
revoke all on function security.brain_reader_gap_queue_v1(bigint) from public,anon,authenticated,service_role;

-- A matching quotation may contain several amounts, dates or scores. Compare the field value too.
create function security.brain_reader_gap_value_v1(p_field text,proposal jsonb,written jsonb) returns boolean
language sql stable set search_path='' as $fn$
 select coalesce(case p_field
  when 'fee' then proposal->'amount'=written->'amount' and upper(proposal->>'currency')=written->>'currency_code'
   and proposal->>'year'='2027' and written->>'fee_year'='2027' and written->>'audience'='international'
   and lower(replace(proposal->>'basis',' ','_')) in ('annual','year','yearly','per_year','first_year','per_annum')
   and written->>'basis' in ('annual','indicative_annual')
  when 'intakes' then proposal->>'year'='2027' and written->>'intake_year'='2027'
   and case when pg_input_is_valid(written->>'start_date','date') and jsonb_typeof(proposal->'dates')='array' then
    exists(select from jsonb_array_elements_text(proposal->'dates') d
      cross join lateral (select (written->>'start_date')::date as intake_date) w
      where lower(d)=any(array[w.intake_date::text,lower(to_char(w.intake_date,'FMDD FMMonth YYYY')),lower(to_char(w.intake_date,'FMDD Mon YYYY')),
       lower(to_char(w.intake_date,'FMMonth FMDD, YYYY')),to_char(w.intake_date,'DD/MM/YYYY'),to_char(w.intake_date,'FMDD/FMMM/YYYY')])) else false end
  when 'english' then lower(proposal->>'test') in ('ielts','ielts academic') and proposal->'overall'=written->'overall_score'
   and jsonb_typeof(proposal->'bands')='object' and (written->'component_scores') @> (proposal->'bands')
   and exists(select from ref.english_tests t where t.id::text=written->>'english_test_id' and upper(t.code)='IELTS')
  else false end,false)
$fn$;
revoke all on function security.brain_reader_gap_value_v1(text,jsonb,jsonb) from public,anon,authenticated,service_role;

create function security.brain_reader_gap_verify_v1(p_gap bigint) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare job pipeline.brain_reader_gap_jobs; page pipeline.field_extract_pages; proof record;
begin
 select * into job from pipeline.brain_reader_gap_jobs where gap_id=p_gap;
 if not found then return jsonb_build_object('status','failed','reason','READER_GAP_PAGE_NOT_PINNED'); end if;
 select * into strict page from pipeline.field_extract_pages where id=job.page_id;
 if page.state='held' then return jsonb_build_object('status','failed','reason',page.reason); end if;
 if not exists(select from pipeline.evidence_artifacts e where e.id=page.evidence_id and e.content_hash=page.page_sha256 and e.source_url=page.source_url and e.storage_path is not null
   and (e.valid_to is null or e.valid_to>now())) then return jsonb_build_object('status','failed','reason','RETAINED_READER_SOURCE_CHANGED'); end if;
 if page.state<>'ready' or not exists(select from pipeline.field_extract_reads r where r.page_id=page.id and job.field=any(r.fields)) then
  return jsonb_build_object('status','wait','reason','D73_PAGE_PREPARATION_PENDING'); end if;
 if exists(select from pipeline.field_extract_reads r where r.page_id=page.id and job.field=any(r.fields) and r.state='held') then
  return jsonb_build_object('status','failed','reason','D73_PASSAGE_HELD'); end if;
 if exists(select from pipeline.field_extract_reads r where r.page_id=page.id and job.field=any(r.fields) and r.state<>'done') then
  return jsonb_build_object('status','wait','reason','D73_GATEWAY_OR_QUALIFICATION_PENDING'); end if;
 with proposals as materialized (
  select r.id,x proposal,x->>'quote' quote from pipeline.field_extract_reads r cross join lateral jsonb_array_elements(r.result->job.field->'proposals') x
   where r.page_id=page.id and job.field=any(r.fields) and r.state='done' and r.claimed_at is not null and r.actual_usd between 0 and r.cap_usd
   and r.model='qwen/qwen3-30b-a3b-instruct-2507' and page.prompt_version='field-extract-ai-v1'
   and nullif(x->>'quote','') is not null and strpos(substr(page.page_text,r.first_char,r.char_count),x->>'quote')>0
 ), accepted as (
  select p.id read_id,w.receipt_id from proposals p join pipeline.d74_row_dispositions w on w.course_id=page.course_id and w.evidence_id=page.evidence_id and w.sha256=page.page_sha256 and w.quote=p.quote
  join pipeline.d74_field_batches b on b.id=w.batch_id and b.reporting_year=2027 and b.provider_id=page.provider_id
   and b.field=case job.field when 'fee' then 'fees' else job.field end
  join pipeline.admin_control_events e on e.id=w.receipt_id and e.action='pilot_write_v1' and e.detail->>'by'='D74' and e.detail->>'quote'=p.quote
   and e.detail#>>'{evidence,sha256}'=page.page_sha256 and e.detail#>>'{evidence,url}'=page.source_url
  cross join lateral (select state from pipeline.pilot_write_outcomes o where o.receipt_event_id=e.id order by o.id desc limit 1) latest
  where security.brain_reader_gap_value_v1(job.field,p.proposal,e.detail->'after')
    and latest.state='valid' and w.proof_ok and e.created_at>=job.opened_at and security.d74_receipt_payload_active_v1(e.detail,page.course_id)
 ) select (select count(*) from proposals) total,(select min(receipt_id) from accepted) receipt into proof;
 if proof.total=0 then return jsonb_build_object('status','failed','reason','D73_NO_VERBATIM_PROPOSAL'); end if;
 if proof.receipt is null then return jsonb_build_object('status','wait','reason','D74_EXACT_ROW_D57_PENDING'); end if;
 return jsonb_build_object('status','solved','page_id',page.id,'field',job.field,'evidence_id',page.evidence_id,'receipt',proof.receipt);
end $fn$;
revoke all on function security.brain_reader_gap_verify_v1(bigint) from public,anon,authenticated,service_role;

-- Version 1 describes D63 planning. Keep its history and shared planner route intact.
insert into pipeline.brain_action_routes(action_kind,toolset_key,target,execution_mode,required_gate) values
 ('reader_gap_queue','pipeline','security.brain_reader_gap_queue_v1(bigint)'::regprocedure,'registered_service','Exact scoped source, blank field and D73 independent sample gate'),
 ('reader_gap_verify','openrouter','security.brain_reader_gap_verify_v1(bigint)'::regprocedure,'registered_service','Native D73 fixed pin and reservation; independently valid exact D74 receipt');
insert into pipeline.brain_playbooks(class_key,version,active) values('reader_gap',2,true);
insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,success_test,max_attempts,enabled)
values ('reader_gap',2,1,'reader_gap_queue','pipeline',0,'d73_coverage_page_pinned',1,true),
 ('reader_gap',2,2,'reader_gap_verify','openrouter',security.pipeline_num_v1('ai_reader.call_cap_usd',0.02),'d74_quote_value_receipt_valid',1,true);

do $cadence$ declare current_cmd text; proposed text;
begin
 select call_sql into strict current_cmd from pipeline.rollup_targets where target_code='university-evidence-steps' and enabled for update;
 if strpos(current_cmd,$old$array['calendar_missing','mapping_incomplete','page_moved']$old$)=0 then raise exception 'University evidence target changed'; end if;
 proposed:=replace(current_cmd,$old$array['calendar_missing','mapping_incomplete','page_moved']$old$,$new$array['calendar_missing','mapping_incomplete','page_moved','reader_gap']$new$);
 update pipeline.rollup_targets set call_sql=proposed,call_md5=md5(proposed) where target_code='university-evidence-steps';
end $cadence$;

do $dispatch$
declare src text:=pg_get_functiondef('security.brain_governed_classes_v1(integer,text[])'::regprocedure);
 pair record;
begin
 for pair in select * from (values
  ($old$or (a.class_key='mapping_incomplete' and r.execution_mode='registered_service'$old$,
   $new$or (a.class_key='reader_gap' and a.version=2 and r.execution_mode='registered_service' and (
      (step.action_kind='reader_gap_queue' and r.target='security.brain_reader_gap_queue_v1(bigint)'::regprocedure and step.success_test='d73_coverage_page_pinned')
      or (step.action_kind='reader_gap_verify' and r.target='security.brain_reader_gap_verify_v1(bigint)'::regprocedure and step.success_test='d74_quote_value_receipt_valid')))
    or (a.class_key='mapping_incomplete' and r.execution_mode='registered_service'$new$),
  ($old$elsif item.class_key='page_moved' then$old$,
   $new$elsif item.class_key='reader_gap' then
     begin
      observation:=case item.action_kind when 'reader_gap_queue' then security.brain_reader_gap_queue_v1(item.gap_id)
       when 'reader_gap_verify' then security.brain_reader_gap_verify_v1(item.gap_id)
       else jsonb_build_object('status','failed','reason','UNREGISTERED_READER_ACTION') end;
     exception when others then
      observation:=jsonb_build_object('status','failed','reason','READER_GAP_EXECUTOR_ERROR','sqlstate',sqlstate,'detail',left(sqlerrm,300));
     end;
    elsif item.class_key='page_moved' then$new$),
  ($old$('mapping_incomplete','calendar_missing','page_moved') then coalesce(wait_since,now())$old$,
   $new$('mapping_incomplete','calendar_missing','page_moved','reader_gap') then coalesce(wait_since,now())$new$)
 ) x(prior,replacement) loop
  if (length(src)-length(replace(src,pair.prior,'')))/length(pair.prior)<>1 then raise exception 'Reader-gap dispatcher anchor changed'; end if;
  src:=replace(src,pair.prior,pair.replacement);
 end loop;
 execute src;
end $dispatch$;

do $cases$ declare fee jsonb:='{"currency":"AUD","basis":"annual","year":2027,"amount":29800}';
 receipt jsonb:='{"currency_code":"AUD","basis":"annual","fee_year":2027,"audience":"international","amount":29800}';
 dates jsonb:='{"year":2027,"dates":["1 March 2027"]}'; stored jsonb:='{"intake_year":2027,"start_date":"2027-03-01"}';
begin
 if not security.brain_reader_gap_value_v1('fee',fee,receipt) then raise exception 'Equal fee refused'; end if;
 if security.brain_reader_gap_value_v1('fee',fee,receipt||'{"amount":29801}') then raise exception 'Different amount accepted'; end if;
 if security.brain_reader_gap_value_v1('fee',fee,receipt||'{"audience":"domestic"}') then raise exception 'Domestic receipt accepted'; end if;
 if security.brain_reader_gap_value_v1('fee',fee||'{"basis":"semester"}',receipt) then raise exception 'Unverified converted unit accepted'; end if;
 if not security.brain_reader_gap_value_v1('intakes',dates,stored) then raise exception 'Equal date refused'; end if;
 if security.brain_reader_gap_value_v1('intakes',dates,stored||'{"start_date":"2027-03-02"}') then raise exception 'Different date accepted'; end if;
 if security.brain_reader_gap_value_v1('intakes',dates,stored||'{"start_date":"not a date"}') then raise exception 'Invalid date accepted'; end if;
 if (select count(*) from pipeline.brain_playbook_steps s join pipeline.brain_playbooks b using(class_key,version) join pipeline.brain_action_routes r using(action_kind,toolset_key) where s.class_key='reader_gap' and b.active and s.enabled and r.target is not null)<>2 then raise exception 'Enabled reader handlers missing'; end if;
 if not exists(select from pipeline.brain_action_routes where action_kind='ai_plan' and target='security.engine_pilot_start_v1()'::regprocedure) then raise exception 'D63 planner changed'; end if;
end $cases$;

-- Exercise the real queue against retained, scoped evidence without granting a qualification.
do $sample_gate$
declare sample record; gap bigint; flag bigint; answer jsonb; claims bigint; info jsonb;
begin
 select c.*,wanted.field into sample from pipeline.field_extract_sample_slots s
  join pipeline.field_extract_pages p on p.id=s.page_id
  cross join lateral security.field_extract_provider_frame_v1(p.provider_id) c
  cross join (values('fee'),('intakes'),('english')) wanted(field)
  where c.course_id=p.course_id and c.evidence_id=p.evidence_id and not wanted.field=any(string_to_array(c.refs,','))
   and not exists(select from security.field_extract_agreement_v1() a where a.field=wanted.field and a.eligible)
  limit 1;
 if not found then raise exception 'No retained sample course with an unqualified missing field available in rollback'; end if;
 info:=jsonb_build_object('class_key','reader_gap','field',sample.field,'course_id',sample.course_id,'evidence_id',sample.evidence_id);
 gap:=security.engine_gap_open_v1('d68_roadblock','university',sample.provider_id::text,sample.provider_id,sample.field,info,'brain-detector','reader-queue-rollback');
 insert into pipeline.enrichment_flags(entity,entity_key,provider_id,field,reason_code,reason,source,kind,evidence)
 values('course',sample.course_id::text,sample.provider_id,sample.field,'reader_gap','Rollback reader gap scope','rollback','soft',info) returning id into flag;
 insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version) values(gap,flag,'reader_gap',2);
 select count(*) into claims from pipeline.field_extract_reads where reserved_at is not null;
 answer:=security.brain_reader_gap_queue_v1(gap);
 if answer->>'reason' is distinct from 'D73_FIELD_SAMPLE_UNQUALIFIED' or exists(select from pipeline.brain_reader_gap_jobs where gap_id=gap) then
  raise exception 'Unqualified reader sample opened work: %',answer; end if;
 if (select count(*) from pipeline.field_extract_reads where reserved_at is not null)<>claims then raise exception 'Rollback unexpectedly reserved a reader call'; end if;
end $sample_gate$;
