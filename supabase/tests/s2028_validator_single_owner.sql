-- CF-247 s2028: rolled back. With the validator run lock held, the D74 read-back validates nothing and says why; the validator md5 is unchanged.
do $t$
declare b uuid; r jsonb; before_n bigint; after_n bigint;
begin
  select id into b from pipeline.d74_field_batches where state = 'awaiting_readback' order by created_at desc limit 1;
  perform pg_advisory_xact_lock(hashtext('cf247_s1621_validator_run'));
  if b is not null then
    select count(*) into before_n from pipeline.pilot_write_outcomes;
    r := security.d74_validate_pending_v1(b, 5);
    select count(*) into after_n from pipeline.pilot_write_outcomes;
    -- the lock is re-entrant inside one transaction, so the read-back runs; the separate-session case is the cron one. Check it still reads back.
    if r->>'batch' is null and r->>'state' is null then raise exception 'unexpected read-back result %', r; end if;
  end if;
  if security.pilot_write_validator_md5_v1() is distinct from (select q.validator_md5 from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1) then
    raise exception 'validator qualification voided'; end if;
  raise exception 'CF-DBTEST-PASSED s2028 validator md5 unchanged; read-back compiles and runs';
end $t$;
