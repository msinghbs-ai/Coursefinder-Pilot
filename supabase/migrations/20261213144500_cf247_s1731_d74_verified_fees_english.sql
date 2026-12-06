-- CF-247 s1731 (D74 D-2): quote-verified 2027 international fees and IELTS.
-- Replaces: the need for provider-specific reviewed rows before exact-evidence D74 field admission.
-- Retires: none. Native price and English gates remain authoritative.

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values
  ('pipeline','d74.field_rows_per_batch','Verified fee and IELTS batch size',
    'Maximum stored fee or IELTS rows decided in one university batch.','number','40',1,40,'rows',3607,'D74',
    'security.d74_fee_batch_v1, security.d74_english_batch_v1','COORD-307, COORD-20261207-309'),
  ('pipeline','d74.field_jobs_per_tick','New verified fee and IELTS jobs',
    'Maximum new university and field pairs started by one dispatcher firing.','number','2',1,10,'jobs',3608,'D74',
    'security.d74_field_candidates_v1, security.d74_fields_tick_v1','COORD-20261207-309'),
  ('pipeline','d74.field_readback_batches','Verified fee and IELTS batches checked per firing',
    'Maximum batches sent through the write checker per dispatcher firing.','number','2',1,10,'batches',3609,'D74',
    'security.d74_fields_tick_v1','COORD-20261207-309'),
  ('pipeline','d74.field_readbacks_per_batch','Verified fee and IELTS receipts checked per batch',
    'Maximum D57 read-backs attempted in one pending batch per firing.','number','20',1,40,'receipts',3610,'D74',
    'security.d74_fields_tick_v1','COORD-20261207-309');

-- Initial bands are the observed AU university and university-college 2027 annual AUD rate ranges
-- for each study level. Snapshot once. Later admissions must not widen their own bands.
with bands as (
  select l.code,l.name,min(f.amount) floor,max(f.amount) ceiling
  from catalogue.course_fees f
  join catalogue.courses c on c.id=f.course_id and c.lifecycle_status='active'
  join catalogue.providers p on p.id=c.provider_id and p.lifecycle_status='active'
  join ref.countries country on country.id=p.country_id and country.iso_alpha2='AU'
  join ref.provider_types typ on typ.id=p.provider_type_id and typ.code in ('university','university_college')
  join ref.study_levels l on l.id=c.study_level_id
  where f.status='active' and f.audience='international' and f.currency_code='AUD' and f.amount>0
    and f.fee_type='provider_current_tuition' and f.basis in ('annual','indicative_annual')
    and f.fee_year=extract(year from (now() at time zone 'Australia/Melbourne'))::integer
      +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer
  group by l.code,l.name
), setting_rows as (
  select b.code,b.name,s.suffix,s.label,s.amount
  from bands b cross join lateral (values ('min','floor',b.floor),('max','ceiling',b.ceiling)) s(suffix,label,amount)
)
insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
select 'pipeline','d74.fee_level.'||s.code||'.'||s.suffix,s.name||' annual fee '||s.label,
  'Review a same-level 2027 annual AUD fee outside the published range instead of admitting it automatically.',
  'number',to_jsonb(s.amount),0,999999999.99,'AUD',3650,'D74','security.d74_fee_level_reason_v1',
  'COORD-20261207-311: observed annual AUD rates of AU universities and university colleges at deployment'
from setting_rows s;

create function security.d74_fee_level_reason_v1(p_course uuid,p_amount numeric) returns text
language sql stable security definer set search_path='' as $fn$
  select coalesce((
    select case
      when b.floor is null or b.ceiling is null or b.floor>b.ceiling then 'FEE_LEVEL_BAND_MISSING'
      when p_amount not between b.floor and b.ceiling then 'FEE_OUTSIDE_LEVEL_BAND'
      else 'OK'
    end
    from catalogue.courses c join ref.study_levels l on l.id=c.study_level_id
    cross join lateral (
      select security.pipeline_num_v1('d74.fee_level.'||l.code||'.min',null) floor,
        security.pipeline_num_v1('d74.fee_level.'||l.code||'.max',null) ceiling
    ) b
    where c.id=p_course
  ),'FEE_LEVEL_BAND_MISSING')
$fn$;
revoke all on function security.d74_fee_level_reason_v1(uuid,numeric) from public,anon,authenticated,service_role;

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
      when f.amount is null or f.amount<=0 or f.quote ~* '\m(USD|NZD|CAD|SGD|EUR|GBP)\M'
        or not coalesce(replace(f.quote,',','') ~*
        ('(\mAUD\M[[:space:]]*[$]?[[:space:]]*|\mA[$][[:space:]]*|(?<![[:alpha:]])[$][[:space:]]*)'
          ||replace(trim_scale(f.amount)::text,'.','[.]')||'([.]00)?(?![0-9.])'),false)
        then 'AUD_VALUE_NOT_IN_QUOTE'
      when coalesce(f.fee->>'period',f.output->>'fee_period','') not in ('year','annual')
        or not coalesce(f.quote ~* '\m(annual|per[[:space:]]+year|per[[:space:]]+eftsl)\M',false)
        then 'FEE_BASIS_UNPROVED'
      when exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international') then 'FIELD_ALREADY_FILLED'
      when band.reason<>'OK' then band.reason
      else 'ROW_VERIFIED'
    end
  from fees f cross join lateral(select security.d74_fee_level_reason_v1(f.course_id,f.amount) reason) band
  order by f.evidence_id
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
      when length(coalesce(e.quote,'')) not between 8 and 400 then 'IELTS_QUOTE_OUTSIDE_NATIVE_RANGE' -- fixed: native IELTS reader evidence width
      when e.printed is null or not coalesce(security.gdam_printed_v1(e.printed,e.quote),false) then 'QUOTE_NOT_ON_PAGE'
      when e.quote ~* '\m(ielts general training|english pathway|foundation pathway|english language course)\M'
        then 'IELTS_PATHWAY_OR_NON_ACADEMIC'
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
    order by v.evidence_id limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.field_rows_per_batch',40)::integer))) p;
  if selected is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_FEE_ROWS'); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'fees',p_year,'running') returning id into batch;
  if cardinality(courses)>0 then
    fenced:=security.mdg_governed_begin_v1('d74:'||batch,courses,array['fees'],null);
    source:=security.coverage_sweep_source(p_provider);
    select jsonb_agg(jsonb_build_object('course_id',p.course_id,'amount',p.amount,'audience','international',
      'fee_type','provider_current_tuition','fee_year',p_year,'period','year','currency_code','AUD',
      'source_id',source,'evidence_id',p.evidence_id,'row_text',p.quote,
      'source_fee_key',upper(c.course_code)||':d74:'||p_year,
      'notes','D74 quote-backed annual international fee',
      'confidence',security.pipeline_num_v1('structured_intake.confidence_verified',0.9),
      'course_years',case lower(c.duration_unit) when 'years' then c.duration_value
        when 'semesters' then c.duration_value/2 when 'months' then c.duration_value/12
        when 'weeks' then c.duration_value/52 end) order by p.evidence_id)
      into requests
    from jsonb_to_recordset(selected) p(course_id uuid,amount numeric,evidence_id uuid,quote text,reason text)
    join catalogue.courses c on c.id=p.course_id
    where p.reason='ROW_VERIFIED' and source is not null and c.course_code is not null
      and not exists(select from catalogue.course_fees f where f.course_id=p.course_id
        and (f.status='active' and f.audience='international' and f.fee_year=p_year
          or f.source_id=source and f.source_fee_key=upper(c.course_code)||':d74:'||p_year));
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
        where x->>'course_id'=item.course_id::text;
      disposition:=case when source is null then 'NATIVE_SOURCE_MISSING'
        when writer_row is null and exists(select from catalogue.course_fees f
          where f.course_id=item.course_id and f.status='active' and f.audience='international' and f.fee_year=p_year)
          then 'FIELD_ALREADY_FILLED'
        when writer_row is null then 'NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING'
        when writer_row->>'outcome'='admitted' then 'ADMITTED'
        when writer_row->>'reason'='identity_gate' then 'NATIVE_FEE_IDENTITY_HELD'
        when writer_row->>'reason'='refused_by_lock_or_fence' then 'NATIVE_FEE_LOCK_OR_FENCE'
        when writer_row->>'reason'='source_not_approved' then 'NATIVE_FEE_SOURCE_NOT_APPROVED'
        when writer_row->>'reason'='vet_row' then 'NATIVE_FEE_VET_ROW'
        else 'NATIVE_FEE_ROW_REFUSED' end;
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
  update pipeline.d74_field_batches b
    set publication=jsonb_build_object('readback',written->'readback','native_counts',written->'counts')
    where b.id=batch;
  return security.d74_batch_readback_v1(batch);
end $fn$;
revoke all on function security.d74_fee_batch_v1(uuid,uuid,integer,integer) from public,anon,authenticated,service_role;

create function security.d74_english_batch_v1(p_provider uuid,p_job uuid,p_year integer,p_limit integer) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  batch uuid;
  item record;
  fence jsonb;
  selected jsonb;
  courses uuid[];
  admitted uuid[]:='{}';
  extractor text;
  result jsonb;
  row_id uuid;
  source uuid;
  test_id uuid;
  event_id bigint;
  disposition text;
  components jsonb;
  previous_extractor text:=coalesce(current_setting('cf.elr_extractor',true),'');
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-english:'||p_provider)) then return jsonb_build_object('state','busy'); end if;
  if exists(select from pipeline.d74_field_batches b where b.provider_id=p_provider and b.field='english'
      and b.reporting_year=p_year and b.state in ('awaiting_readback','stopped')) then
    return jsonb_build_object('state','held','reason','PRIOR_D57_BATCH_PENDING_OR_STOPPED');
  end if;
  with pending as (
    select p.* from security.d74_english_proofs_v1(p_provider,p_job,p_year) p
    where not exists(
      select from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id=d.batch_id
      where (b.provider_id,b.job_id,b.field,b.reporting_year)=(p_provider,p_job,'english',p_year)
        and (d.evidence_id,d.row_number)=(p.evidence_id,p.row_number))
  ), resolved as (
    select p.course_id,(array_agg(p.evidence_id order by p.evidence_id))[1] chosen,
      count(distinct (p.overall,p.minimum_band)) readings
    from pending p where p.reason='ROW_VERIFIED' group by p.course_id
  ), picked as (
    select p.evidence_id,p.row_number,p.course_id,p.overall,p.minimum_band,p.quote,p.sha256,
      case when r.readings>1 then 'CONFLICTING_VERIFIED_IELTS'
        when p.reason='ROW_VERIFIED' and r.chosen<>p.evidence_id then 'DUPLICATE_VERIFIED_IELTS'
        else p.reason end reason
    from pending p left join resolved r on r.course_id=p.course_id and p.reason='ROW_VERIFIED'
    order by p.evidence_id
    limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.field_rows_per_batch',40)::integer))
  )
  select jsonb_agg(to_jsonb(p) order by p.evidence_id),
    array_agg(distinct p.course_id) filter(where p.reason='ROW_VERIFIED') into selected,courses
  from picked p;
  if selected is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_IELTS_ROWS'); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'english',p_year,'running') returning id into batch;
  if cardinality(courses)>0 then
    fence:=security.mdg_governed_begin_v1('d74:'||batch,courses,array['english'],null);
    select t.id into strict test_id from ref.english_tests t where t.code='IELTS';
  end if;
  extractor:='d74-row-verified-'||batch;
  for item in select * from jsonb_to_recordset(selected) p(evidence_id uuid,row_number bigint,course_id uuid,
    overall numeric,minimum_band numeric,quote text,sha256 text,reason text)
  loop
    disposition:=item.reason;
    event_id:=null;
    if disposition='ROW_VERIFIED' then
      begin
        if not exists(select from pipeline.coverage_course_pages p join pipeline.evidence_artifacts e
            on e.id=p.evidence_id and e.source_url=p.url where p.course_id=item.course_id
            and p.provider_id=p_provider and p.status='bound' and p.read_status='read' and p.evidence_id=item.evidence_id) then
          disposition:='ELR_NATIVE_EVIDENCE_UNBOUND';
        elsif exists(select from catalogue.course_english_requirements r where r.course_id=item.course_id and r.status='active') then
          disposition:='FIELD_ALREADY_FILLED';
        elsif exists(select from pipeline.manual_locks l where l.entity='course' and l.entity_id=item.course_id
            and l.field in ('english','english_requirements','course_english')) then
          disposition:='MANUAL_LOCK';
        else
          -- The proof requires explicit all-band language, so these are minimum scores in each of the four components.
          components:=jsonb_build_object('listening',item.minimum_band,'reading',item.minimum_band,
            'writing',item.minimum_band,'speaking',item.minimum_band);
          perform set_config('cf.elr_extractor',extractor,true);
          result:=security.elr_det_record_v1(jsonb_build_array(jsonb_build_object(
            'course_id',item.course_id,'evidence_id',item.evidence_id,'sha256',item.sha256,
            'readings',jsonb_build_array(jsonb_build_object('key','ielts','quote',item.quote,
              'value',jsonb_build_object('overall',item.overall,'components',components),
              'strength','stated_minimum')))),'d74:'||batch);
          perform set_config('cf.elr_extractor',previous_extractor,true);
          if result->>'rows_written'='1' then
            select r.id,r.source_id into strict row_id,source
            from catalogue.course_english_requirements r
            where (r.course_id,r.english_test_id,r.evidence_id)=(item.course_id,test_id,item.evidence_id)
              and r.status='active' and r.overall_score=item.overall and r.component_scores=components;
            insert into pipeline.admin_control_events(area,action,target,detail)
              select 'english','pilot_write_v1',row_id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
                'method','row_verified','table','catalogue.course_english_requirements','row_id',row_id,
                'provider_id',p_provider,'course_id',item.course_id,'source_id',source,
                'batch',batch,'reader_job_id',p_job,'write','insert','quote',item.quote,
                'after',jsonb_build_object('course_id',item.course_id,'english_test_id',test_id,
                  'overall_score',item.overall,'component_scores',components,'status','active',
                  'source_id',source,'evidence_id',item.evidence_id),
                'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
              from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
              returning id into strict event_id;
            admitted:=array_append(admitted,item.course_id);
            disposition:='ADMITTED';
          else
            disposition:=case when result->>'review'='1' then 'ELR_LAYER4_REVIEW'
              when result->>'held'='1' then 'ELR_NATIVE_ADMISSION_HELD'
              else 'ELR_NATIVE_ROW_REFUSED' end;
          end if;
        end if;
      exception when integrity_constraint_violation or no_data_found then
        event_id:=null;
        disposition:='ELR_NATIVE_ROW_REFUSED';
      end;
    end if;
    insert into pipeline.d74_row_dispositions values(batch,item.evidence_id,item.row_number,item.course_id,
      item.quote,item.sha256,disposition,event_id,item.reason='ROW_VERIFIED');
  end loop;
  if fence is not null then perform security.mdg_governed_end_v1(fence,'d74_english'); end if;
  if cardinality(admitted)>0 then
    update pipeline.d74_field_batches b set publication=security.gdam_publish_v1(admitted,'courses','english') where b.id=batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $fn$;
revoke all on function security.d74_english_batch_v1(uuid,uuid,integer,integer) from public,anon,authenticated,service_role;

create table pipeline.d74_field_job_completion (
  provider_id uuid not null references catalogue.providers(id),
  job_id uuid not null references pipeline.reader_jobs(id),
  field text not null check(field in ('fees','english')),
  reporting_year integer not null,
  completed_at timestamptz not null default now(),
  primary key(provider_id,job_id,field,reporting_year)
);
comment on table pipeline.d74_field_job_completion is 'Retained fee and English reader jobs with a complete D74 row disposition for a provider and year.';
alter table pipeline.d74_field_job_completion enable row level security;
revoke all on pipeline.d74_field_job_completion from public,anon,authenticated,service_role;

create function security.d74_field_candidates_v1(p_year integer,p_limit integer)
returns table(provider_id uuid,job_id uuid,field text)
language sql stable security definer set search_path='' as $fn$
  with eligible as (
    select distinct p.id provider_id,j.id job_id,f.field,priority.priority_rank,
      coalesce(j.finished_at,j.created_at) finished_at
    from pipeline.reader_job_manifests m join pipeline.reader_jobs j on j.id=m.job_id
    cross join lateral jsonb_array_elements(m.mappings) map
    join catalogue.providers p on p.id=case when pg_input_is_valid(map->>'provider_id','uuid') then (map->>'provider_id')::uuid end
      and p.lifecycle_status='active'
    join ref.countries country on country.id=p.country_id and country.iso_alpha2='AU'
    join ref.provider_types typ on typ.id=p.provider_type_id and typ.code in ('university','university_college')
    left join pipeline.d74_intake_priority priority on priority.provider_id=p.id
    cross join (values ('fees','fee'),('english','ielts')) f(field,output_key)
    where j.state='done' and j.route='fields_v1' and m.fee_year=p_year
      and coalesce(j.finished_at,j.created_at)>=now()-make_interval(days=>security.pipeline_num_v1('d74.intake_lookback_days',7)::integer)
      and exists(select from pipeline.reader_job_item_results r where r.job_id=j.id and r.status='ok'
        and jsonb_typeof(r.output->f.output_key)='object')
      and not exists(select from pipeline.d74_field_job_completion c
        where (c.provider_id,c.job_id,c.field,c.reporting_year)=(p.id,j.id,f.field,p_year))
      and not exists(select from pipeline.d74_field_batches b where b.provider_id=p.id and b.field=f.field
        and b.reporting_year=p_year and b.state in ('awaiting_readback','stopped'))
  ), next_per_field as (
    select distinct on(e.provider_id,e.field) e.* from eligible e
    order by e.provider_id,e.field,e.finished_at desc,e.job_id
  )
  select e.provider_id,e.job_id,e.field from next_per_field e
  order by e.priority_rank nulls last,e.finished_at desc,e.provider_id,e.field,e.job_id
  limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.field_jobs_per_tick',2)::integer))
$fn$;
revoke all on function security.d74_field_candidates_v1(integer,integer) from public,anon,authenticated,service_role;

create function security.d74_fields_tick_v1() returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  work record;
  result jsonb;
  admissions jsonb:='[]';
  checked jsonb:='[]';
  qualified_hash text;
  reporting_year integer:=extract(year from (now() at time zone 'Australia/Melbourne'))::integer
    +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer;
  batch_size integer:=security.pipeline_num_v1('d74.field_rows_per_batch',40)::integer;
  cutoff timestamptz:=clock_timestamp()+interval '15 seconds'; -- fixed: dispatcher time-out safety margin
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-fields-tick')) then return jsonb_build_object('busy',true); end if;
  select q.validator_md5 into qualified_hash from pipeline.pilot_write_validator_qualifications q
    where q.verdict='pass' order by q.id desc limit 1;
  if qualified_hash is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('status','held','reason','VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for work in select b.id from pipeline.d74_field_batches b
    where b.field in ('fees','english') and b.state='awaiting_readback'
    order by b.last_readback_at nulls first,b.created_at
    limit security.pipeline_num_v1('d74.field_readback_batches',2)::integer
  loop
    exit when clock_timestamp()>=cutoff;
    checked:=checked||jsonb_build_array(security.d74_validate_pending_v1(work.id,
      security.pipeline_num_v1('d74.field_readbacks_per_batch',20)::integer));
  end loop;
  for work in select * from security.d74_field_candidates_v1(reporting_year,
        security.pipeline_num_v1('d74.field_jobs_per_tick',2)::integer)
  loop
    exit when clock_timestamp()>=cutoff;
    result:=case work.field when 'fees' then security.d74_fee_batch_v1(work.provider_id,work.job_id,reporting_year,batch_size)
      else security.d74_english_batch_v1(work.provider_id,work.job_id,reporting_year,batch_size) end;
    if result->>'reason' in ('NO_STRUCTURED_FEE_ROWS','NO_STRUCTURED_IELTS_ROWS') then
      insert into pipeline.d74_field_job_completion(provider_id,job_id,field,reporting_year)
        values(work.provider_id,work.job_id,work.field,reporting_year) on conflict do nothing;
    end if;
    admissions:=admissions||jsonb_build_array(result||jsonb_build_object(
      'provider_id',work.provider_id,'job_id',work.job_id,'field',work.field));
  end loop;
  return jsonb_build_object('admissions',admissions,'checked',checked);
end $fn$;
revoke all on function security.d74_fields_tick_v1() from public,anon,authenticated,service_role;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values('d74-verified-fees-english',null,'select security.d74_fields_tick_v1()',md5('select security.d74_fields_tick_v1()'),
  '*/2 * * * *','A',6,true,'live',30000,interval '15 minutes','COORD-307: quoted 2027 international fees and IELTS with exact row evidence and bounded D57 read-back.');
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('d74-verified-fees-english','Platform upkeep',26,'Verified university fees and IELTS',
  'Reads retained university course pages, fills blank 2027 international fees and IELTS, and checks each batch.',6,false,null);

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
