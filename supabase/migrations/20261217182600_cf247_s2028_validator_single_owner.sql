-- CF-247 s2028 Validator contention (Engine-ReaderGateMaintenance: bounded continuation and validator contention; PC-V743-AU53-17 #3626 ranking item 3)
-- The D74 read-back validated receipts while the validator batch run validated the same receipts; 9 UNE receipts ended in a deadlock
-- (40P01, validator_error) and no later read-back took them again. The D74 read-back now takes the existing validator run lock (the
-- batch run's own key) for its transaction, so the two never validate at the same time (whichever starts second waits for its next tick),
-- and a receipt left with validator_error is taken again by the read-back up to the existing retry limit. The qualified validator
-- functions are not changed (validator md5 unchanged). No limit, schedule or value change.
-- Replaces: nothing
-- Retires: nothing
do $g$
declare d text; md text;
  a_old constant text := $o$  for receipt in
    select d.receipt_id from pipeline.d74_row_dispositions d$o$;
  a_new constant text := $o$  -- CF-247 s2028: one validator at a time (the validator run's own lock key); the other waits for its next tick
  if not pg_try_advisory_xact_lock(hashtext('cf247_s1621_validator_run')) then  -- fixed: the validator run lock key
    return jsonb_build_object('batch',p_batch,'state','awaiting_readback','reason','VALIDATOR_RUN_IN_PROGRESS');
  end if;
  for receipt in
    select d.receipt_id from pipeline.d74_row_dispositions d$o$;
  b_old constant text := $o$      and (o.state is null or o.state='cannot_validate' and o.reason in ('consumer_not_showing','refresh_not_acknowledged')$o$;
  b_new constant text := $o$      and (o.state is null
        or o.state='cannot_validate' and o.reason='validator_error'  /* CF-247 s2028: a validator error (deadlock) is taken again, up to the retry limit */
           and (select count(*) from pipeline.pilot_write_outcomes v3 where v3.receipt_event_id=d.receipt_id) < security.pipeline_num_v1('readback.consumer_retry_max', 6)::integer
        or o.state='cannot_validate' and o.reason in ('consumer_not_showing','refresh_not_acknowledged')$o$;
begin
  d := pg_get_functiondef('security.d74_validate_pending_v1(uuid,integer)'::regprocedure);
  md := md5(d);
  if position('CF-247 s2028' in d) = 0 then
    if md <> '7c88e61885159a2380c22726e9699bf8' then raise exception 's2028: read-back is not the expected version (%)', md; end if;
    if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 or (length(d) - length(replace(d, b_old, ''))) / length(b_old) <> 1 then raise exception 's2028: anchors'; end if;
    d := replace(replace(d, a_old, a_new), b_old, b_new);
    execute d;
  end if;
end $g$;

do $rb$
declare v text := security.pilot_write_validator_md5_v1();
begin
  if position('CF-247 s2028' in pg_get_functiondef('security.d74_validate_pending_v1(uuid,integer)'::regprocedure)) = 0 then raise exception 's2028 read-back'; end if;
  if v is distinct from (select q.validator_md5 from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1) then
    raise exception 's2028 read-back: the validator qualification no longer matches'; end if;
end $rb$;
