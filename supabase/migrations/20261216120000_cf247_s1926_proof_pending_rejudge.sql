-- CF-247 s1926: job-fields left at PROOF_CHECKPOINT_PENDING are judged again, oldest first, on their own schedule.
-- Under the Platform Admin's approvals of 11 Dec 2026 23:06/23:07 (COORD-S1 23:07 brief, item 2: parallel proof and judgement), as COORD-S1 asked on
-- 12 Dec 07:05 ("the D74 writers re-judge, first and oldest first, any PROOF_CHECKPOINT_PENDING job-field whose proof checkpoint is now complete; a
-- pending job-field whose claims are all done or superseded on an older key gets a fresh claim on its current key at once"). Generic engine work.
--
-- Measured 07:19 AEDT 12 Dec: 186 job-fields judged busy PROOF_CHECKPOINT_PENDING (English 83, fees 57, intakes 46); 78 of them have a complete proof
-- checkpoint and were never judged again; about 70 have no open claim on their current key. Cause: the D74 pick (d74_field_candidates_v1,
-- d74_intake_candidates_v1) takes, per university and field, the newest unsettled job and puts universities with a recent attempt at the back, so a
-- pending job waits behind every newer job of its university; and the batch call is what re-claims on the current key.
-- Change: security.proof_pending_rejudge_tick_v1() (rollup target proof-pending-rejudge, lane B): the pending job-fields of the reporting year, those
-- whose proof is now complete first, then oldest judged first; each through the same steps as the D74 ticks (security.d74_job_batches_v1, the
-- completion record, security.d74_job_judged_v1 with the job's inputs key; the validator's qualification and the engine's pause checked first). A job
-- whose proof is complete is judged; one that is not re-claims on its current key in the same call (security.d74_proof_claim_v1, unchanged).
-- Its name does not start with d74_, so the D74 build key (security.d74_build_key_v1, every security.d74_% function) does not move and no job is judged
-- again because of this release. The batch functions' own locks keep it from judging a university at the same time as a D74 tick.
-- Replaces: pending job-fields waiting for the D74 pick to come back to them
-- Retires: nothing
-- G1: rollup target proof-pending-rejudge, catalogued. G2: settings below. G3: no consumer object. Nothing dropped or deleted.

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'proof_pending.jobs_per_run', 'Pending proofs: job-fields judged again a run',
        'How many job-fields left at PROOF_CHECKPOINT_PENDING are judged again in one run (proof complete first, then oldest first).',
        'number', to_jsonb(4), 1, 200, 'job-fields', 'D74', 'security.proof_pending_rejudge_tick_v1', 3960, 'CF-247 s1926 (COORD-S1 12 Dec 07:05)'),
       ('pipeline', 'proof_pending.run_seconds', 'Pending proofs: seconds a run',
        'A run of the pending-proof judge starts no new job-field after this many seconds.',
        'number', to_jsonb(20), 5, 110, 'seconds', 'D74', 'security.proof_pending_rejudge_tick_v1', 3961, 'CF-247 s1926 (COORD-S1 12 Dec 07:05)')
on conflict do nothing;

create or replace function security.proof_pending_rejudge_tick_v1()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s1926: judge again the job-fields left at PROOF_CHECKPOINT_PENDING (proof complete first, then oldest first), through the D74 ticks' own steps
declare
  v_year integer := security.d74_reporting_year_v1();
  v_started timestamptz := clock_timestamp();
  v_cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('proof_pending.run_seconds', 20)::integer);
  v_build text;
  v_hash text;
  w record;
  v_res jsonb;
  v_out jsonb := '[]'::jsonb;
  v_ready integer := 0;
begin
  if not pg_try_advisory_xact_lock(hashtext('proof-pending-rejudge')) then return jsonb_build_object('busy', true); end if;
  select q.validator_md5 into v_hash from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1;
  if v_hash is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('status', 'held', 'reason', 'VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  v_build := security.d74_build_key_v1();
  for w in
    select o.*, security.d74_proof_ready_v1(o.provider_id, o.job_id, o.field, v_year) ready
      from (select j.provider_id, j.job_id, j.field, j.last_judged_at
              from pipeline.d74_job_judgements j
             where j.reporting_year = v_year and j.outcome = 'busy' and j.reason = 'PROOF_CHECKPOINT_PENDING'
               and j.field in ('fees', 'english', 'intakes')
               and security.engine_pick_ok_v1(j.provider_id)
             -- a claim finished after the last judgement (its proof has most likely completed) first, then the oldest
             order by exists (select 1 from pipeline.d74_proof_claims k
                                where (k.job_id, k.field, k.reporting_year) = (j.job_id, j.field, j.reporting_year)
                                  and k.state = 'done' and k.finished_at > j.last_judged_at) desc,
                      j.last_judged_at, j.provider_id, j.job_id
             limit 4 * greatest(1, security.pipeline_num_v1('proof_pending.jobs_per_run', 4)::integer)) o  -- fixed: four runs' worth are looked at
     order by 5 desc, o.last_judged_at, o.provider_id, o.job_id
     limit greatest(1, security.pipeline_num_v1('proof_pending.jobs_per_run', 4)::integer)
  loop
    exit when clock_timestamp() >= v_cutoff;
    v_res := security.d74_job_batches_v1(w.provider_id, w.job_id, w.field, v_year,
               case w.field when 'intakes' then security.pipeline_num_v1('d74.intake_rows_per_batch', 40)::integer
                            else security.pipeline_num_v1('d74.field_rows_per_batch', 40)::integer end, v_cutoff);
    if v_res->>'reason' in ('NO_STRUCTURED_FEE_ROWS', 'NO_STRUCTURED_IELTS_ROWS') then
      insert into pipeline.d74_field_job_completion(provider_id, job_id, field, reporting_year) values (w.provider_id, w.job_id, w.field, v_year) on conflict do nothing;
    elsif v_res->>'reason' = 'NO_STRUCTURED_INTAKE_ROWS' then
      insert into pipeline.d74_intake_job_completion(provider_id, job_id, reporting_year) values (w.provider_id, w.job_id, v_year) on conflict do nothing;
    end if;
    perform security.d74_job_judged_v1(w.provider_id, w.job_id, w.field, v_year, v_res, security.d74_job_inputs_key_v1(w.provider_id, w.field, v_year, v_build));
    if w.ready then v_ready := v_ready + 1; end if;
    v_out := v_out || jsonb_build_array(v_res || jsonb_build_object('provider_id', w.provider_id, 'job_id', w.job_id, 'field', w.field, 'was_ready', w.ready));
  end loop;
  perform security.d74_write_run_record_v1('proof-pending-rejudge', v_started, v_out);
  return jsonb_build_object('judged', jsonb_array_length(v_out), 'ready', v_ready, 'admissions', v_out);
end
$function$;
revoke all on function security.proof_pending_rejudge_tick_v1() from public, anon, authenticated;

insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)
values ('proof-pending-rejudge', null, 'select security.proof_pending_rejudge_tick_v1()', md5('select security.proof_pending_rejudge_tick_v1()'), '1-59/2 * * * *', 'B', 5, true, 'live',
        30000, interval '30 minutes',
        'CF-247 s1926 (23:07 approval item 2; COORD-S1 12 Dec 07:05): job-fields left at PROOF_CHECKPOINT_PENDING are judged again, proof complete first, then oldest first.')
on conflict (target_code) do nothing;
insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('proof-pending-rejudge', 'Platform upkeep', 34, 'Pending proofs: judge again the job-fields whose proof has finished',
        'Every 2 minutes: the D74 job-fields left waiting on their page proofs are judged again, those whose proof is complete first and then the oldest; one whose proof is not complete asks for its proof on its current inputs in the same call.',
        6, true, null)
on conflict (jobname) do nothing;
