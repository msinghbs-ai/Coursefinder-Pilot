-- CF-247 s2131 Engine-ReaderGateMaintenance: a consumer read-back taken before the publisher acknowledged is not a wrong write
-- (COORD-S1 release 117 item 3 and its 21:47 addition, release 118 §3; MARATHON-PLAN-22-23-DEC §4 item 3; S3-FieldConfig ANU 21:06; Western Sydney
-- Admit now 59852608).
--   * Fault (live read 21 Dec 2026 23:30 AEDT):
--       - security.mdg_cycle_admit_v1 judges the consumer read-back before it asks whether the publisher acknowledged the cycle's revisions, so a
--         cycle whose publish answered busy_queued (acknowledged 0) and whose read-back therefore saw nothing yet is held HELD:WRONG_WRITE, a
--         terminal hold: nothing re-checks it (security.mdg_cycle_revision_recheck_v1, mdg_cycle_step_v1 and the reader-silent-sweep re-check
--         only HELD:REVISION_UNACKNOWLEDGED). Western Sydney cycle 867b9837 (4 intake rows) has been held so since 19:46, its run admitting at
--         stage 6 (69 attempts) and its on-demand unit in read, although both consumers now show all four dates;
--       - security.workflow_stage_v1 answers a held cycle with 'wait' unless it is held for no read result or an incomplete receipt, so a run
--         whose cycle is held for any other reason waits for ever and its on-demand unit never settles.
--   * Fix:
--       - security.mdg_cycle_revision_pending_v1(report): a held cycle waits on its publisher when it is held HELD:REVISION_UNACKNOWLEDGED, or
--         HELD:WRONG_WRITE with fewer acknowledged courses than published ones (a read-back taken before the acknowledgement);
--       - the admit: a read-back miss while any revision is unacknowledged is held HELD:REVISION_UNACKNOWLEDGED, with c23.readback_pending;
--         HELD:WRONG_WRITE stays for a miss once every revision is acknowledged (or nothing was published);
--       - the re-check accepts every cycle the predicate names; once every course is acknowledged and a read-back was pending or missed, it takes
--         the cycle's consumer read-back again (security.mdg_cycle_c23_readback_v1): all showing → admitted (readback_not_showing 0); any not
--         showing → HELD:WRONG_WRITE after the acknowledgement (terminal, as before). The 24-hour bound is unchanged;
--       - mdg_cycle_step_v1 and the reader-silent-sweep re-check every cycle the predicate names (they named only REVISION_UNACKNOWLEDGED);
--       - the run's admit stage: a held cycle the predicate names is re-checked on each tick (wait; held when the re-check ends failed or
--         wrong_write); a cycle held HELD:WRONG_WRITE after the acknowledgement ends the stage held with that reason, so the run and its on-demand
--         request settle held instead of waiting for ever. Every other held reason is unchanged.
-- No value is written by this migration. No manual state edit: Western Sydney's cycle is re-checked by the existing sweep and run tick. G3 untouched.
-- Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the read-back judged before the publisher's acknowledgement; a run waiting for ever on a cycle held for a wrong write
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2131-readback-after-acknowledgement-contract.spec.mjs; rolled-back database test supabase/tests/s2131_readback_after_acknowledgement.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2131 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2131 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- the predicate: a held cycle that waits on its publisher
create or replace function security.mdg_cycle_revision_pending_v1(p_report jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $function$
  select coalesce(p_report->>'stop', '') like 'HELD:REVISION_UNACKNOWLEDGED%'
      or (coalesce(p_report->>'stop', '') like 'HELD:WRONG_WRITE%'
          and coalesce(p_report #>> '{c23,revisions,acknowledged}', '') ~ '^[0-9]+$'
          and coalesce(p_report #>> '{c23,revisions,courses}', '') ~ '^[0-9]+$'
          and (p_report #>> '{c23,revisions,acknowledged}')::int < (p_report #>> '{c23,revisions,courses}')::int)
$function$;
revoke all on function security.mdg_cycle_revision_pending_v1(jsonb) from public, anon, authenticated;
comment on function security.mdg_cycle_revision_pending_v1(jsonb) is
  'CF-247 s2131: true when a held cycle waits on its publisher: HELD:REVISION_UNACKNOWLEDGED, or HELD:WRONG_WRITE judged before every revision was acknowledged.';

-- the admit: a read-back miss before the acknowledgement is a revision wait, not a wrong write
select pg_temp.cf_edit_def('security.mdg_cycle_admit_v1(uuid)'::regprocedure, '7056ae5f2bc0acdac5e6800d785efeba',
  array[
$oa$  v_stop := case when v_wrong > 0 then 'HELD:WRONG_WRITE (an admitted value the consumers do not show)'$oa$,
$ob$                              'refused_keys', v_refkeys, 'passed', v_stop is null);$ob$],
  array[
$na$  -- CF-247 s2131 (release 117 item 3): a read-back taken before the publisher acknowledged is a revision wait; the re-check reads back again
  v_stop := case when v_wrong > 0 and v_puba >= v_pubc then 'HELD:WRONG_WRITE (an admitted value the consumers do not show)'$na$,
$nb$                              'refused_keys', v_refkeys, 'passed', v_stop is null, 'readback_pending', (v_wrong > 0 and v_puba < v_pubc));$nb$]);

-- the re-check: every cycle waiting on its publisher; the read-back is taken again once every course is acknowledged
select pg_temp.cf_edit_def('security.mdg_cycle_revision_recheck_v1(uuid)'::regprocedure, 'a95ab467e5ffe121a6a24fad8a127561',
  array[
$oc$declare cy pipeline.mdg_cycles%rowtype; v_revs bigint[];$oc$,
$od$  if cy.id is null or cy.state <> 'held' or coalesce(cy.report->>'stop', '') not like 'HELD:REVISION_UNACKNOWLEDGED%' then$od$,
$oe$  if v_ack >= v_tot then
    update pipeline.mdg_cycles set state = 'admitted',$oe$,
$of$    return jsonb_build_object('cycle', p_cycle, 'recheck', 'acknowledged', 'courses', v_tot, 'acknowledged', v_ack);$of$],
  array[
$nc$declare v_nshow int := 0; v_rb boolean := false;  -- CF-247 s2131
        cy pipeline.mdg_cycles%rowtype; v_revs bigint[];$nc$,
$nd$  if cy.id is null or cy.state <> 'held' or not security.mdg_cycle_revision_pending_v1(cy.report) then  -- CF-247 s2131$nd$,
$ne$  -- CF-247 s2131 (release 117 item 3): a read-back that missed (or was pending) before the acknowledgement is taken again now
  if v_ack >= v_tot and (cy.report #>> '{c23,readback_pending}' = 'true'
                         or coalesce(cy.report #>> '{c23,readback_not_showing}', '') ~ '^[1-9][0-9]*$') then
    select count(*) into v_nshow from security.mdg_cycle_c23_readback_v1(p_cycle) b where b.read_back like 'not_showing%';
    if v_nshow > 0 then
      update pipeline.mdg_cycles
         set report = report || jsonb_build_object('stop', 'HELD:WRONG_WRITE (an admitted value the consumers do not show after the publisher acknowledged)',
                        'readback_not_showing', v_nshow,
                        'c23', coalesce(report->'c23', '{}'::jsonb)
                          || jsonb_build_object('revisions', jsonb_build_object('courses', v_tot, 'acknowledged', v_ack), 'passed', false,
                                                'readback_not_showing', v_nshow, 'readback_pending', false, 'readback_rechecked_at', now(),
                                                'republished', coalesce(report->'c23'->'republished', '[]'::jsonb) || v_republished))
       where id = p_cycle;
      return jsonb_build_object('cycle', p_cycle, 'recheck', 'wrong_write', 'courses', v_tot, 'acknowledged', v_ack, 'not_showing', v_nshow);
    end if;
    v_rb := true;
  end if;
  if v_ack >= v_tot then
    update pipeline.mdg_cycles set state = 'admitted',$ne$,
$nf$    if v_rb then  -- CF-247 s2131: the read-back taken again showed every admitted value
      update pipeline.mdg_cycles
         set report = report || jsonb_build_object('readback_not_showing', 0,
                        'c23', coalesce(report->'c23', '{}'::jsonb) || jsonb_build_object('readback_not_showing', 0, 'readback_pending', false, 'readback_rechecked_at', now()))
       where id = p_cycle;
    end if;
    return jsonb_build_object('cycle', p_cycle, 'recheck', 'acknowledged', 'courses', v_tot, 'acknowledged', v_ack, 'readback_rechecked', v_rb);$nf$]);

-- the step and the sweep re-check every cycle waiting on its publisher
select pg_temp.cf_edit_def('security.mdg_cycle_step_v1(uuid)'::regprocedure, '7868419c2ae038cdd8fd6ff508e962c3',
  array[
$og$  if cy.state = 'held' and coalesce(cy.report->>'stop', '') like 'HELD:REVISION_UNACKNOWLEDGED%' then  -- s1619 (C46)$og$],
  array[
$ng$  if cy.state = 'held' and security.mdg_cycle_revision_pending_v1(cy.report) then  -- s1619 (C46); CF-247 s2131$ng$]);

select pg_temp.cf_edit_def('security.reader_job_silent_sweep_v1()'::regprocedure, '1bec084465bc3a4a7d36ea0fdc3b9cda',
  array[
$oh$  for r in select y.id from pipeline.mdg_cycles y where y.state = 'held' and coalesce(y.report->>'stop', '') like 'HELD:REVISION_UNACKNOWLEDGED%' order by y.admitted_at loop$oh$],
  array[
$nh$  for r in select y.id from pipeline.mdg_cycles y where y.state = 'held' and security.mdg_cycle_revision_pending_v1(y.report) order by y.admitted_at loop  -- CF-247 s2131$nh$]);

-- the run's admit stage: re-check a cycle waiting on its publisher; a wrong write after the acknowledgement ends the stage held
select pg_temp.cf_edit_def('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure, 'dd9d96a65c155a37c3dc57b3855a0a77',
  array[
$oi$      else return jsonb_build_object('status', 'wait', 'reason', 'cycle ' || coalesce(v_state, 'missing')); end if;$oi$],
  array[
$ni$      -- CF-247 s2131 (release 117 item 3): a cycle waiting on its publisher is re-checked each tick (the read-back is taken again once every
      -- revision is acknowledged); a wrong write found after the acknowledgement ends the stage held, so the run and its request settle
      elsif v_state = 'held' and security.mdg_cycle_revision_pending_v1((select y.report from pipeline.mdg_cycles y where y.id = v_cycle)) then
        a := security.mdg_cycle_revision_recheck_v1(v_cycle);
        if a->>'recheck' in ('failed', 'wrong_write') then
          return jsonb_build_object('status', 'held', 'reason', (select y.report->>'stop' from pipeline.mdg_cycles y where y.id = v_cycle), 'detail', a);
        end if;
        return jsonb_build_object('status', 'wait', 'reason', 'revision re-check', 'detail', a);
      elsif v_state = 'held' and (select y.report->>'stop' from pipeline.mdg_cycles y where y.id = v_cycle) like 'HELD:WRONG_WRITE%' then
        return jsonb_build_object('status', 'held', 'reason', (select y.report->>'stop' from pipeline.mdg_cycles y where y.id = v_cycle),
                                  'detail', (select y.report->'c23' from pipeline.mdg_cycles y where y.id = v_cycle));
      else return jsonb_build_object('status', 'wait', 'reason', 'cycle ' || coalesce(v_state, 'missing')); end if;$ni$]);

-- read-back
do $rb$
declare a text := pg_get_functiondef('security.mdg_cycle_admit_v1(uuid)'::regprocedure);
        r text := pg_get_functiondef('security.mdg_cycle_revision_recheck_v1(uuid)'::regprocedure);
        w text := pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure);
begin
  if strpos(a, 'when v_wrong > 0 and v_puba >= v_pubc then ''HELD:WRONG_WRITE') = 0 or strpos(a, '''readback_pending'', (v_wrong > 0 and v_puba < v_pubc)') = 0 then
    raise exception 's2131 read-back: the admit still judges the read-back before the acknowledgement'; end if;
  if strpos(r, 'not security.mdg_cycle_revision_pending_v1(cy.report)') = 0 or strpos(r, 'security.mdg_cycle_c23_readback_v1(p_cycle)') = 0 then
    raise exception 's2131 read-back: the re-check does not take the read-back again'; end if;
  if strpos(pg_get_functiondef('security.mdg_cycle_step_v1(uuid)'::regprocedure), 'security.mdg_cycle_revision_pending_v1(cy.report)') = 0
     or strpos(pg_get_functiondef('security.reader_job_silent_sweep_v1()'::regprocedure), 'security.mdg_cycle_revision_pending_v1(y.report)') = 0 then
    raise exception 's2131 read-back: the step or the sweep does not re-check a pre-acknowledgement wrong write'; end if;
  if strpos(w, 'elsif v_state = ''held'' and security.mdg_cycle_revision_pending_v1(') = 0 then
    raise exception 's2131 read-back: the run''s admit stage does not re-check a cycle waiting on its publisher'; end if;
  if not security.mdg_cycle_revision_pending_v1('{"stop":"HELD:WRONG_WRITE (x)","c23":{"revisions":{"courses":2,"acknowledged":0}}}'::jsonb)
     or security.mdg_cycle_revision_pending_v1('{"stop":"HELD:WRONG_WRITE (x)","c23":{"revisions":{"courses":2,"acknowledged":2}}}'::jsonb) then
    raise exception 's2131 read-back: the predicate does not tell a pre-acknowledgement read-back from a wrong write'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2131 read-back: build drift is not empty'; end if;
end $rb$;
