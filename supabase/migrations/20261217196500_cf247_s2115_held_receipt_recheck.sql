-- CF-247 s2115 Engine-ReaderGateMaintenance: a cycle held only for an incomplete receipt is re-checked, within a bounded wait (COORD-S1 release 99 §3).
--   * Defect (admission-blocking, generic; seen on cycle 741bb1b3, fees and intakes, build c769bd8e2940): security.mdg_cycle_admit_v1 holds a cycle
--     HELD:INCOMPLETE_RECEIPT when one of its jobs has no complete receipt yet, and returns at once for any state but 'reading'. The workflow's admit
--     stage (security.workflow_stage_v1) answers 'wait' for a held cycle that is not HELD:NO_READ_RESULT, so the cycle is never checked again when the
--     receipt completes: its workflow run waits at the admit stage, its on-demand request stays running in phase read, and
--     security.mdg_held_cycle_close_v1 never closes it (it closes only cycles whose run has ended).
--   * Fix:
--       - mdg_cycle_admit_v1 records when a cycle was first held for an incomplete receipt (report.receipt_held_at). Called again for such a cycle, it
--         runs the existing C23 receipt check again (report.receipt_rechecks counts the re-checks) and, when every job's receipt is now complete,
--         admits through the normal path, unchanged. Past mdg.held_cycle_close_hours from the hold it answers recheck = wait_expired and leaves the
--         cycle held with its reason. A hold recorded before this change has no time: its wait starts at its first re-check.
--       - workflow_stage_v1's admit stage re-checks such a cycle each tick (wait, reason "receipt re-check"); when the wait has expired the stage is
--         held with the cycle's reason, so the run ends held, its on-demand request closes and the cycle is closed by mdg_held_cycle_close_v1.
--     A cycle held for any other reason is unchanged. Nothing is admitted by hand; nothing is written by this migration but the two definitions and
--     the setting's used_by line.
-- G3 untouched. Nothing dropped or deleted. No catalogue value in code. The wait is the existing setting mdg.held_cycle_close_hours (G2).
-- Replaces: the admit stage's endless wait on a cycle held for an incomplete receipt
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2115-held-receipt-recheck-contract.spec.mjs; rolled-back database test supabase/tests/s2115_held_receipt_recheck.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2115 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2115 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.mdg_cycle_admit_v1(uuid)'::regprocedure, 'f3fa8e7d37b089f26008a6551f864bb1',
  array[
$oa$  if cy.state <> 'reading' then return jsonb_build_object('cycle', p_cycle, 'state', cy.state, 'note', 'already admitted'); end if;$oa$,
$ob$report = report || jsonb_build_object('c23', jsonb_build_object('receipts', v_rc, 'passed', false),$ob$],
  array[
$na$  -- CF-247 s2115 (release 99 §3): a cycle held only for an incomplete receipt is checked again when called again, within mdg.held_cycle_close_hours
  -- of its hold; past that wait it stays held with its reason (its run then ends held and mdg_held_cycle_close_v1 closes it)
  if cy.state = 'held' and cy.admitted_at is null and coalesce(cy.report->>'stop', '') like 'HELD:INCOMPLETE_RECEIPT%' then
    if pg_input_is_valid(cy.report->>'receipt_held_at', 'timestamp with time zone')
       and (cy.report->>'receipt_held_at')::timestamptz
           < now() - make_interval(secs => (greatest(security.pipeline_num_v1('mdg.held_cycle_close_hours', 1), 1) * 3600)::int) then
      return jsonb_build_object('cycle', p_cycle, 'state', 'held', 'stop', cy.report->>'stop', 'recheck', 'wait_expired',
                                'held_at', cy.report->>'receipt_held_at');
    end if;
    -- a hold recorded before s2115 carries no time: its wait starts at this first re-check
    cy.report := coalesce(cy.report, '{}'::jsonb) || jsonb_build_object('receipt_held_at', coalesce(cy.report->>'receipt_held_at', now()::text),
                   'receipt_rechecks', coalesce((cy.report->>'receipt_rechecks')::int, 0) + 1);
    update pipeline.mdg_cycles set report = cy.report where id = p_cycle;
  elsif cy.state <> 'reading' then return jsonb_build_object('cycle', p_cycle, 'state', cy.state, 'note', 'already admitted'); end if;$na$,
$nb$report = report || jsonb_build_object('receipt_held_at', coalesce(cy.report->>'receipt_held_at', now()::text),  -- s2115: when the wait starts
                                                 'c23', jsonb_build_object('receipts', v_rc, 'passed', false),$nb$]);

select pg_temp.cf_edit_def('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure, '5e02db62748dc766731fdc950f46880e',
  array[
$ow$      else return jsonb_build_object('status', 'wait', 'reason', 'cycle ' || coalesce(v_state, 'missing')); end if;$ow$],
  array[
$nw$      -- CF-247 s2115 (release 99 §3): a cycle held only for an incomplete receipt is checked again each tick within its bounded wait and then admitted
      -- through the normal path; once the wait has ended the stage is held with the cycle's reason, so the run and its on-demand request end held
      elsif v_state = 'held' and (select y.report->>'stop' from pipeline.mdg_cycles y where y.id = v_cycle) like 'HELD:INCOMPLETE_RECEIPT%' then
        a := security.mdg_cycle_admit_v1(v_cycle);
        if a->>'recheck' = 'wait_expired' then
          return jsonb_build_object('status', 'held', 'reason', (a->>'stop') || ' (receipt wait ended)', 'detail', a);
        end if;
        return jsonb_build_object('status', 'wait', 'reason', 'receipt re-check', 'detail', a);
      else return jsonb_build_object('status', 'wait', 'reason', 'cycle ' || coalesce(v_state, 'missing')); end if;$nw$]);

update pipeline.platform_toolset_settings
   set used_by = used_by || '; security.mdg_cycle_admit_v1 and security.workflow_stage_v1 admit: the wait for an incomplete receipt (s2115)'
 where toolset_key = 'pipeline' and key = 'mdg.held_cycle_close_hours' and strpos(coalesce(used_by, ''), 's2115') = 0;

-- read-back
do $rb$
declare a text := pg_get_functiondef('security.mdg_cycle_admit_v1(uuid)'::regprocedure);
        w text := pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure);
begin
  if strpos(a, '''wait_expired''') = 0 or strpos(a, '''receipt_held_at''') = 0 or strpos(a, '''receipt_rechecks''') = 0 then
    raise exception 's2115 read-back: the cycle admit does not re-check a held receipt'; end if;
  if strpos(w, '''receipt re-check''') = 0 or strpos(w, '(receipt wait ended)') = 0 then
    raise exception 's2115 read-back: the admit stage does not re-check a held receipt'; end if;
  if has_function_privilege('authenticated', 'security.mdg_cycle_admit_v1(uuid)', 'execute') then
    raise exception 's2115 read-back: the cycle admit is open to signed-in users'; end if;
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'mdg.held_cycle_close_hours' and strpos(used_by, 's2115') > 0) then
    raise exception 's2115 read-back: the wait setting does not name its new users'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2115 read-back: build drift is not empty'; end if;
end $rb$;
