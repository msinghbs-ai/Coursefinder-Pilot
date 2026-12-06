-- CF-247 s1730 (COORD-304, -306, -307, D-1): quote-verified, blank-only 2027 international intake admission.
-- Replaces: admitted-only baselines for small cohorts and the fixed 100% sample rule with the configured checks.
-- Retires: dependence on an active module for the independent D74 row-admission path.
insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values
  ('pipeline','d74.intake_lookback_days','Verified intake lookback','Use retained reader jobs within the D74 backfill window.',
    'number','7',1,7,'days',3600,'D74','security.d74_intake_candidates_v1, security.d74_course_pages_v1','COORD-304'),
  ('pipeline','d74.intake_reporting_year_ahead','Verified intake reporting year','Read this many years ahead of the platform calendar.',
    'number','1',1,3,'years',3601,'D74','security.d74_intakes_tick_v1','COORD-307'),
  ('pipeline','d74.intake_rows_per_batch','Verified intake rows per batch','Maximum row dispriority_ranks in one university batch.',
    'number','40',1,40,'rows',3602,'D74','security.d74_intake_batch_v1','COORD-307'),
  ('pipeline','d74.intake_jobs_per_tick','New verified-intake jobs per firing','Maximum universities opened by a single scheduler firing.',
    'number','2',1,10,'jobs',3603,'D74','security.d74_intakes_tick_v1','COORD-307'),
  ('pipeline','d74.intake_readback_batches','Verified intake batches checked per firing','Maximum previously published batches read back before new admission.',
    'number','2',1,10,'batches',3604,'D74','security.d74_intakes_tick_v1','COORD-307'),
  ('pipeline','d74.intake_readbacks_per_batch','Verified intake receipts read per batch','Maximum D57 receipt read-backs attempted in one batch per firing.',
    'number','20',1,40,'receipts',3605,'D74','security.d74_intakes_tick_v1','COORD-307'),
  ('pipeline','d74.intake_max_invalid_pct','Verified intake field stop','Stop new batches when the invalid share exceeds this percentage.',
    'number','2',0,2,'percent',3606,'D74','security.d74_batch_must_stop_v1','COORD-304');

create function security.d74_course_pages_v1(p_provider uuid,p_job uuid)
returns table(evidence_id uuid,output jsonb,content_hash text,source_url text,storage_path text,
  evidence_sha256 text,printed text,course_id uuid,bound boolean)
language sql stable security definer set search_path='' as $pages$
    select result.evidence_id,result.output,e.content_hash,e.source_url,e.storage_path,
      result.evidence_sha256,retained.printed,identity.course_id,
      security.provider_page_host_v1(p_provider,e.source_url)='own' and (
        exists(select from catalogue.course_links l where l.course_id=identity.course_id
          and l.status='active' and l.link_type in ('official_course','official') and l.url=e.source_url)) bound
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
    where job.id=p_job and job.route='fields_v1' and job.state='done'
      and coalesce(job.finished_at,job.created_at)>=now()-make_interval(days=>security.pipeline_num_v1('d74.intake_lookback_days',7)::integer)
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

create function security.d74_batch_must_stop_v1(p_written integer,p_invalid integer) returns boolean
language sql stable set search_path='' as $threshold$
  select p_written>0 and p_invalid::numeric*100>p_written::numeric*security.pipeline_num_v1('d74.intake_max_invalid_pct',2)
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
    extract(year from (now() at time zone 'Australia/Melbourne'))::integer
      +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer));$new$);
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
  completed_at timestamptz,
  last_readback_at timestamptz
);
create table pipeline.d74_row_dispriority_ranks (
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
comment on table pipeline.d74_field_batches is 'Tracks native D74 admission batches through publication, D57 verification and the field stop.';
comment on table pipeline.d74_row_dispriority_ranks is 'Retains one typed decision, source proof and optional receipt per selected reader row.';
alter table pipeline.d74_field_batches enable row level security;
alter table pipeline.d74_row_dispriority_ranks enable row level security;
revoke all on pipeline.d74_field_batches,pipeline.d74_row_dispriority_ranks from public,anon,authenticated,service_role;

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
  from pipeline.d74_row_dispriority_ranks d left join lateral (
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
  update pipeline.d74_field_batches b set last_readback_at=now() where b.id=p_batch;
  if batch.state<>'awaiting_readback' then return security.d74_batch_readback_v1(p_batch); end if;
  select q.validator_md5 into qualified from pipeline.pilot_write_validator_qualifications q
    where q.verdict='pass' order by q.id desc limit 1;
  if qualified is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('batch',p_batch,'state','awaiting_readback','reason','VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for receipt in
    select d.receipt_id from pipeline.d74_row_dispriority_ranks d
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
  dispriority_rank text;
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
      where not exists(select from pipeline.d74_row_dispriority_ranks seen join pipeline.d74_field_batches prior on prior.id=seen.batch_id
        where prior.provider_id=p_provider and prior.job_id=p_job and prior.field='intakes' and prior.reporting_year=p_year
        and (seen.evidence_id,seen.row_number)=(v.evidence_id,v.row_number))
      order by v.evidence_id,v.row_number
      limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.intake_rows_per_batch',40)::integer))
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
    dispriority_rank:=item.reason;
    event_id:=null;
    if dispriority_rank='ROW_VERIFIED' and item.filled_after_fence then dispriority_rank:='FIELD_ALREADY_FILLED'; end if;
    if dispriority_rank='ROW_VERIFIED' and source is null then dispriority_rank:='NATIVE_SOURCE_MISSING'; end if;
    if dispriority_rank='ROW_VERIFIED' then
      begin
        insert into catalogue.course_intakes(course_id,intake_year,intake_label,start_date,campus_id,status,
          source_id,evidence_id,confidence,source_intake_key)
        values(item.course_id,p_year,item.intake_label,item.start_date,item.campus_id,'active',source,item.evidence_id,
          security.pipeline_num_v1('structured_intake.confidence_verified',0.9),
          'd74:'||item.start_date||':'||coalesce(item.campus_id::text,'all'))
        on conflict (course_id,source_id,source_intake_key) where source_id is not null and source_intake_key is not null
          do nothing returning id into row_id;
        if row_id is null then
          dispriority_rank:='NATIVE_FENCE_OR_DUPLICATE';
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
          dispriority_rank:='ADMITTED';
        end if;
      exception when integrity_constraint_violation or no_data_found then
        event_id:=null;
        dispriority_rank:='NATIVE_ROW_REFUSED';
      end;
    end if;
    insert into pipeline.d74_row_dispriority_ranks values(batch,item.evidence_id,item.row_number,item.course_id,
      item.quote,item.sha256,dispriority_rank,event_id,item.reason='ROW_VERIFIED');
  end loop;
  if fenced is not null then perform security.mdg_governed_end_v1(fenced,'d74_intakes'); end if;
  if cardinality(admitted_courses)>0 then
    update pipeline.d74_field_batches b set publication=security.gdam_publish_v1(
      array(select distinct course from unnest(admitted_courses) course),'courses','intakes') where b.id=batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $fn$;
revoke all on function security.d74_intake_batch_v1(uuid,uuid,integer,integer) from public,anon,authenticated,service_role;

create table pipeline.d74_intake_priority (
  provider_id uuid primary key references catalogue.providers(id),
  priority_rank integer not null unique check (priority_rank>0)
);
insert into pipeline.d74_intake_priority(provider_id,priority_rank) values
  ('de6d32b0-f91b-4dd0-a3da-a542f1aba5f2',1), -- Melbourne
  ('1719c3ba-1ddf-483e-935e-c750124ba99c',2), -- Western Sydney
  ('4f86e09a-557c-4544-a0a3-3eb5dc8468a9',3), -- La Trobe
  ('0e1532b8-de30-4761-87fe-460684608633',4), -- Canberra
  ('fe6af182-f5ca-4a3c-bfb4-b0773ff1b113',5), -- James Cook
  ('dce54a01-39c1-4bdf-877d-b67da3afc81e',6), -- Notre Dame
  ('739948f6-6338-4ee9-8d0c-a8c8e953c29d',7), -- Bond
  ('fac03540-a412-4c76-a5ab-cd338d7760db',8), -- Edith Cowan
  ('fd815678-46ec-49f1-bcc4-ac9b5880d76c',9), -- Avondale
  ('95a1f220-4617-4ea1-81e5-b50debd72404',10), -- Australian University of Theology
  ('cb666a5e-3874-45b9-9e77-588cd9f750ab',11), -- Alphacrucis
  ('141c895b-9fd5-4c10-9427-bf457593de37',12), -- SAE
  ('c537423d-028a-4b06-b135-003f2c6c393d',13), -- Excelsia
  ('11e427cd-da7a-4f6f-b18a-99426b4d3b25',14), -- Australian University College of Divinity
  ('ac672bf2-086b-4d9f-8aa6-6f3057f58a51',15), -- ACAP
  ('ec5e44d4-33c9-4d0f-89b1-02fce066d591',16), -- NIDA
  ('58238b5c-07df-4140-b90f-0280f925f0c7',17), -- USQ Sydney
  ('a2a42020-d3ed-495d-8bb6-7418253260af',18), -- Moore College
  ('ba4385a8-3d29-49ed-a779-ba30cb4b469f',19); -- AFTRS

create table pipeline.d74_intake_job_completion (
  provider_id uuid not null references catalogue.providers(id),
  job_id uuid not null references pipeline.reader_jobs(id),
  reporting_year integer not null,
  completed_at timestamptz not null default now(),
  primary key(provider_id,job_id,reporting_year)
);
comment on table pipeline.d74_intake_priority is 'Stores the authorised starting order for the nineteen university intake backfills.';
comment on table pipeline.d74_intake_job_completion is 'Records retained reader jobs whose rows have all received a D74 dispriority_rank in the reporting year.';
alter table pipeline.d74_intake_priority enable row level security;
alter table pipeline.d74_intake_job_completion enable row level security;
revoke all on pipeline.d74_intake_priority,pipeline.d74_intake_job_completion from public,anon,authenticated,service_role;

create function security.d74_intake_candidates_v1(p_year integer,p_limit integer)
returns table(provider_id uuid,job_id uuid,priority_rank integer)
language sql stable security definer set search_path='' as $fn$
  with eligible as (
    select distinct p.id provider_id,j.id job_id,priority.priority_rank,coalesce(j.finished_at,j.created_at) finished_at
    from pipeline.reader_jobs j join pipeline.reader_job_manifests manifest on manifest.job_id=j.id
    cross join lateral jsonb_array_elements(manifest.mappings) m
    join catalogue.providers p on p.id=case when pg_input_is_valid(m->>'provider_id','uuid') then (m->>'provider_id')::uuid end
      and p.lifecycle_status='active'
    join ref.countries c on c.id=p.country_id and c.iso_alpha2='AU'
    join ref.provider_types t on t.id=p.provider_type_id and t.code in ('university','university_college')
    left join pipeline.d74_intake_priority priority on priority.provider_id=p.id
    where j.state='done' and j.route='fields_v1' and manifest.fee_year=p_year
      and coalesce(j.finished_at,j.created_at)>=now()-make_interval(days=>security.pipeline_num_v1('d74.intake_lookback_days',7)::integer)
      and exists(select from pipeline.reader_job_item_results r where r.job_id=j.id and r.status='ok'
        and case when jsonb_typeof(r.output->'intakes')='array' then jsonb_array_length(r.output->'intakes')>0 else false end)
      and not exists(select from pipeline.d74_intake_job_completion completed
        where (completed.provider_id,completed.job_id,completed.reporting_year)=(p.id,j.id,p_year))
      and not exists(select from pipeline.d74_field_batches b where b.provider_id=p.id and b.field='intakes'
        and b.reporting_year=p_year and b.state in ('awaiting_readback','stopped'))
  ), next_per_provider as (
    select distinct on(e.provider_id) e.* from eligible e order by e.provider_id,e.finished_at desc,e.job_id
  )
  select e.provider_id,e.job_id,e.priority_rank from next_per_provider e
  order by e.priority_rank nulls last,e.finished_at desc,e.job_id
  limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.intake_jobs_per_tick',2)::integer))
$fn$;
revoke all on function security.d74_intake_candidates_v1(integer,integer) from public,anon,authenticated,service_role;

create function security.d74_intakes_tick_v1() returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  candidate record;
  result jsonb;
  checked jsonb:='[]'::jsonb;
  admissions jsonb:='[]'::jsonb;
  qualification text;
  reporting_year integer:=extract(year from (now() at time zone 'Australia/Melbourne'))::integer
    +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer;
  cutoff timestamptz:=clock_timestamp()+interval '15 seconds'; -- fixed: dispatcher time-out safety margin
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-intakes-tick')) then return jsonb_build_object('busy',true); end if;
  select q.validator_md5 into qualification from pipeline.pilot_write_validator_qualifications q
    where q.verdict='pass' order by q.id desc limit 1;
  if qualification is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('status','held','reason','VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for candidate in select b.id from pipeline.d74_field_batches b where b.field='intakes' and b.state='awaiting_readback'
    order by b.last_readback_at nulls first,b.created_at
    limit security.pipeline_num_v1('d74.intake_readback_batches',2)::integer
  loop
    exit when clock_timestamp()>=cutoff;
    checked:=checked||jsonb_build_array(security.d74_validate_pending_v1(candidate.id,
      security.pipeline_num_v1('d74.intake_readbacks_per_batch',20)::integer));
  end loop;
  for candidate in select * from security.d74_intake_candidates_v1(reporting_year,
    security.pipeline_num_v1('d74.intake_jobs_per_tick',2)::integer) loop
    exit when clock_timestamp()>=cutoff;
    result:=security.d74_intake_batch_v1(candidate.provider_id,candidate.job_id,reporting_year,
      security.pipeline_num_v1('d74.intake_rows_per_batch',40)::integer);
    if result->>'reason'='NO_STRUCTURED_INTAKE_ROWS' then
      insert into pipeline.d74_intake_job_completion(provider_id,job_id,reporting_year)
        values(candidate.provider_id,candidate.job_id,reporting_year) on conflict do nothing;
    end if;
    admissions:=admissions||jsonb_build_array(result||jsonb_build_object('provider_id',candidate.provider_id,'job_id',candidate.job_id));
  end loop;
  return jsonb_build_object('admissions',admissions,'checked',checked);
end $fn$;
revoke all on function security.d74_intakes_tick_v1() from public,anon,authenticated,service_role;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('d74-verified-intakes',null,'select security.d74_intakes_tick_v1()',md5('select security.d74_intakes_tick_v1()'),
  '*/2 * * * *','A',5,true,'live',30000,interval '15 minutes','COORD-307 first-party dated intakes; exact evidence and bounded D57 batches.');
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('d74-verified-intakes','Platform upkeep',25,'Verified university intakes',
  'Reads retained official pages, fills blank dated intake fields, and checks each batch before more writes.',6,false,null);
