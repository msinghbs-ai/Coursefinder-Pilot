-- CF-247 s1662 (S2-Dev-C, 6 Dec 2026; validator lane taken over from S2-Dev-B, COORD-20261205-169; C58, R4): a recheck run reads back like a batch.
--   security.pilot_write_validator_run_v1('recheck') (s1621) calls the validator with p_consumer false. A course-facing receipt that passes every
--   other check then returns deferred (consumer_readback_budget) and writes no outcome, but the run counted it as validated. So every recheck run
--   since recheck was first able to run (6 Dec 01:54, runs 160 to 162) validated 200 and wrote 0 outcomes, and was marked unreconciled. The same
--   200 newest invalid receipts are picked again each hour and never re-judged (the batch picks them up only when their outcome is an hour old).
--   (a) A recheck now calls the validator with the read-back allowed while validator.consumer_readbacks_per_run (the batch's budget) lasts, as
--       security.pilot_write_validate_batch_v1 does. A deferred answer is counted as deferred, not validated; a read-back spends the budget.
--   (b) The recheck result carries deferred, so the standing tick (s1642) stops only when a run has nothing validated and nothing deferred.
--   Reconciliation (R4) is unchanged: outcomes written by the run equal its receipts and cover validated plus errors.
--   pilot_write_validator_run_v1 is not part of the validator md5 (security.pilot_write_validator_md5_v1), so qualification 15 still counts.
--   Recover is unchanged and never runs from a job; validator.recovery_writes and validator.unattended_writes stay 0.
-- Replaces: security.pilot_write_validator_run_v1 as shipped by s1621 (md5 7571ceef75258a842878fa7bb2d7311b), in place by exact replacements, each
--           found once (same signature, owner and grants).
-- Retires: recheck runs that defer every course receipt and count it as validated.
-- No new table, column, job or setting. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.pilot_write_validator_run_v1(text,integer)'::regprocedure)) <> '7571ceef75258a842878fa7bb2d7311b' then
    raise exception 'CF247_S1662_PRECHECK: security.pilot_write_validator_run_v1 is not the s1621 definition';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1662_PRECHECK: a validator write switch is on';
  end if;
end
$pre$;

do $s1662$
declare d text; o text; n text;
begin
  d := pg_get_functiondef('security.pilot_write_validator_run_v1(text,integer)'::regprocedure);

  o := $o$  v_limit int; v_minutes int; r record; w jsonb; v_restored int := 0;$o$;
  n := $n$  v_limit int; v_minutes int; r record; w jsonb; v_restored int := 0;
  v_def int := 0; v_cons_left int := security.pipeline_num_v1('validator.consumer_readbacks_per_run', 40)::int;  -- s1662: the batch's read-back budget$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1662: declarations not found once'; end if;
  d := replace(d, o, n);

  o := $o$        w := case p_kind when 'recheck' then security.pilot_write_validate_v1(r.id, 0, false) else security.pilot_write_recover_v1(r.id) end;
        v_validated := v_validated + 1;
$o$;
  n := $n$        w := case p_kind when 'recheck' then security.pilot_write_validate_v1(r.id, 0, v_cons_left > 0) else security.pilot_write_recover_v1(r.id) end;
        -- s1662: a deferred answer wrote no outcome: it is deferred, not validated; a read-back spends the budget
        if coalesce((w->>'deferred')::boolean, false) then
          v_def := v_def + 1;
          continue;
        end if;
        if p_kind = 'recheck' and jsonb_typeof(w->'consumer') = 'object' then v_cons_left := v_cons_left - 1; end if;
        v_validated := v_validated + 1;
$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1662: recheck call not found once'; end if;
  d := replace(d, o, n);

  o := $o$    v := jsonb_build_object('validated', v_validated, 'errors', v_err, 'restored', v_restored, 'limit', v_limit);$o$;
  n := $n$    v := jsonb_build_object('validated', v_validated, 'deferred', v_def, 'errors', v_err, 'restored', v_restored, 'limit', v_limit);$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1662: result not found once'; end if;
  d := replace(d, o, n);
  execute d;
end
$s1662$;

revoke all on function security.pilot_write_validator_run_v1(text, integer) from public, anon, authenticated, service_role;

do $post$
begin
  if pg_get_functiondef('security.pilot_write_validator_run_v1(text,integer)'::regprocedure) not like '%v_cons_left > 0) else security.pilot_write_recover_v1(r.id) end;%' then
    raise exception 'CF247_S1662_POSTCHECK: recheck does not read back';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1662_POSTCHECK: a validator write switch is on';
  end if;
end
$post$;
