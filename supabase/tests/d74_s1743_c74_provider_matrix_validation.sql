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
