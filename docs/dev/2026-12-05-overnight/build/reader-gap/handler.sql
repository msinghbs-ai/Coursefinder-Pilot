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
