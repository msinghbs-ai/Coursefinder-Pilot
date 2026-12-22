-- CF-247 s2077 Engine-RunFailsOnAllMissingReceipts (Platform Admin approval by name, 20 Dec 2026 about 12:25 AEDT: "Approve", for "a small generic
-- fix named Engine-RunFailsOnAllMissingReceipts, so a run whose reads all fail shows as failed rather than done"; COORD-S1 releases 63 and 66).
--   * security.mdg_cycle_admit_v1 (guarded edit): once every job of a cycle has a complete receipt, a cycle in which no item came back with an ok
--     result (every item recorded missing, failed or refused), or which has cohort keys but no job, is held with stop HELD:NO_READ_RESULT and its
--     C23 verdict is passed = false. Nothing is admitted from it. Before, such a cycle passed C23 and was admitted with nothing in.
--   * security.workflow_stage_v1 (guarded edit): the admit stage answers held (with the cycle's stop as its reason) for a cycle held as
--     HELD:NO_READ_RESULT, so the run closes failed through the existing held path (security.workflow_close_held_v1), instead of waiting.
-- Generic: no catalogue value. G3 untouched. No setting changed. Nothing dropped or deleted. Spend: none.
-- Replaces: admission of a cycle whose reads returned no result as passed
-- Retires: nothing
-- Guards: md5 pre-checks; each edit point found exactly once. Spec: tests/uat/cf-247-s2077-engine-run-fails-on-all-missing-receipts-contract.spec.mjs.
-- Rolled-back proof: supabase/tests/s2077_engine_run_fails_on_all_missing_receipts.sql.

set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2077 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2077 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.mdg_cycle_admit_v1(uuid)'::regprocedure, '2fbf13c9ef2743f5f9afb511749af873',
  array[
$o1$    return jsonb_build_object('cycle', p_cycle, 'state', 'held', 'stop', 'HELD:INCOMPLETE_RECEIPT', 'receipts', v_rc);
  end if;$o1$
  ],
  array[
$n1$    return jsonb_build_object('cycle', p_cycle, 'state', 'held', 'stop', 'HELD:INCOMPLETE_RECEIPT', 'receipts', v_rc);
  end if;
  -- CF-247 s2077 Engine-RunFailsOnAllMissingReceipts: complete receipts with no ok result (every item missing, failed or refused), or cohort keys
  -- with no job, are a failed read: the cycle is held and C23 does not pass; nothing is admitted from it
  select count(*) into v_keys from pipeline.mdg_burst_cohort c
   where c.burst_id in ((cy.bursts->'fees'->>'burst_id')::uuid, (cy.bursts->'intakes'->>'burst_id')::uuid);
  if coalesce((v_rc->>'results_ok')::int, 0) = 0 and (coalesce((v_rc->>'items')::int, 0) > 0 or v_keys > 0) then
    v_stop := 'HELD:NO_READ_RESULT (' || coalesce((v_rc->>'items')::int, 0) || ' item(s) read, 0 with a result: '
              || coalesce((v_rc->>'recorded_missing')::int, 0) || ' missing, ' || coalesce((v_rc->>'results_failed')::int, 0) || ' failed, '
              || coalesce((v_rc->>'recorded_refused')::int, 0) || ' refused; ' || v_keys || ' cohort key(s); nothing admitted)';
    v_c23 := jsonb_build_object('receipts', v_rc, 'source_outcomes', jsonb_build_object('keys', v_keys), 'refused_keys', v_refkeys,
                                'passed', false, 'failed', 'NO_READ_RESULT');
    update pipeline.mdg_cycles set state = 'held', report = report || jsonb_build_object('c23', v_c23, 'stop', v_stop) where id = p_cycle;
    return jsonb_build_object('cycle', p_cycle, 'state', 'held', 'stop', 'HELD:NO_READ_RESULT', 'receipts', v_rc, 'c23', v_c23);
  end if;$n1$
  ]);

select pg_temp.cf_edit_def('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure, '18ab9ae4ae692582d9dd18e584611efe',
  array[
$o1$      elsif v_state = 'ended' then return jsonb_build_object('status', 'done', 'detail', (select y.report from pipeline.mdg_cycles y where y.id = v_cycle));$o1$
  ],
  array[
$n1$      elsif v_state = 'ended' then return jsonb_build_object('status', 'done', 'detail', (select y.report from pipeline.mdg_cycles y where y.id = v_cycle));
      -- CF-247 s2077 Engine-RunFailsOnAllMissingReceipts: a cycle whose reads returned no result is a failed run, not a wait and never done
      elsif v_state = 'held' and (select y.report->>'stop' from pipeline.mdg_cycles y where y.id = v_cycle) like 'HELD:NO_READ_RESULT%' then
        return jsonb_build_object('status', 'held', 'reason', (select y.report->>'stop' from pipeline.mdg_cycles y where y.id = v_cycle),
                                  'detail', (select y.report->'c23' from pipeline.mdg_cycles y where y.id = v_cycle));$n1$
  ]);
