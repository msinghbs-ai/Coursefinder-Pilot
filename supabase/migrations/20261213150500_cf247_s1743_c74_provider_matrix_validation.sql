-- CF-247 s1743 (COORD-20261206-282, C74): register the provider.small native provider-minimum receipt with the D57 validator.
-- Replaces: catalogue.provider_entry_matrix receipts being held as an unknown target.
-- Retires: none. The provider matrix writer and provider publication stage stay in place.
-- Changes the live validator fingerprint. COORD runs the existing qualification after deployment.
create function security.brain_small_provider_c74_receipt_v1(p_run uuid,p_event bigint) returns boolean
language sql stable security definer set search_path='' as $fn$
  select exists (
    select from pipeline.university_runs u
    join catalogue.providers provider on provider.id=u.provider_id and provider.lifecycle_status='active'
    join ref.countries country on country.id=provider.country_id and country.iso_alpha2='AU'
    left join ref.provider_types provider_type on provider_type.id=provider.provider_type_id
    join pipeline.admin_control_events event on event.id=p_event and event.created_at>=u.started_at
      and event.action='pilot_write_v1' and event.detail->>'contract'='pilot_write_v1'
      and event.detail->>'by'='provider.small' and event.detail->>'table'='catalogue.provider_entry_matrix'
      and event.detail->>'batch'=u.id::text and event.detail->>'provider_id'=u.provider_id::text
    join catalogue.provider_entry_matrix matrix
      on matrix.id=case when pg_input_is_valid(event.detail->>'row_id','uuid') then (event.detail->>'row_id')::uuid end
      and matrix.provider_id=u.provider_id and matrix.matrix_kind='provider_minimum' and matrix.course_id is null
      and matrix.study_level_id is not null and matrix.status='active' and matrix.valid_to is null
      and matrix.run_id::text=event.detail->>'matrix_run' and matrix.source_id::text=event.detail->>'source_id'
      and matrix.quote=event.detail->>'quote'
      and (event.detail->'after') @> jsonb_build_object('study_level_id',matrix.study_level_id,
        'country_id',matrix.country_id,'qualification_name',matrix.qualification_name,'min_grade',matrix.min_grade,
        'min_value',matrix.min_value,'grade_scale',matrix.grade_scale,'audience',matrix.audience,
        'intake_year',matrix.intake_year,'conditions',matrix.conditions,'benchmark_band',matrix.benchmark_band)
    join pipeline.structured_intake_items item
      on item.id=case when pg_input_is_valid(event.detail->>'item','uuid') then (event.detail->>'item')::uuid end
      and item.provider_id=u.provider_id and item.course_id is null and item.created_at>=u.started_at
      and item.created_at<=matrix.created_at and matrix.created_at<=event.created_at
      and item.submitter='native-l1-small-entry' and item.batch_ref='provider.small:'||u.id
      and item.domain='aer' and item.scope='provider_minimum' and item.status='proposed'
      and item.verification#>>'{admission,writer}'='public.svc_entry_matrix_record'
      and item.verification#>>'{admission,run_id}'=matrix.run_id::text
      and item.verification#>>'{admission,evidence_id}'=matrix.evidence_id::text
    join pipeline.entry_matrix_runs comparison on comparison.id=matrix.run_id and comparison.provider_id=u.provider_id
      and comparison.source_id=matrix.source_id and comparison.content_hash=matrix.content_hash
      and comparison.state='done' and comparison.rows_admitted>0
    join pipeline.entry_matrix_sources source on source.id=comparison.source_id and source.provider_id=u.provider_id
      and source.status<>'inactive' and security.structured_intake_url_v1(source.url)=security.structured_intake_url_v1(matrix.source_url)
    join pipeline.evidence_artifacts copy on copy.id=matrix.evidence_id and copy.content_hash=matrix.content_hash
      and copy.source_url=matrix.source_url and copy.storage_path is not null
      and event.detail#>>'{evidence,id}'=copy.id::text and event.detail#>>'{evidence,sha256}'=copy.content_hash
      and event.detail#>>'{evidence,url}'=copy.source_url and event.detail#>>'{evidence,storage_path}'=copy.storage_path
    where u.id=p_run and u.template_key='provider.small' and not u.sandbox
      and coalesce(provider_type.code,'') not in ('university','university_college')
      and security.provider_page_host_v1(u.provider_id,copy.source_url)='own'
      and exists (select from jsonb_array_elements(case when jsonb_typeof(item.candidate->'proof')='array'
        then item.candidate->'proof' else '[]'::jsonb end) proof
        where proof->>'quote'=matrix.quote and proof->>'sha256'=copy.content_hash)
  )
$fn$;
revoke all on function security.brain_small_provider_c74_receipt_v1(uuid,bigint) from public,anon,authenticated,service_role;

-- The registration and hook below are rehearsed together. They alter the validator fingerprint.
insert into pipeline.pilot_write_validator_targets(table_name,id_column,kind,compare_keys,consumer_scope,
  lock_entity,lock_entity_column,lock_fields,note)
values('catalogue.provider_entry_matrix','id','value',
  array['provider_id','course_id','matrix_kind','study_level_id','country_id','qualification_name','min_grade',
    'min_value','grade_scale','benchmark_band','conditions','audience','intake_year','status','quote','source_id','evidence_id','run_id'],
  'none','provider','provider_id',array['entry_matrix','entry_requirements','all'],
  'C74 provider-minimum matrix values require exact native, provider and retained-copy proof. Consumer publication is a provider-field stage.');

do $register$
declare
  d text:=pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure);
  r text:=pg_get_functiondef('security.brain_small_provider_readback_v1(uuid,bigint[])'::regprocedure);
  source_anchor text:=$old$    if v_src is null then v_missing := v_missing || 'source'::text;$old$;
  proof_anchor text:=$old$  if v_state is null and t.consumer_scope = 'scholarship' then$old$;
  read_anchor text:=$old$        when b.state<>'valid' then 'D57_VALIDATION_HELD'$old$;
begin
  if md5(d)<>'8351a82fa9552ad76f2c33842f0c80c9' or md5(r)<>'2c56f25bc4f8bfcaebc3b77d9ddef66a'
    or strpos(d,'    -- C58 checks: source, course identity, evidence parts'||chr(10)||source_anchor)=0
    or (length(d)-length(replace(d,proof_anchor,'')))/length(proof_anchor)<>1
    or (length(r)-length(replace(r,read_anchor,'')))/length(read_anchor)<>1 then
    raise exception 'DEVC: a reviewed C74 integration baseline changed'; end if;
  d:=replace(d,'    -- C58 checks: source, course identity, evidence parts'||chr(10)||source_anchor,
    '    -- C58 checks: source, course identity, evidence parts'||chr(10)||source_anchor||$new$
    elsif t.table_name='catalogue.provider_entry_matrix' then
      v_checks:=v_checks||jsonb_build_object('source',case when exists (
        select from pipeline.entry_matrix_sources s where s.id=case when pg_input_is_valid(v_src,'uuid') then v_src::uuid end
          and s.provider_id::text=v_row->>'provider_id' and s.status<>'inactive'
      ) then 'exists' else 'missing' end);$new$);
  d:=replace(d,proof_anchor,$new$  if v_state is null and t.table_name='catalogue.provider_entry_matrix' then
    if security.brain_small_provider_c74_receipt_v1(
      case when pg_input_is_valid(e.detail->>'batch','uuid') then (e.detail->>'batch')::uuid end,p_event) then
      v_checks:=v_checks||jsonb_build_object('machine_check','c74_native_provider_receipt');
    else
      v_state:='cannot_validate'; v_reason:='c74_native_provider_receipt_missing';
      v_missing:=v_missing||'c74_provider_matrix_proof'::text;
    end if;
  end if;
$new$||proof_anchor);
  r:=replace(r,read_anchor,read_anchor||$new$
        when b.target_table='catalogue.provider_entry_matrix' and security.brain_small_provider_c74_receipt_v1(p_run,b.receipt) then 'verified'$new$);
  execute d;
  execute r;
end $register$;

