do $test$
declare
  cohort constant bigint[]:=array[98936,98937,98938,98940,98941,98959,98960,98995,99012,99025,99048,99050,99065];
  qualification integer;
  before_md5 text:=security.pilot_write_validator_md5_v1();
  answer jsonb;
  checked_run bigint;
begin
  select q.id into strict qualification from pipeline.pilot_write_validator_qualifications q
    where q.verdict='pass' and q.validator_md5=before_md5 order by q.id desc limit 1;
  if (select count(*) from pipeline.pilot_write_outcomes_latest_v1 o
    where o.receipt_event_id=any(cohort) and o.state='cannot_validate' and o.reason='consumer_not_showing')<>13 then
    raise exception 's1742: live fixture no longer has all 13 pending Deakin outcomes';
  end if;
  answer:=security.pilot_write_validator_run_v1('recheck',200);
  checked_run:=(answer->>'run')::bigint;
  if answer->>'state' is distinct from 'done' or answer->'reconciled' is distinct from 'true'::jsonb
    or not exists(select from pipeline.pilot_write_validator_runs r where r.id=checked_run
      and r.qualification_id=qualification and r.validator_md5=before_md5) then
    raise exception 's1742: the qualified recheck did not reconcile %',answer;
  end if;
  if (select count(*) from pipeline.pilot_write_outcomes_latest_v1 o
    where o.receipt_event_id=any(cohort) and o.state='valid' and o.reason='matches' and o.run_id=checked_run
      and o.checks->>'refresh'='acknowledged' and o.consumer->>'website'='showing' and o.consumer->>'zoho'='showing')<>13 then
    raise exception 's1742: the recheck did not freshly validate all 13 exact consumer receipts %',answer;
  end if;
  answer:=security.pilot_write_validator_run_v1('recheck',200);
  checked_run:=(answer->>'run')::bigint;
  if exists(select from pipeline.pilot_write_outcomes o where o.receipt_event_id=any(cohort) and o.run_id=checked_run) then
    raise exception 's1742: resumed receipts ran again without a new qualifying acknowledgement';
  end if;
  if security.pilot_write_validator_md5_v1() is distinct from before_md5
    or security.pipeline_num_v1('validator.recovery_writes',0)<>0
    or security.pipeline_num_v1('validator.unattended_writes',0)<>0 then
    raise exception 's1742: the selector changed qualification or a write switch';
  end if;
  raise exception 'CF-DBTEST-PASSED s1742 thirteen exact Deakin receipts valid on both consumers through the qualified reconciled recheck without repeats';
end $test$;
