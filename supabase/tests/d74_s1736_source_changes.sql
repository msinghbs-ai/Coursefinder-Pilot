do $test$
declare
  baseline constant bigint:=112047;
  canberra_provider constant uuid:='0e1532b8-de30-4761-87fe-460684608633';
  original catalogue.course_intakes;
  captured pipeline.evidence_artifacts;
  prior_quote text;
  fresh_artifact uuid;
  batch uuid;
  changed pipeline.d74_source_changes;
  disposition text;
  material jsonb;
  fixture_sha text:=encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex');
  fixture_quote constant text:='Semester 1 starts 16 February 2027';
begin
  select i.* into strict original from pipeline.admin_control_events e
    join catalogue.course_intakes i on i.id::text=e.detail->>'row_id' where e.id=baseline and i.status='active';
  select e.detail->>'quote' into strict prior_quote from pipeline.admin_control_events e where e.id=baseline;
  select * into strict captured from pipeline.evidence_artifacts e where e.id=original.evidence_id;
  -- Supply a new normalised proof downstream of the unchanged reader gate. All fixture rows roll back.
  insert into pipeline.evidence_artifacts(entity_id,source_id,evidence_type,source_url,storage_path,content_hash,mime_type,captured_at,metadata)
  values(captured.entity_id,captured.source_id,captured.evidence_type,captured.source_url,captured.storage_path,
    fixture_sha,captured.mime_type,greatest(now(),captured.captured_at)+interval '1 second','{"d74_fixture":true}')
  returning id into fresh_artifact;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
  select canberra_provider,b.job_id,'intakes',original.intake_year,'running'
  from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id=b.id and d.receipt_id=baseline
  returning id into batch;
  material:=jsonb_build_object('start_date','2027-02-16','intake_year',original.intake_year,
    'campus_id',original.campus_id,'intake_label',original.intake_label,'status','active');
  insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,proof_ok,proposed_value)
  values(batch,fresh_artifact,1,original.course_id,fixture_quote,fixture_sha,'FIELD_ALREADY_FILLED',true,material)
  returning reason into disposition;
  select * into strict changed from pipeline.d74_source_changes s where s.batch_id=batch and s.previous_row_id=original.id;
  if disposition<>'SOURCE_VALUE_CHANGED' or changed.previous_quote is distinct from prior_quote
    or changed.new_quote<>fixture_quote or changed.previous_sha256<>captured.content_hash
    or changed.new_sha256<>fixture_sha or not exists(select from pipeline.layer4_review_items i where i.id=changed.review_id
      and i.status='pending' and i.layer2_state#>>'{both_sources,new_quote}'=fixture_quote
      and i.layer2_state#>>'{both_sources,prior_quote}'=prior_quote) then
    raise exception 'D-7: source change did not preserve the old and new quote on one review: %',to_jsonb(changed);
  end if;
  insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,proof_ok,proposed_value)
  values(batch,fresh_artifact,2,original.course_id,fixture_quote,fixture_sha,'FIELD_ALREADY_FILLED',true,material);
  if (select count(*) from pipeline.d74_source_changes s where s.batch_id=batch)<>1
    or not exists(select from catalogue.course_intakes i where (i.id,i.start_date,i.status)=(original.id,original.start_date,'active'))
    or has_function_privilege('authenticated','security.d74_source_change_record_v1()','execute') then
    raise exception 'D-7: the original changed, the review was duplicated, or the internal trigger became callable';
  end if;
  raise exception 'CF-DBTEST-PASSED s1736 newer evidence and exact prior quote held under one Layer 4 item while the original stayed active';
end $test$;
