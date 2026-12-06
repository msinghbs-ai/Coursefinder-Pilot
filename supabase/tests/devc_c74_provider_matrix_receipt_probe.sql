-- COORD-282. Roll back the provider-minimum identity and C74 proof check.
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

do $proof$
declare
  sample catalogue.provider_entry_matrix;
  source_path text;
  workflow_id uuid;
  unrelated_workflow uuid;
  item_id uuid:=gen_random_uuid();
  receipt bigint;
  details jsonb;
  decision jsonb;
begin
  select m.* into strict sample from catalogue.provider_entry_matrix m
    join catalogue.providers p on p.id=m.provider_id and p.lifecycle_status='active'
    join ref.countries c on c.id=p.country_id and c.iso_alpha2='AU'
    left join ref.provider_types t on t.id=p.provider_type_id
    join pipeline.entry_matrix_runs r on (r.id,r.provider_id,r.source_id,r.content_hash)=(m.run_id,m.provider_id,m.source_id,m.content_hash)
      and r.state='done' and r.rows_admitted>0
    join pipeline.entry_matrix_sources s on s.id=r.source_id and s.provider_id=r.provider_id and s.status<>'inactive'
      and security.structured_intake_url_v1(s.url)=security.structured_intake_url_v1(m.source_url)
    join pipeline.evidence_artifacts e on e.id=m.evidence_id and e.content_hash=m.content_hash and e.storage_path is not null and e.source_url=m.source_url
    where coalesce(t.code,'') not in ('university','university_college') and m.status='active' and m.valid_to is null
      and security.small_provider_eligible_v1(p.id)
      and m.matrix_kind='provider_minimum' and m.course_id is null and m.study_level_id is not null
      and security.provider_page_host_v1(m.provider_id,m.source_url)='own' order by m.id limit 1;
  select storage_path into strict source_path from pipeline.evidence_artifacts where id=sample.evidence_id;
  insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id,started_at)
    values(sample.provider_id,'scheduled','DEVC C74 rollback','provider.small',1,'source',sample.provider_id,
      sample.created_at-interval '2 seconds') returning id into workflow_id;
  insert into pipeline.university_runs(provider_id,trigger,reason,template_key,template_version,scope_kind,scope_id,started_at,sandbox)
    values(sample.provider_id,'scheduled','DEVC C74 unrelated rollback','provider.small',1,'source',sample.provider_id,
      sample.created_at-interval '2 seconds',true) returning id into unrelated_workflow;
  insert into pipeline.structured_intake_items(id,submitter,batch_ref,candidate_key,content_key,domain,provider_id,
    scope,candidate,status,verification,evidence_ids,submitted_by,created_at) values (item_id,'native-l1-small-entry',
    'provider.small:'||workflow_id,item_id::text,encode(sha256(convert_to(item_id::text,'UTF8')),'hex'),'aer',sample.provider_id,
    'provider_minimum',jsonb_build_object('proof',jsonb_build_array(jsonb_build_object('quote',sample.quote,'sha256',sample.content_hash))),
    'proposed',jsonb_build_object('admission',jsonb_build_object('writer','public.svc_entry_matrix_record','run_id',sample.run_id,'evidence_id',sample.evidence_id)),
    array[sample.evidence_id],'fixture',sample.created_at-interval '1 second');
  details:=jsonb_build_object('contract','pilot_write_v1','by','provider.small','batch',workflow_id,
    'field','p_entry_matrix','table','catalogue.provider_entry_matrix','row_id',sample.id,'provider_id',sample.provider_id,
    'source_id',sample.source_id,'quote',sample.quote,'matrix_run',sample.run_id,'item',item_id,'after',to_jsonb(sample),
    'evidence',jsonb_build_object('id',sample.evidence_id,'sha256',sample.content_hash,'url',sample.source_url,'storage_path',source_path));
  insert into pipeline.admin_control_events(area,action,target,detail)
    values('ondemand_pilot','pilot_write_v1',sample.id::text,details) returning id into receipt;
  if not security.brain_small_provider_c74_receipt_v1(workflow_id,receipt)
    or security.brain_small_provider_c74_receipt_v1(unrelated_workflow,receipt) then
    raise exception 'DEVC: exact admitted matrix proof or unrelated workflow fence failed'; end if;
  decision:=security.pilot_write_validate_v1(receipt,0,true);
  if decision->>'state' is distinct from 'valid'
    or security.brain_small_provider_readback_v1(workflow_id,array[receipt])->'passed' is distinct from 'true'::jsonb then
    raise exception 'DEVC: exact C74 admission did not pass D57 in the governed rollout: %',decision;
  end if;
  insert into pipeline.small_provider_runs(run_id,provider_id,courses_at_start)
  select workflow_id,sample.provider_id,count(*)::integer from catalogue.courses c
    where c.provider_id=sample.provider_id and c.lifecycle_status='active';
  insert into pipeline.small_provider_write_receipts(run_id,class_key,target_table,row_id,event_id)
  values(workflow_id,'entry_policy','catalogue.provider_entry_matrix',sample.id,receipt);
  update pipeline.university_runs set stage_state=jsonb_build_object('d57_receipts',jsonb_build_array(receipt)) where id=workflow_id;
  decision:=security.small_provider_validate_v1(workflow_id,'small_provider_validate','{}'::jsonb);
  if decision->>'reason' is distinct from 'D57_EXACT_BATCH_VERIFIED'
    or not exists(select from pipeline.small_provider_field_validation v where v.run_id=workflow_id
      and v.class_key='entry_policy' and v.state='verified') then
    raise exception 'DEVC: the released s1713 validation stage did not verify the registered C74 field: %',decision;
  end if;
  update pipeline.admin_control_events set detail=jsonb_set(details,'{provider_id}',to_jsonb(gen_random_uuid())) where id=receipt;
  if security.brain_small_provider_c74_receipt_v1(workflow_id,receipt) then
    raise exception 'DEVC: a foreign provider receipt passed C74'; end if;
  update pipeline.admin_control_events set detail=jsonb_set(details,'{evidence,sha256}',to_jsonb(repeat('0',64))) where id=receipt;
  if security.brain_small_provider_c74_receipt_v1(workflow_id,receipt) then
    raise exception 'DEVC: a changed artifact hash passed C74'; end if;
  update pipeline.admin_control_events set detail=details where id=receipt;
  update pipeline.structured_intake_items set status='held' where id=item_id;
  if security.brain_small_provider_c74_receipt_v1(workflow_id,receipt)
    or security.brain_small_provider_readback_v1(workflow_id,array[receipt])->'passed' is distinct from 'false'::jsonb then
    raise exception 'DEVC: an intake hold passed as an admitted row despite latest valid proof'; end if;
end $proof$;

do $done$ begin raise exception 'CF-DBTEST-PASSED DEVC C74 D57 (exact provider and native proof, registry routing, read-back and refusals)'; end $done$;
