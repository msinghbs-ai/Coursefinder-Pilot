CREATE OR REPLACE FUNCTION security.d74_proof_account_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_due timestamptz; v_iso bigint; v_n int := 0; v_parked int := 0; c record;
  v_after int := greatest(1, security.pipeline_num_v1('d74.proof_park_after_timeouts', 3)::int);
begin
  -- the due minute of the latest prove run the scheduler started (committed before the run): a claim offered before it and not marked seen by
  -- that run's normal end was cut off with it; a claim already attempted is proved alone, so only it is counted then
  select t.last_due_at into v_due from pipeline.rollup_targets t where t.target_code = 'd74-proof-chunks' and t.enabled and t.mode = 'live';
  if v_due is null then return jsonb_build_object('timeouts', 0, 'parked', 0); end if;
  select k.id into v_iso from pipeline.d74_proof_claims k where k.state = 'claimed' and k.attempts > 0 order by k.attempts desc, k.id limit 1;
  update pipeline.d74_proof_claims k set attempts = k.attempts + 1, last_attempt_at = v_due
   where k.state = 'claimed' and k.claimed_at < v_due and coalesce(k.seen_at, '-infinity'::timestamptz) < v_due
     and coalesce(k.last_attempt_at, '-infinity'::timestamptz) < v_due and (v_iso is null or k.id = v_iso);
  get diagnostics v_n = row_count;
  if v_n > 0 then
    insert into pipeline.d74_proof_runs(kind, timeouts, detail) values ('timeout', v_n, jsonb_build_object('prove_run_due', v_due, 'isolated_claim', v_iso));
  end if;
  for c in select distinct on (k.job_id, k.field, k.reporting_year, k.inputs_key) k.* from pipeline.d74_proof_claims k
            where k.state = 'claimed' and k.attempts >= v_after order by k.job_id, k.field, k.reporting_year, k.inputs_key, k.attempts desc loop
    insert into pipeline.d74_proof_parks(job_id, field, reporting_year, inputs_key, provider_id, claim_id, attempts)
    values (c.job_id, c.field, c.reporting_year, c.inputs_key, c.provider_id, c.id, c.attempts) on conflict do nothing;
    update pipeline.d74_proof_claims set state = 'parked', finished_at = now()
     where (job_id, field, reporting_year, inputs_key) = (c.job_id, c.field, c.reporting_year, c.inputs_key) and state = 'claimed';
    insert into pipeline.d74_proof_runs(kind, parked, detail)
    values ('park', 1, jsonb_build_object('job_id', c.job_id, 'field', c.field, 'provider_id', c.provider_id, 'claim_id', c.id, 'attempts', c.attempts, 'reason', 'PROOF_TIMEOUT_PARKED'));
    perform security.platform_alerts_add_v1(null, 'd74_proof_parked:' || c.field, 'raised', 'warning',
      '[StudySearch] D74 proof parked (PROOF_TIMEOUT_PARKED)',
      'A ' || c.field || ' proof chunk of reader job ' || c.job_id || ' was cut off ' || c.attempts || ' times; the job is parked until its inputs change and the queue has moved on. See pipeline.d74_proof_parks and pipeline.d74_proof_runs.',
      'd74-proof-parked:' || c.job_id || ':' || c.field || ':' || c.reporting_year);
    v_parked := v_parked + 1;
  end loop;
  return jsonb_build_object('timeouts', v_n, 'parked', v_parked);
end $function$
