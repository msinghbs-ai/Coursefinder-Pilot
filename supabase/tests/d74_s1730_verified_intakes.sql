do $test$
declare
  provider uuid:='0e1532b8-de30-4761-87fe-460684608633';
  job uuid:='26f90126-d3b0-405c-aaff-244a021acac2';
  counts jsonb;
  applied jsonb;
  qualification jsonb;
  receipt_count integer;
  fee_dispriority_ranks jsonb;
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
  select count(*) into receipt_count from pipeline.d74_row_dispriority_ranks d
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
  select min(d.receipt_id) into invalid_sample from pipeline.d74_row_dispriority_ranks d where d.batch_id=canberra_batch;
  perform security.d74_validate_pending_v1(canberra_batch,3);
  if not exists(select from pipeline.pilot_write_outcomes o where o.receipt_event_id=invalid_sample) then
    raise exception 'DEVC D74: the batch recovery did not invoke the actual D57 checker'; end if;
  insert into pipeline.pilot_write_outcomes(receipt_event_id,state,reason,area,action,validator_version)
    values(invalid_sample,'invalid','DEVC D74 cutoff fixture','intakes','pilot_write_v1','DEVC fixture');
  applied:=security.d74_batch_readback_v1(canberra_batch);
  if applied->>'state' is distinct from 'stopped' or applied->>'invalid' is distinct from '1' then
    raise exception 'DEVC D74: the receipt-driven field gate stayed open over two per cent: %',applied; end if;
  if not exists(select from pipeline.rollup_targets t where t.target_code='d74-verified-intakes'
      and t.enabled and t.mode='live' and md5(t.call_sql)=t.call_md5)
    or (select count(*) from pipeline.d74_intake_priority)<>19
    or (select priority_rank from pipeline.d74_intake_priority where provider_id='de6d32b0-f91b-4dd0-a3da-a542f1aba5f2')<>1
    or has_function_privilege('authenticated','security.d74_intakes_tick_v1()','execute') then
    raise exception 'D74: the rollout target or prioritised intake scope is incorrect';
  end if;
  raise exception 'CF-DBTEST-PASSED s1730 D74 intake proofs, native write and the validator stop: %',counts;
end $test$;
