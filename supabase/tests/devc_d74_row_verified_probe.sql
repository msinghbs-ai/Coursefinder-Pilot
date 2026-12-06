-- D74. Rehearse row proof for stored university intakes, independent of module activation.
create function security.d74_course_pages_v1(p_provider uuid,p_job uuid)
returns table(evidence_id uuid,output jsonb,content_hash text,source_url text,storage_path text,
  evidence_sha256 text,printed text,course_id uuid,bound boolean)
language sql stable security definer set search_path='' as $pages$
    select result.evidence_id,result.output,e.content_hash,e.source_url,e.storage_path,
      result.evidence_sha256,retained.printed,identity.course_id,
      security.provider_page_host_v1(p_provider,e.source_url)='own' and (
        exists(select from catalogue.course_links l where l.course_id=identity.course_id
          and l.status='active' and l.link_type in ('official_course','official')
          and (l.url=e.source_url or exists(
            select from pipeline.workflow_requalifications q
            join pipeline.uni_adapter_mapping_versions v on (v.provider_id,v.version)=(q.provider_id,q.draft_version)
              and q.mapping_sha256=encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex')
            where q.job_id=p_job and q.provider_id=p_provider and v.mapping#>>'{page_view,type}'='query'
              and e.source_url=l.url||'?'||(v.mapping#>>'{page_view,query}')
              and result.output->>'official_link'=e.source_url
              and security.gdam_printed_v1(retained.printed,v.mapping#>>'{page_view,marker}'))))
        or exists(select from pipeline.coverage_course_pages l where l.course_id=identity.course_id
          and l.provider_id=p_provider and l.status='bound' and l.evidence_id=e.id and l.url=e.source_url)) bound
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
$pages$;
revoke all on function security.d74_course_pages_v1(uuid,uuid) from public,anon,authenticated,service_role;

create function security.d74_intake_proofs_v1(p_provider uuid,p_job uuid,p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date,
  intake_label text, quote text, sha256 text, reason text)
language sql stable security definer set search_path='' as $proof$
  with pages as (select * from security.d74_course_pages_v1(p_provider,p_job)), reads as (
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
      when r.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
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

create function security.d74_fee_proofs_v1(p_provider uuid,p_job uuid,p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, amount numeric,
  quote text, sha256 text, reason text)
language sql stable security definer set search_path='' as $fees$
  with fees as (
    select p.*,p.output->'fee' fee,p.output#>>'{fee,quote}' quote,
      case when p.output#>>'{fee,amount}' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (p.output#>>'{fee,amount}')::numeric end amount
    from security.d74_course_pages_v1(p_provider,p_job) p
    where jsonb_typeof(p.output->'fee')='object'
  )
  select f.evidence_id,1::bigint,f.course_id,f.amount,f.quote,f.content_hash,
    case
      when f.storage_path is null or f.content_hash is null or f.evidence_sha256 is distinct from f.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when f.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when f.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when f.fee->>'year' is distinct from p_year::text
        or not coalesce(f.quote ~ ('(^|[^0-9])'||p_year||'([^0-9]|$)'),false) then 'TARGET_YEAR_UNPROVED'
      when f.printed is null or not coalesce(security.gdam_printed_v1(f.printed,f.quote),false) then 'QUOTE_NOT_ON_PAGE'
      when f.amount is null or f.amount<=0 or not coalesce(regexp_replace(f.quote,'[[:space:],]','','g') ~*
        ('(AUD|A[$]|[$])'||replace(trim_scale(f.amount)::text,'.','[.]')||'([.]00)?(?![0-9.])'),false)
        then 'AUD_VALUE_NOT_IN_QUOTE'
      when coalesce(f.fee->>'period',f.output->>'fee_period') not in ('year','annual')
        or not coalesce(f.quote ~* '\m(annual|per[[:space:]]+year|per[[:space:]]+eftsl)\M',false)
        then 'FEE_BASIS_UNPROVED'
      when exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international') then 'FIELD_ALREADY_FILLED'
      else 'ROW_VERIFIED'
    end
  from fees f order by f.evidence_id
$fees$;
revoke all on function security.d74_fee_proofs_v1(uuid,uuid,integer) from public,anon,authenticated,service_role;

create function security.d74_english_proofs_v1(p_provider uuid,p_job uuid,p_year integer)
returns table(evidence_id uuid,row_number bigint,course_id uuid,overall numeric,minimum_band numeric,
  quote text,sha256 text,reason text)
language sql stable security definer set search_path='' as $english$
  with readings as (
    select p.*,p.output#>>'{ielts,quote}' quote,
      case when p.output#>>'{ielts,overall}' ~ '^[0-9]([.][05])?$' then (p.output#>>'{ielts,overall}')::numeric end overall,
      case when p.output#>>'{ielts,lowest_band}' ~ '^[0-9]([.][05])?$' then (p.output#>>'{ielts,lowest_band}')::numeric end minimum_band
    from security.d74_course_pages_v1(p_provider,p_job) p
    where jsonb_typeof(p.output->'ielts')='object'
  ), patterns as (
    select r.*,replace(trim_scale(overall)::text,'.','[.]')
      ||case when trunc(overall)=overall then '([.]0)?' else '' end overall_number,
      replace(trim_scale(minimum_band)::text,'.','[.]')
      ||case when trunc(minimum_band)=minimum_band then '([.]0)?' else '' end minimum_number
    from readings r
  )
  select e.evidence_id,1::bigint,e.course_id,e.overall,e.minimum_band,e.quote,e.content_hash,
    case
      when e.storage_path is null or e.content_hash is null or e.evidence_sha256 is distinct from e.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when e.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when e.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when e.source_url !~ ('/'||p_year||'([/?#]|$)') then 'REPORTING_YEAR_PAGE_UNPROVED'
      when e.printed is null or not coalesce(security.gdam_printed_v1(e.printed,e.quote),false) then 'QUOTE_NOT_ON_PAGE'
      when e.overall is null or e.overall not between 4 and 9 or e.minimum_band is null
        or e.minimum_band not between 4 and e.overall then 'IELTS_BAND_OUT_OF_RANGE'
      when not coalesce(e.quote ~* '\mIELTS\M' and e.quote !~* '\mgeneral training\M' and
        e.quote ~* ('(overall[[:space:]]+(score[[:space:]]+)?(of[[:space:]]+)?'
          ||e.overall_number||'(?![.0-9])|(^|[^.0-9])'||e.overall_number||'[[:space:]]+overall\M)'),false)
        then 'IELTS_OVERALL_UNPROVED'
      when not coalesce(e.quote ~* ('(no[[:space:]]+band([[:space:]]+score)?[[:space:]]+below[[:space:]]+'
        ||e.minimum_number||'(?![.0-9])|minimum[[:space:]]+(score[[:space:]]+)?(of[[:space:]]+)?'
        ||e.minimum_number||'[[:space:]]+in[[:space:]]+each)'),false) then 'IELTS_COMPONENT_MINIMUM_UNPROVED'
      when exists(select from catalogue.course_english_requirements r where r.course_id=e.course_id and r.status='active')
        then 'FIELD_ALREADY_FILLED'
      else 'ROW_VERIFIED'
    end
  from patterns e order by e.evidence_id
$english$;
revoke all on function security.d74_english_proofs_v1(uuid,uuid,integer) from public,anon,authenticated,service_role;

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

do $agreement$
declare
  d text:=pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure);
  anchor text:=$old$    v_int_pass := (r->>'sample_rows')::int > 0 and (r->>'sample_ok')::int = (r->>'sample_rows')::int$old$;
begin
  if md5(d)<>'32f47a71ac5259f43e5bb2515886c098'
    or (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
    raise exception 'DEVC D74: first-write agreement contract changed';
  end if;
  execute replace(d,anchor,$new$    v_int_pass := (r->>'sample_rows')::int > 0
                  and (r->>'sample_ok')::numeric / greatest((r->>'sample_rows')::numeric,1)
                    >= security.pipeline_num_v1('mapping.qualify_intake_agree_min',0.9)$new$);
end $agreement$;

create table pipeline.d74_field_batches (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references catalogue.providers(id),
  job_id uuid not null references pipeline.reader_jobs(id),
  field text not null references pipeline.module_registry(module),
  reporting_year integer not null,
  state text not null check (state in ('running','awaiting_readback','done','stopped')),
  publication jsonb,
  created_at timestamptz not null default now(),
  completed_at timestamptz
);
create table pipeline.d74_row_dispositions (
  batch_id uuid not null references pipeline.d74_field_batches(id),
  evidence_id uuid not null references pipeline.evidence_artifacts(id),
  row_number bigint not null,
  course_id uuid references catalogue.courses(id),
  quote text,
  sha256 text,
  reason text not null,
  receipt_id bigint unique references pipeline.admin_control_events(id),
  proof_ok boolean not null,
  primary key(batch_id,evidence_id,row_number)
);
alter table pipeline.d74_field_batches enable row level security;
alter table pipeline.d74_row_dispositions enable row level security;
revoke all on pipeline.d74_field_batches,pipeline.d74_row_dispositions from public,anon,authenticated,service_role;

create function security.d74_batch_readback_v1(p_batch uuid) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  batch pipeline.d74_field_batches;
  total integer;
  invalid integer;
  valid integer;
  state_after text;
begin
  select * into strict batch from pipeline.d74_field_batches b where b.id=p_batch for update;
  select count(*),count(*) filter(where o.state='invalid'),count(*) filter(where o.state='valid')
    into total,invalid,valid
  from pipeline.d74_row_dispositions d left join lateral (
    select state from pipeline.pilot_write_outcomes v where v.receipt_event_id=d.receipt_id order by v.id desc limit 1
  ) o on true where d.batch_id=p_batch and d.receipt_id is not null;
  state_after:=case when batch.state='stopped' or security.d74_batch_must_stop_v1(total,invalid) then 'stopped'
    when total=invalid+valid then 'done' else 'awaiting_readback' end;
  update pipeline.d74_field_batches b set state=state_after,completed_at=case when state_after in ('done','stopped')
    then coalesce(b.completed_at,now()) end where b.id=p_batch;
  return jsonb_build_object('batch',p_batch,'state',state_after,'written',total,'valid',valid,'invalid',invalid);
end $fn$;
revoke all on function security.d74_batch_readback_v1(uuid) from public,anon,authenticated,service_role;

create function security.d74_validate_pending_v1(p_batch uuid,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  batch pipeline.d74_field_batches;
  qualified text;
  receipt bigint;
begin
  select * into strict batch from pipeline.d74_field_batches b where b.id=p_batch for update;
  if batch.state<>'awaiting_readback' then return security.d74_batch_readback_v1(p_batch); end if;
  select q.validator_md5 into qualified from pipeline.pilot_write_validator_qualifications q
    where q.verdict='pass' order by q.id desc limit 1;
  if qualified is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('batch',p_batch,'state','awaiting_readback','reason','VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for receipt in
    select d.receipt_id from pipeline.d74_row_dispositions d
    left join lateral (select v.state,v.reason,v.validated_at from pipeline.pilot_write_outcomes v
      where v.receipt_event_id=d.receipt_id order by v.id desc limit 1) o on true
    where d.batch_id=p_batch and d.receipt_id is not null
      and (o.state is null or o.state='cannot_validate' and o.reason in ('consumer_not_showing','refresh_not_acknowledged')
        and exists(select from pipeline.refresh_revisions r where r.course_id=d.course_id and r.state='acknowledged'
          and r.acknowledged_at>o.validated_at))
    order by o.validated_at nulls first,d.receipt_id
    limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('validator.consumer_readbacks_per_run',40)::integer))
  loop
    perform security.pilot_write_validate_v1(receipt,0,true);
  end loop;
  return security.d74_batch_readback_v1(p_batch);
end $fn$;
revoke all on function security.d74_validate_pending_v1(uuid,integer) from public,anon,authenticated,service_role;

create function security.d74_intake_batch_v1(p_provider uuid,p_job uuid,p_year integer,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  batch uuid;
  item record;
  proof jsonb;
  fenced jsonb;
  intended jsonb;
  source uuid;
  row_id uuid;
  event_id bigint;
  course_ids uuid[];
  admitted_courses uuid[]:='{}';
  disposition text;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-intakes:'||p_provider)) then return jsonb_build_object('state','busy'); end if;
  if exists(select from pipeline.d74_field_batches b where b.provider_id=p_provider and b.field='intakes'
    and b.reporting_year=p_year and b.state in ('awaiting_readback','stopped')) then
    return jsonb_build_object('state','held','reason','PRIOR_D57_BATCH_PENDING_OR_STOPPED');
  end if;
  select jsonb_agg(to_jsonb(x) order by x.evidence_id,x.row_number),
    array_agg(distinct x.course_id) filter(where x.reason='ROW_VERIFIED')
    into proof,course_ids from (
      select v.* from security.d74_intake_proofs_v1(p_provider,p_job,p_year) v
      where not exists(select from pipeline.d74_row_dispositions seen join pipeline.d74_field_batches prior on prior.id=seen.batch_id
        where prior.provider_id=p_provider and prior.job_id=p_job and prior.field='intakes' and prior.reporting_year=p_year
        and (seen.evidence_id,seen.row_number)=(v.evidence_id,v.row_number))
      order by v.evidence_id,v.row_number
      limit greatest(0,least(coalesce(p_limit,0),40))
    ) x;
  if proof is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_INTAKE_ROWS'); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'intakes',p_year,'running') returning id into batch;
  if cardinality(course_ids)>0 then
    fenced:=security.mdg_governed_begin_v1('d74:'||batch,course_ids,array['intakes'],null);
    perform security.mdg_present_v1(fenced);
    source:=security.coverage_sweep_source(p_provider);
  end if;
  for item in select r.*,exists(select from catalogue.course_intakes i where i.course_id=r.course_id
    and i.intake_year=p_year and i.status='active' and i.start_date is not null) filled_after_fence
  from jsonb_to_recordset(proof) as r(evidence_id uuid,row_number bigint,
    course_id uuid,campus_id uuid,start_date date,intake_label text,quote text,sha256 text,reason text)
  loop
    disposition:=item.reason;
    event_id:=null;
    if disposition='ROW_VERIFIED' and item.filled_after_fence then disposition:='FIELD_ALREADY_FILLED'; end if;
    if disposition='ROW_VERIFIED' and source is null then disposition:='NATIVE_SOURCE_MISSING'; end if;
    if disposition='ROW_VERIFIED' then
      begin
        insert into catalogue.course_intakes(course_id,intake_year,intake_label,start_date,campus_id,status,
          source_id,evidence_id,confidence,source_intake_key)
        values(item.course_id,p_year,item.intake_label,item.start_date,item.campus_id,'active',source,item.evidence_id,0.95,
          'd74:'||item.start_date||':'||coalesce(item.campus_id::text,'all'))
        on conflict (course_id,source_id,source_intake_key) where source_id is not null and source_intake_key is not null
          do nothing returning id into row_id;
        if row_id is null then
          disposition:='NATIVE_FENCE_OR_DUPLICATE';
        else
          intended:=jsonb_build_object('course_id',item.course_id,'intake_year',p_year,'intake_label',item.intake_label,
            'start_date',item.start_date,'campus_id',item.campus_id,'status','active','source_id',source,'evidence_id',item.evidence_id);
          insert into pipeline.admin_control_events(area,action,target,detail)
            select 'intakes','pilot_write_v1',row_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
              'method','row_verified','table','catalogue.course_intakes','row_id',row_id,'provider_id',p_provider,
              'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,
              'write','insert','quote',item.quote,'after',intended,
              'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
            from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
            returning id into strict event_id;
          admitted_courses:=array_append(admitted_courses,item.course_id);
          disposition:='ADMITTED';
        end if;
      exception when integrity_constraint_violation or no_data_found then
        event_id:=null;
        disposition:='NATIVE_ROW_REFUSED';
      end;
    end if;
    insert into pipeline.d74_row_dispositions values(batch,item.evidence_id,item.row_number,item.course_id,
      item.quote,item.sha256,disposition,event_id,item.reason='ROW_VERIFIED');
  end loop;
  if fenced is not null then perform security.mdg_governed_end_v1(fenced,'d74_intakes'); end if;
  if cardinality(admitted_courses)>0 then
    update pipeline.d74_field_batches b set publication=security.gdam_publish_v1(
      array(select distinct course from unnest(admitted_courses) course),'courses','intakes') where b.id=batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $fn$;
revoke all on function security.d74_intake_batch_v1(uuid,uuid,integer,integer) from public,anon,authenticated,service_role;

create function security.d74_fee_batch_v1(p_provider uuid,p_job uuid,p_year integer,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  batch uuid;
  selected jsonb;
  requests jsonb;
  written jsonb;
  fenced jsonb;
  source uuid;
  courses uuid[];
  item record;
  writer_row jsonb;
  event_id bigint;
  disposition text;
  expected jsonb;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-fees:'||p_provider)) then return jsonb_build_object('state','busy'); end if;
  if exists(select from pipeline.d74_field_batches b where b.provider_id=p_provider and b.field='fees'
    and b.reporting_year=p_year and b.state in ('awaiting_readback','stopped')) then
    return jsonb_build_object('state','held','reason','PRIOR_D57_BATCH_PENDING_OR_STOPPED');
  end if;
  with proofs as (
    select p.* from security.d74_fee_proofs_v1(p_provider,p_job,p_year) p
      where not exists(select from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id=d.batch_id
        where b.provider_id=p_provider and b.job_id=p_job and b.field='fees' and b.reporting_year=p_year
          and (d.evidence_id,d.row_number)=(p.evidence_id,p.row_number))
  ), unique_fees as (
    select p.course_id,(array_agg(p.evidence_id order by p.evidence_id))[1] chosen,count(distinct p.amount) amounts
    from proofs p where p.reason='ROW_VERIFIED' group by p.course_id
  )
  select jsonb_agg(to_jsonb(p) order by p.evidence_id),
    array_agg(distinct p.course_id) filter(where p.reason='ROW_VERIFIED')
    into selected,courses
  from (select v.evidence_id,v.row_number,v.course_id,v.amount,v.quote,v.sha256,
    case when u.amounts>1 then 'CONFLICTING_VERIFIED_AMOUNTS'
      when u.chosen is distinct from v.evidence_id and v.reason='ROW_VERIFIED' then 'DUPLICATE_VERIFIED_FEE'
      else v.reason end reason
    from proofs v left join unique_fees u on u.course_id=v.course_id and v.reason='ROW_VERIFIED'
    order by v.evidence_id limit greatest(0,least(coalesce(p_limit,0),40))) p;
  if selected is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_FEE_ROWS'); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'fees',p_year,'running') returning id into batch;
  if cardinality(courses)>0 then
    fenced:=security.mdg_governed_begin_v1('d74:'||batch,courses,array['fees'],null);
    source:=security.coverage_sweep_source(p_provider);
    select jsonb_agg(jsonb_build_object('course_id',p.course_id,'amount',p.amount,'audience','international',
      'fee_type','provider_current_tuition','fee_year',p_year,'period','year','currency_code','AUD',
      'source_id',source,'evidence_id',p.evidence_id,'row_text',p.quote,'source_fee_key','d74:'||p.course_id||':'||p_year,
      'notes','D74 quote-backed annual international fee','confidence',0.95,
      'course_years',case lower(c.duration_unit) when 'years' then c.duration_value
        when 'semesters' then c.duration_value/2 when 'months' then c.duration_value/12
        when 'weeks' then c.duration_value/52 end) order by p.evidence_id)
      into requests
    from jsonb_to_recordset(selected) p(course_id uuid,amount numeric,evidence_id uuid,quote text,reason text)
    join catalogue.courses c on c.id=p.course_id
    where p.reason='ROW_VERIFIED' and source is not null and not exists(select from catalogue.course_fees f
      where f.course_id=p.course_id and f.status='active' and f.audience='international' and f.fee_year=p_year);
    if requests is not null then written:=security.native_fee_admit_v1(requests,fenced,'d74:'||batch); end if;
    perform security.mdg_governed_end_v1(fenced,'d74_fees');
  end if;
  for item in select * from jsonb_to_recordset(selected) p(evidence_id uuid,row_number bigint,course_id uuid,
    amount numeric,quote text,sha256 text,reason text)
  loop
    disposition:=item.reason;
    event_id:=null;
    if disposition='ROW_VERIFIED' then
      select x into writer_row from jsonb_array_elements(written->'rows') x
        where x->>'course_id'=item.course_id::text and x->>'source_fee_key'='d74:'||item.course_id||':'||p_year;
      disposition:=case when source is null then 'NATIVE_SOURCE_MISSING'
        when writer_row is null then 'FIELD_ALREADY_FILLED'
        when writer_row->>'outcome'='admitted' then 'ADMITTED'
        else coalesce(writer_row->>'reason',writer_row->>'outcome','NATIVE_ROW_REFUSED') end;
      if disposition='ADMITTED' then
        select security.fee_annualise_v1(item.amount,'year',null,(x->>'course_years')::numeric)
          into strict expected from jsonb_array_elements(requests) x where x->>'course_id'=item.course_id::text;
        insert into pipeline.admin_control_events(area,action,target,detail)
          select 'fees','pilot_write_v1',writer_row->>'fee_id',jsonb_build_object('contract','pilot_write_v1','by','D74',
            'method','row_verified','table','catalogue.course_fees','row_id',writer_row->>'fee_id','provider_id',p_provider,
            'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,'write','insert','quote',item.quote,
            'after',jsonb_build_object('course_id',item.course_id,'fee_year',p_year,'audience','international',
              'fee_type','provider_current_tuition','amount',expected->'amount','basis',expected->'basis',
              'currency_code','AUD','status','active','source_id',source,'evidence_id',item.evidence_id),
            'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
          from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
          returning id into strict event_id;
      end if;
    end if;
    insert into pipeline.d74_row_dispositions values(batch,item.evidence_id,item.row_number,item.course_id,
      item.quote,item.sha256,disposition,event_id,item.reason='ROW_VERIFIED');
  end loop;
  update pipeline.d74_field_batches b set publication=written->'publish' where b.id=batch;
  return security.d74_batch_readback_v1(batch);
end $fn$;
revoke all on function security.d74_fee_batch_v1(uuid,uuid,integer,integer) from public,anon,authenticated,service_role;

create function security.d74_funnel_v1(p_year integer) returns jsonb
language sql stable security definer set search_path='' as $fn$
  with batches as materialized (
    select b.id,b.provider_id,b.job_id,b.field from pipeline.d74_field_batches b where b.reporting_year=p_year
  ), retained as (
    select distinct b.provider_id,b.field,b.job_id,e.id evidence_id,e.content_hash
    from batches b join pipeline.reader_job_manifests m on m.job_id=b.job_id
    cross join lateral jsonb_array_elements(case when jsonb_typeof(m.items)='array' then m.items else '[]'::jsonb end) item
    join pipeline.evidence_artifacts e on e.id::text=item->>'evidence_id' and e.content_hash=item->>'sha256'
      and e.storage_path is not null
    where e.entity_id=b.provider_id or e.metadata->>'provider_id'=b.provider_id::text
      or exists(select from catalogue.courses c where c.id=e.entity_id and c.provider_id=b.provider_id)
  ), coverage as (
    select p.provider_id,p.field,count(distinct p.evidence_id) stored,
      count(distinct p.evidence_id) filter(where exists (select from pipeline.reader_job_item_results r
        where r.job_id=p.job_id and r.evidence_id=p.evidence_id and r.evidence_sha256=p.content_hash and r.status='ok')) read
    from retained p group by p.provider_id,p.field
  ), decisions as materialized (
    select b.provider_id,b.field,d.proof_ok,d.receipt_id,d.reason
    from batches b join pipeline.d74_row_dispositions d on d.batch_id=b.id
  ), rows as (
    select d.provider_id,d.field,count(*) filter(where d.proof_ok) rows_ok,
      count(d.receipt_id) admitted,count(*) filter(where d.reason='FIELD_ALREADY_FILLED') already_filled,
      count(*) filter(where outcome.state='valid') valid
    from decisions d left join lateral (select v.state from pipeline.pilot_write_outcomes v
      where v.receipt_event_id=d.receipt_id order by v.id desc limit 1) outcome on true
    group by d.provider_id,d.field
  ), holds as (
    select h.provider_id,h.field,jsonb_object_agg(h.reason,h.count) reasons from (
      select d.provider_id,d.field,d.reason,count(*) from decisions d where d.receipt_id is null
        and d.reason<>'FIELD_ALREADY_FILLED' group by d.provider_id,d.field,d.reason
    ) h group by h.provider_id,h.field
  )
  select coalesce(jsonb_agg(jsonb_build_object('provider_id',r.provider_id,'provider',p.display_name,'field',r.field,
    'pages_stored',coalesce(c.stored,0),'pages_read',coalesce(c.read,0),'rows_ok',r.rows_ok,'admitted',r.admitted,
    'already_filled',r.already_filled,'d57_valid',r.valid,'held_by_reason',coalesce(h.reasons,'{}'::jsonb))
    order by p.display_name,r.field),'[]'::jsonb)
  from rows r join catalogue.providers p on p.id=r.provider_id
  left join coverage c on (c.provider_id,c.field)=(r.provider_id,r.field)
  left join holds h on (h.provider_id,h.field)=(r.provider_id,r.field)
$fn$;
revoke all on function security.d74_funnel_v1(integer) from public,anon,authenticated,service_role;

do $overview$
declare
  d text:=pg_get_functiondef('public.admin_brain_overview_v1()'::regprocedure);
  anchor text:=$old$    'digest_delivery',(select p.channel from pipeline.brain_digest_preferences p where p.actor=auth.uid()));$old$;
begin
  if md5(d)<>'7a280431c0f1f43b1afc93cd07a2d114'
    or (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
    raise exception 'D74: signed Admin overview changed';
  end if;
  execute replace(d,anchor,$new$    'd74_funnel',security.d74_funnel_v1(
      extract(year from (now() at time zone 'Australia/Melbourne'))::integer+security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer),
$new$||anchor);
end $overview$;

do $test$
declare
  provider uuid:='0e1532b8-de30-4761-87fe-460684608633';
  job uuid:='26f90126-d3b0-405c-aaff-244a021acac2';
  counts jsonb;
  applied jsonb;
  qualification jsonb;
  receipt_count integer;
  unisq_fees integer;
  fee_dispositions jsonb;
  canberra_batch uuid;
  invalid_sample bigint;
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
  qualification:=security.uni_adapter_mapping_qualify_v2(provider,3,job,'DEVC D74 rolled-back sample agreement','sample_only');
  if (qualification->>'sample_rows')::integer<>26 or (qualification->>'sample_ok')::integer<>24
    or qualification->'passed' is distinct from 'true'::jsonb
    or not (qualification->'modules_passed' ? 'intakes') then
    raise exception 'DEVC D74: 24 verified intakes out of 26 did not meet the configured agreement: %',qualification;
  end if;
  applied:=security.d74_intake_batch_v1(provider,job,2027,40);
  select count(*) into receipt_count from pipeline.d74_row_dispositions d
    join pipeline.admin_control_events e on e.id=d.receipt_id
      and e.detail->>'contract'='pilot_write_v1' and e.detail->>'method'='row_verified'
      and e.detail#>>'{evidence,sha256}'=d.sha256 and e.detail->>'quote'=d.quote
    join catalogue.course_intakes i on i.id::text=e.detail->>'row_id' and i.course_id=d.course_id
    where d.batch_id::text=applied->>'batch';
  if receipt_count<>3 or applied->>'state' is distinct from 'awaiting_readback'
    or security.d74_intake_batch_v1(provider,job,2027,40)->>'reason'
      is distinct from 'PRIOR_D57_BATCH_PENDING_OR_STOPPED' then
    raise exception 'DEVC D74: Canberra row admission, receipts or readback gate failed: % / %',applied,receipt_count;
  end if;
  canberra_batch:=(applied->>'batch')::uuid;
  select min(d.receipt_id) into invalid_sample from pipeline.d74_row_dispositions d where d.batch_id=canberra_batch;
  perform security.d74_validate_pending_v1(canberra_batch,3);
  if not exists(select from pipeline.pilot_write_outcomes o where o.receipt_event_id=invalid_sample) then
    raise exception 'DEVC D74: the batch recovery did not invoke the actual D57 checker'; end if;
  insert into pipeline.pilot_write_outcomes(receipt_event_id,state,reason,area,action,validator_version)
    values(invalid_sample,'invalid','DEVC D74 cutoff fixture','intakes','pilot_write_v1','DEVC fixture');
  applied:=security.d74_batch_readback_v1(canberra_batch);
  if applied->>'state' is distinct from 'stopped' or applied->>'invalid' is distinct from '1' then
    raise exception 'DEVC D74: the receipt-driven field gate stayed open over two per cent: %',applied; end if;
  select count(*) into unisq_fees from security.d74_fee_proofs_v1(
    '551383f9-7732-4588-a843-dd2b97c13f6f','0fde342f-d1dc-40ec-9657-1326301fa471',2027)
    where reason='ROW_VERIFIED';
  if unisq_fees<>20 or not exists(select from security.d74_fee_proofs_v1(
      '551383f9-7732-4588-a843-dd2b97c13f6f','0fde342f-d1dc-40ec-9657-1326301fa471',2027)
      where evidence_id='08c06147-fdf2-437e-ba94-69a0858ffec9' and amount=40120 and reason='ROW_VERIFIED') then
    raise exception 'DEVC D74: the pinned UniSQ international view did not produce a quote-backed annual fee (%)',unisq_fees;
  end if;
  applied:=security.d74_fee_batch_v1('551383f9-7732-4588-a843-dd2b97c13f6f','0fde342f-d1dc-40ec-9657-1326301fa471',2027,40);
  select jsonb_object_agg(summary.reason,summary.n) into fee_dispositions from (
    select d.reason,count(*) n from pipeline.d74_row_dispositions d where d.batch_id::text=applied->>'batch' group by d.reason
  ) summary;
  if (applied->>'written')::integer<1 or applied->>'state'<>'awaiting_readback' or not exists(
    select from pipeline.d74_row_dispositions p join pipeline.admin_control_events e on e.id=p.receipt_id
    join catalogue.course_fees f on f.id::text=e.detail->>'row_id' and f.course_id=p.course_id
    where p.batch_id::text=applied->>'batch' and f.amount=40120 and e.detail#>>'{after,amount}'='40120'
      and e.detail->>'method'='row_verified') then
    raise exception 'DEVC D74: UniSQ fee receipts or the fenced native writer failed: % / %',applied,fee_dispositions;
  end if;
  if (select count(*) from pipeline.d74_row_dispositions d where d.batch_id::text=applied->>'batch' and d.proof_ok)<>unisq_fees then
    raise exception 'DEVC D74: some fee proofs lost their native dispositions: %',fee_dispositions; end if;
  if not exists(select from security.d74_english_proofs_v1(provider,job,2027) p
    where p.evidence_id='822da5c1-cae9-426c-bab1-a2ffda4ded19'
      and p.overall=7 and p.minimum_band=7 and p.reason='FIELD_ALREADY_FILLED')
    or not exists(select from security.d74_english_proofs_v1(provider,job,2027) p
    where p.evidence_id='49c8a7cd-7d88-4bae-ba6d-cfbc5a2ee4f0'
      and p.reason='OFFICIAL_COURSE_BINDING_MISSING') then
    raise exception 'DEVC D74: exact IELTS proof or existing requirement and link guards failed'; end if;
  if not exists(select from jsonb_array_elements(security.d74_funnel_v1(2027)) f
    where f->>'provider_id'=provider::text and f->>'field'='intakes'
      and (f->>'pages_stored')::integer=20 and (f->>'pages_read')::integer=20
      and (f->>'admitted')::integer=3 and (f->>'already_filled')::integer>0
      and f->'held_by_reason'?'OFFICIAL_COURSE_BINDING_MISSING') then
    raise exception 'DEVC D74: the signed funnel did not reconcile the exact intake batch: %',security.d74_funnel_v1(2027); end if;
  raise exception 'CF-DBTEST-PASSED DEVC D74 Canberra intakes and UniSQ fee admissions: %, %, %',counts,unisq_fees,fee_dispositions;
end $test$;
