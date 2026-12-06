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


CREATE OR REPLACE FUNCTION security.field_extract_provider_frame_v1(p_provider uuid)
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
    select t.version into strict v_prompt from pipeline.prompt_templates t
      where t.service_code=p_service and t.version='field-extract-ai-v1' and t.pinned_models=array[p_code]
        and t.system_sha256='2119dc1cbf7a8a1534f9eb9705ae1fdfd7bd38437acc845cc342bc5972a8adeb'
        and t.system_sha256=encode(sha256(convert_to(t.system_text,'UTF8')),'hex');
  end if;
  select to_jsonb(q) into v_before from pipeline.ai_route_qualifications q where q.service_code = p_service and q.model_code = p_code;
  insert into pipeline.ai_route_qualifications (service_code, model_code, status, provisional, evidence, qualified_at, qualified_by, note, changed_at, prompt_version)
  values (p_service, p_code, p_status, false, nullif(btrim(coalesce(p_evidence, '')), ''), case when p_status = 'qualified' then now() end, case when p_status = 'qualified' then auth.uid() end, v_reason, now(), v_prompt)
  on conflict (service_code, model_code) do update set status = excluded.status, provisional = false, evidence = coalesce(excluded.evidence, pipeline.ai_route_qualifications.evidence),
        prompt_version = case when p_service='field_extract_ai_v1' then excluded.prompt_version else pipeline.ai_route_qualifications.prompt_version end,
        qualified_at = excluded.qualified_at, qualified_by = excluded.qualified_by, note = excluded.note, changed_at = now();
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('ai_models', 'route_qualification', p_service || ' / ' || p_code, jsonb_build_object('before', v_before - 'evidence_detail', 'after', p_status, 'evidence', p_evidence, 'prompt_version', v_prompt, 'reason', v_reason), auth.uid());
  return public.admin_ai_overview_v1();
end $function$;


select security.field_extract_sample_v1();
do $test$
declare before_fill integer; sample_id uuid; historical uuid; attempt integer;
begin
 select count(page_id) into before_fill from pipeline.field_extract_sample_slots;
 if (select count(*) from pipeline.field_extract_sample_slots)<>200 or
    (select count(required_provider) from pipeline.field_extract_sample_slots)<>19 or before_fill<181 then
   raise exception 'incorrect sample size or provider count, filled %',before_fill; end if;
 if exists(select from pipeline.field_extract_sample_slots s join pipeline.field_extract_pages p on p.id=s.page_id
    where s.required_provider is not null and s.required_provider<>p.provider_id or s.course_id<>p.course_id) then
   raise exception 'a different institution or course filled a reserved place'; end if;
 attempt:=security.field_extract_sample_v1();
 if attempt<>0 or (select count(page_id) from pipeline.field_extract_sample_slots)<>before_fill then raise exception 'sample changed on immediate replay'; end if;
 select p.id into strict historical from pipeline.field_extract_pages p where p.phase='sample'
 and not exists(select from pipeline.field_extract_sample_slots s where s.page_id=p.id) limit 1;
 if cardinality(security.field_extract_dispatch_fields_v1(historical))<>0 then raise exception 'retired sample authorised'; end if;
 select s.page_id into strict sample_id from pipeline.field_extract_sample_slots s where s.required_provider is not null and s.page_id is not null limit 1;
 if cardinality(security.field_extract_dispatch_fields_v1(sample_id))=0 then raise exception 'named sample wrongly excluded'; end if;
 if exists(select from security.field_extract_agreement_v1() where eligible) then raise exception 'unassessed sample released coverage'; end if;
 if (select sum(expected) from security.field_extract_agreement_v1())<>(select sum(cardinality(p.reference_fields))
    from pipeline.field_extract_sample_slots s join pipeline.field_extract_pages p on p.id=s.page_id) then raise exception 'wrong verdict denominator'; end if;
 if exists(select from pipeline.ai_route_qualifications where service_code='field_extract_ai_v1' and status='qualified') then
   raise exception 'qualification already recorded, review current state before rehearsing'; end if;
 begin
   perform public.admin_ai_qualification_set_v1('field_extract_ai_v1','qwen3-30b','rollback access test','guard test');
   raise exception 'anonymous qualification accepted';
 exception when insufficient_privilege then null; end;
end $test$;

-- After all observed fields pass, missing named positions still block expansion.
-- The following controls are synthetic and run only inside the rollback transaction.
do $agreement_cases$
declare spare uuid; chosen integer;
begin
 insert into pipeline.field_extract_verdicts(page_id,field,verifier_version,verdict,evidence)
 select s.page_id,f,'rollback-only','agree','{"fixture":true}' from pipeline.field_extract_sample_slots s
 join pipeline.field_extract_pages p on p.id=s.page_id cross join lateral unnest(p.reference_fields) f;
 if exists(select from pipeline.field_extract_sample_slots where page_id is null)
 and exists(select from security.field_extract_agreement_v1() where eligible) then raise exception 'missing named course released full coverage'; end if;
 -- Injecting another provider into a named position must fail before any claim or scoring.
 select a.slot,b.page_id into strict chosen,spare from pipeline.field_extract_sample_slots a join pipeline.field_extract_sample_slots b
 on a.required_provider<>b.required_provider where a.page_id is not null and b.page_id is not null limit 1;
 begin
   update pipeline.field_extract_sample_slots s set required_provider=p.provider_id from pipeline.field_extract_pages p where s.slot=chosen and p.id=spare;
   raise exception 'foreign provider accepted in named position';
 exception when foreign_key_violation or unique_violation then null; end;
 if not security.field_extract_field_passed_v1(100,100,95,0.95)
 or security.field_extract_field_passed_v1(100,100,94,0.5)
 or security.field_extract_field_passed_v1(100,99,99,0.95)
 or security.field_extract_field_passed_v1(0,0,0,0.95)
 or security.field_extract_field_passed_v1(100,100,95,0.96)
 then raise exception 'field agreement threshold, policy floor or incomplete verdict denominator failed'; end if;
end $agreement_cases$;
