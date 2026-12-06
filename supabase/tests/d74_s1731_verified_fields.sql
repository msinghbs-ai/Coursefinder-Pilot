do $test$
declare
  unisc constant uuid:='42ea5eb7-d243-4e4d-a780-22858a090377';
  unisc_job constant uuid:='d0c76f6c-f18e-4cfb-bda6-3c566cfaa5f0';
  fee_evidence constant uuid:='19ea5f24-c630-4302-88f3-c6092d5e8aed';
  fee_course constant uuid:='ef9d3462-a3b2-46b2-9c67-c20f41a112a6';
  canberra constant uuid:='0e1532b8-de30-4761-87fe-460684608633';
  canberra_job constant uuid:='26f90126-d3b0-405c-aaff-244a021acac2';
  english_course constant uuid:='7116f5b9-5edf-4d36-8caa-e10f2f24a121';
  english_evidence constant uuid:='822da5c1-cae9-426c-bab1-a2ffda4ded19';
  unisq constant uuid:='551383f9-7732-4588-a843-dd2b97c13f6f';
  unisq_job constant uuid:='0fde342f-d1dc-40ec-9657-1326301fa471';
  fee_result jsonb;
  fee_receipt bigint;
  english_result jsonb;
  english_batch uuid;
  receipt bigint;
begin
  if not exists(select from security.d74_fee_proofs_v1(unisc,unisc_job,2027) p
    where p.evidence_id=fee_evidence and p.amount=30500 and p.reason='ROW_VERIFIED')
    or security.d74_fee_level_reason_v1(fee_course,30500)<>'OK'
    or security.d74_fee_level_reason_v1(fee_course,2)<>'FEE_OUTSIDE_LEVEL_BAND'
    or not exists(select from security.d74_fee_proofs_v1(unisq,unisq_job,2027)
      where evidence_id='08c06147-fdf2-437e-ba94-69a0858ffec9' and reason='OFFICIAL_COURSE_BINDING_MISSING') then
    raise exception 'D74 fee: exact-binding, annual unit or configured band failed: %, %',
      (select to_jsonb(p) from security.d74_fee_proofs_v1(unisc,unisc_job,2027) p where p.evidence_id=fee_evidence),
      (select to_jsonb(p) from security.d74_fee_proofs_v1(unisq,unisq_job,2027) p where p.evidence_id='08c06147-fdf2-437e-ba94-69a0858ffec9');
  end if;
  fee_result:=security.d74_fee_batch_v1(unisc,unisc_job,2027,40);
  if not exists(select from pipeline.d74_row_dispositions d where d.batch_id::text=fee_result->>'batch'
      and d.evidence_id=fee_evidence and d.proof_ok and d.reason='ADMITTED') then
    raise exception 'D74 fee: native admission and receipt failed: %, %',fee_result,
      (select to_jsonb(d) from pipeline.d74_row_dispositions d
        where d.batch_id::text=fee_result->>'batch' and d.evidence_id=fee_evidence);
  end if;
  select d.receipt_id into fee_receipt from pipeline.d74_row_dispositions d join pipeline.admin_control_events e on e.id=d.receipt_id
    join catalogue.course_fees f on f.id::text=e.detail->>'row_id' and f.course_id=fee_course
    where d.batch_id::text=fee_result->>'batch' and d.evidence_id=fee_evidence
      and e.detail->>'method'='row_verified' and e.detail#>>'{evidence,sha256}'=d.sha256
      and e.detail->>'quote'=d.quote and f.amount=30500 and f.basis='annual';
  if fee_receipt is null then
    raise exception 'D74 fee: the receipt, canonical value and retained quote do not match';
  end if;
  perform security.d74_validate_pending_v1((fee_result->>'batch')::uuid,1);
  if not exists(select from pipeline.pilot_write_outcomes where receipt_event_id=fee_receipt) then
    raise exception 'D74 fee: no actual write-check outcome was recorded';
  end if;
  if not exists(select from security.d74_english_proofs_v1(canberra,canberra_job,2027) p
    where p.evidence_id=english_evidence and p.overall=7 and p.minimum_band=7 and p.reason='FIELD_ALREADY_FILLED') then
    raise exception 'D74 IELTS: existing course reading must be retained';
  end if;
  -- In rollback, make the existing exact-link course a blank and use the same retained proof for its native binding.
  delete from catalogue.course_english_requirements where course_id=english_course;
  update pipeline.coverage_course_pages p set evidence_id=e.id,url=e.source_url
    from pipeline.evidence_artifacts e where p.course_id=english_course and e.id=english_evidence;
  english_result:=security.d74_english_batch_v1(canberra,canberra_job,2027,40);
  english_batch:=(english_result->>'batch')::uuid;
  select d.receipt_id into receipt from pipeline.d74_row_dispositions d
    join pipeline.admin_control_events e on e.id=d.receipt_id
      and e.detail->>'method'='row_verified' and e.detail#>>'{evidence,sha256}'=d.sha256 and e.detail->>'quote'=d.quote
    join catalogue.course_english_requirements r on r.id::text=e.detail->>'row_id' and r.course_id=d.course_id
      and r.overall_score=7 and r.component_scores='{"listening":7,"reading":7,"writing":7,"speaking":7}'
    where d.batch_id=english_batch and d.evidence_id=english_evidence and d.reason='ADMITTED';
  if receipt is null then
    raise exception 'D74 IELTS: native threshold admission or evidence receipt failed: %, %',english_result,
      (select result from pipeline.elr_det_pages where course_id=english_course and evidence_id=english_evidence
         and extractor='d74-row-verified-'||english_batch);
  end if;
  perform security.d74_validate_pending_v1(english_batch,1);
  if not exists(select from pipeline.pilot_write_outcomes where receipt_event_id=receipt) then
    raise exception 'D74 IELTS: no actual write-check outcome was recorded';
  end if;
  if not exists(select from jsonb_array_elements(security.d74_funnel_v1(2027)) r
      where r->>'provider_id'=canberra::text and r->>'field'='english'
        and (r->>'pages_stored')::integer>0 and (r->>'pages_read')::integer>0
        and (r->>'admitted')::integer=1 and r->'held_by_reason'?'OFFICIAL_COURSE_BINDING_MISSING')
    or has_function_privilege('authenticated','security.d74_fields_tick_v1()','execute') then
    raise exception 'D74: the signed funnel or internal-only scheduler contract did not hold';
  end if;
  raise exception 'CF-DBTEST-PASSED s1731 exact-source annual fees, four IELTS minima, D57 and signed funnel: % / %',fee_result,english_result;
end $test$;
