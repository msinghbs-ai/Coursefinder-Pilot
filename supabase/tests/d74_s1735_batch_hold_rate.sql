do $test$
declare
  canberra_batch constant uuid:='d1620e04-451c-474c-9173-3defb990bcee';
  receipt constant bigint:=112047;
  gap bigint;
  parked jsonb;
  cohort jsonb;
  field_id text;
begin
  select field into strict field_id from pipeline.d74_field_batches b where b.id=canberra_batch and b.state='done';
  if field_id<>'intakes' or not exists(select from pipeline.d74_row_dispositions d where d.batch_id=canberra_batch
    and d.receipt_id=receipt) then raise exception 'D-6: the known course cohort is missing'; end if;
  if security.d74_batch_must_stop_v1(50,1) or not security.d74_batch_must_stop_v1(50,2) then
    raise exception 'D-6: the hold must use a strict over-two-per-cent threshold'; end if;

  insert into pipeline.pilot_write_outcomes(receipt_event_id,state,reason,area,action,validator_version)
  values(receipt,'invalid','D-6 batch fixture','intakes','pilot_write_v1','D-6 fixture');
  parked:=security.d74_batch_readback_v1(canberra_batch);
  select g.id into strict gap from pipeline.gap_register g join pipeline.brain_gap_progress p on p.gap_id=g.id
    where g.source_key='d74-hold-rate:'||canberra_batch and p.class_key='hold_rate' and p.state='queued';
  cohort:=security.d74_hold_cohort_read_v1(gap);
  if parked->>'state'<>'stopped' or cohort->>'batch_id' is distinct from canberra_batch::text
    or cohort->>'invalid'<>'1' or cohort#>>'{held,0,receipt_id}' is distinct from receipt::text
    or cohort#>>'{held,0,reason}' is distinct from 'D-6 batch fixture'
    or nullif(cohort#>>'{held,0,sha256}','') is null or nullif(cohort#>>'{held,0,quote}','') is null then
    raise exception 'D-6: the stopped batch did not produce the exact receipt cohort: %, %',parked,cohort;
  end if;
  perform security.d74_batch_readback_v1(canberra_batch);
  if (select count(*) from pipeline.gap_register g where g.source_key='d74-hold-rate:'||canberra_batch)<>1
    or (select count(*) from pipeline.d74_field_batches b where b.state='stopped' and b.id=canberra_batch)<>1
    or has_function_privilege('authenticated','security.d74_hold_cohort_read_v1(bigint)','execute') then
    raise exception 'D-6: the scope, deduplication or execution permissions changed';
  end if;
  raise exception 'CF-DBTEST-PASSED s1735 single stopped Canberra batch, exact D68 gap and per-receipt evidence: %',cohort;
end $test$;
