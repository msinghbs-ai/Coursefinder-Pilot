-- D74. Rehearse row proof for stored university intakes, independent of module activation.
create function security.d74_intake_proofs_v1(p_provider uuid,p_job uuid,p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date,
  intake_label text, quote text, sha256 text, reason text)
language sql stable security definer set search_path='' as $proof$
  with pages as (
    select result.evidence_id,result.output,e.content_hash,e.source_url,e.storage_path,
      result.evidence_sha256,retained.printed,identity.course_id
    from pipeline.reader_jobs job
    join pipeline.reader_job_manifests manifest on manifest.job_id=job.id
    join catalogue.providers provider on provider.id=p_provider and provider.lifecycle_status='active'
    join ref.countries country on country.id=provider.country_id and country.iso_alpha2='AU'
    join ref.provider_types provider_type on provider_type.id=provider.provider_type_id
      and provider_type.code in ('university','university_college')
    join pipeline.reader_job_item_results result on result.job_id=job.id and result.status='ok'
    join pipeline.evidence_artifacts e on e.id=result.evidence_id
    left join lateral (
      select t.output->>'text' printed from pipeline.reader_job_item_results t
      where t.evidence_id=e.id and t.evidence_sha256=e.content_hash and t.route='page_text_v1'
        and t.status='ok' and nullif(t.output->>'text','') is not null
      order by t.recorded_at desc limit 1
    ) retained on true
    left join lateral (
      select (array_agg(distinct c.id))[1] course_id
      from catalogue.course_registrations cr
      join catalogue.courses c on c.id=cr.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
      where lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=upper(result.output->>'cricos')
      having count(distinct c.id)=1
    ) identity on true
    where job.id=p_job and job.route='fields_v1' and job.state='done' and coalesce(job.finished_at,job.created_at)>=now()-interval '7 days'
      and exists(select from jsonb_array_elements(manifest.mappings) m where m->>'provider_id'=p_provider::text)
  ), reads as (
    select p.*,r.fact,r.ordinal,
      case when pg_input_is_valid(r.fact->>'date','date') then (r.fact->>'date')::date end read_date
    from pages p cross join lateral jsonb_array_elements(case when jsonb_typeof(p.output->'intakes')='array'
      then p.output->'intakes' else '[]'::jsonb end) with ordinality r(fact,ordinal)
  ), scoped as (
    select r.*,location.id campus_id
    from reads r left join lateral (
      select (array_agg(c.id))[1] id from catalogue.campuses c
      where c.provider_id=p_provider and c.status='active' and nullif(btrim(r.fact->>'campus'),'') is not null
        and (lower(btrim(c.name))=lower(btrim(r.fact->>'campus')) or
          regexp_replace(c.name,'^[^-]+ - ','') is distinct from c.name and
          array(select t from regexp_split_to_table(lower(regexp_replace(c.name,'^[^-]+ - ','')),'[^[:alnum:]]+') t
            where t<>'' order by t)=array(select t from regexp_split_to_table(lower(r.fact->>'campus'),'[^[:alnum:]]+') t
            where t<>'' order by t))
      having count(*)=1
    ) location on true
  )
  select r.evidence_id,r.ordinal,r.course_id,r.campus_id,r.read_date,
    coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),r.fact->>'quote',r.content_hash,
    case
      when r.storage_path is null or r.content_hash is null or r.evidence_sha256 is distinct from r.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when r.course_id is null or security.provider_page_host_v1(p_provider,r.source_url) is distinct from 'own' or not (
        exists(select from catalogue.course_links l where l.course_id=r.course_id and l.status='active'
          and l.link_type in ('official_course','official') and l.url=r.source_url)
        or exists(select from pipeline.coverage_course_pages l where l.course_id=r.course_id
          and l.provider_id=p_provider and l.status='bound' and l.evidence_id=r.evidence_id and l.url=r.source_url))
        then 'OFFICIAL_COURSE_BINDING_MISSING'
      when r.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when r.read_date is null or extract(year from r.read_date)<>p_year or r.fact->>'year' is distinct from p_year::text
        then 'TARGET_YEAR_UNPROVED'
      when r.printed is null or not coalesce(security.gdam_printed_v1(r.printed,r.fact->>'quote'),false) then 'QUOTE_NOT_ON_PAGE'
      when nullif(btrim(r.fact->>'campus'),'') is not null and r.campus_id is null then 'CAMPUS_UNPROVED'
      when r.fact->>'kind' is distinct from 'dated' then 'RULE_B_APPROVED_CALENDAR_REQUIRED'
      when not (coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,'FMDD FMMonth YYYY')),false)
        or coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,'DD FMMonth YYYY')),false)
        or coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,'FMMonth FMDD, YYYY')),false))
        then 'DATE_NOT_IN_QUOTE'
      when exists(select from catalogue.course_intakes i where i.course_id=r.course_id and i.status='active'
        and i.intake_year=p_year and i.start_date is not null) then 'FIELD_ALREADY_FILLED'
      else 'ROW_VERIFIED'
    end
  from scoped r order by r.evidence_id,r.ordinal
$proof$;
revoke all on function security.d74_intake_proofs_v1(uuid,uuid,integer) from public,anon,authenticated,service_role;

create function security.d74_batch_must_stop_v1(p_written integer,p_invalid integer) returns boolean
language sql immutable set search_path='' as $threshold$
  select p_written>0 and p_invalid::bigint*100>p_written::bigint*2
$threshold$;
revoke all on function security.d74_batch_must_stop_v1(integer,integer) from public,anon,authenticated,service_role;

create function security.d74_baseline_v1(p_provider uuid,p_module text,p_year integer) returns text
language plpgsql stable security definer set search_path='' as $fn$
declare
  sample_size integer:=security.pipeline_num_v1('mapping.qualify_sample_pages',20)::integer;
  admitted integer;
begin
  if p_module='fees' then
    select count(*) into admitted from (select f.id from catalogue.course_fees f join catalogue.courses c
      on c.id=f.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
      where f.status='active' and f.audience='international' and f.fee_year=p_year
        and f.fee_type='provider_current_tuition' and f.evidence_id is not null
      limit sample_size) sample;
    return case when admitted<sample_size then 'sample_only' else 'admitted' end;
  elsif p_module='intakes' then
    select count(*) into admitted from (select i.id from catalogue.course_intakes i join catalogue.courses c
      on c.id=i.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
      where i.status='active' and i.intake_year=p_year and i.start_date is not null and i.evidence_id is not null
      limit sample_size) sample;
    return case when admitted<sample_size then 'sample_only' else 'admitted_subset' end;
  end if;
  raise exception 'D74: unsupported field baseline';
end $fn$;
revoke all on function security.d74_baseline_v1(uuid,text,integer) from public,anon,authenticated,service_role;

do $baseline$
declare
  d text:=pg_get_functiondef('security.workflow_requalify_stage_v1(uuid,text,jsonb)'::regprocedure);
  anchor text:=$old$case when work.module='intakes' then 'admitted_subset' else 'admitted' end);$old$;
begin
  if md5(d)<>'001451288e921a90e2cf9d7574ce1eeb'
    or (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
    raise exception 'DEVC D74: field baseline contract changed';
  end if;
  execute replace(d,anchor,$new$security.d74_baseline_v1(work.provider_id,work.module,
    extract(year from (now() at time zone 'Australia/Sydney'))::integer+1));$new$);
end $baseline$;

do $test$
declare
  provider uuid:='0e1532b8-de30-4761-87fe-460684608633';
  job uuid:='26f90126-d3b0-405c-aaff-244a021acac2';
  counts jsonb;
begin
  select jsonb_object_agg(p.reason,p.count) into counts from (
    select reason,count(*) from security.d74_intake_proofs_v1(provider,job,2027) group by reason
  ) p;
  if not exists(select from security.d74_intake_proofs_v1(provider,job,2027) p
    where p.evidence_id='1d21126a-f9ad-4937-9d01-ca6fb21d4062'
      and p.campus_id='7829d825-4883-44ec-b47e-1e5e489422ce'
      and p.reason in ('ROW_VERIFIED','FIELD_ALREADY_FILLED'))
    or not exists(select from security.d74_intake_proofs_v1(provider,job,2027) where reason='OFFICIAL_COURSE_BINDING_MISSING')
    or exists(select from security.d74_intake_proofs_v1('551383f9-7732-4588-a843-dd2b97c13f6f',job,2027)) then
    raise exception 'DEVC D74: Canberra row proof or provider guard did not hold: %',counts;
  end if;
  if security.d74_batch_must_stop_v1(50,1) or not security.d74_batch_must_stop_v1(50,2)
    or security.d74_batch_must_stop_v1(0,0) then
    raise exception 'DEVC D74: the strict two per cent batch stop did not hold';
  end if;
  if security.d74_baseline_v1(provider,'fees',2027) is distinct from 'sample_only'
    or security.d74_baseline_v1('de6d32b0-f91b-4dd0-a3da-a542f1aba5f2','intakes',2027) is distinct from 'sample_only'
    or security.d74_baseline_v1('de6d32b0-f91b-4dd0-a3da-a542f1aba5f2','fees',2027) is distinct from 'admitted' then
    raise exception 'DEVC D74: qualification did not choose the native baseline appropriate to each field';
  end if;
  raise exception 'CF-DBTEST-PASSED DEVC D74 Canberra intake proofs, field baselines and strict two per cent stop: %',counts;
end $test$;
