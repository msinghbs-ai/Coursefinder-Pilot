-- CF-247 D74-ConfirmSubmitsRequalifyReads (approved by COORD-S1, release 255 §3, under the Platform Admin's delegation of 26 Dec 2026 for general engine fixes; 493 §1: "build it after the second image").
-- Generic engine: no country, university, build, address or value.
--   When a reader build is confirmed, the setting versions qualified on the build it supersedes need their sample pages read again on the new build before their settings can carry forward.
--   Until now COORD-S1 submitted those re-reads by hand after each confirm (488 §1, 497 §2). security.reader_build_confirm_v1 now submits them itself, once, in the same call:
--   security.mapping_requalify_reads_v1() (the existing routine: stored copies only, no capture, its own batch and time settings). A failure to submit is caught, logged by name
--   (pipeline.admin_control_events, action build_confirm_requalify_failed) and never fails the confirmation; a submission is logged too (build_confirm_requalify_submitted).
--   Clearing the build (null) submits nothing. No scheduled job is switched on (release 83 stands). The carry-forward itself stays as it is.
-- Consumer API: untouched (G3). No table, job, schedule, setting or rule key. Nothing dropped or deleted. No temporary objects. Spend: none (re-reads of stored copies only).
-- Replaces: security.reader_build_confirm_v1, edited in place; every other line is the live definition. The by-hand re-read step after a confirm (488 §1) is no longer needed.
-- Retires: nothing
-- Guards: tests/uat/cf-247-d74-confirm-submits-requalify-reads-contract.spec.mjs; rolled-back database test supabase/tests/d74_confirm_submits_requalify_reads.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.reader_build_confirm_v1(text,text)'::regprocedure) is distinct from '790d92b9995655c89b5fa3787eb85677' then
    raise exception 'D74-ConfirmSubmitsRequalifyReads pre-flight: security.reader_build_confirm_v1 is not the definition this change edits'; end if;
  if to_regprocedure('security.mapping_requalify_reads_v1(integer)') is null then
    raise exception 'D74-ConfirmSubmitsRequalifyReads pre-flight: security.mapping_requalify_reads_v1(integer) is missing'; end if;
end $pre$;

do $edit$
declare d text; a text; b text;
begin
  d := pg_get_functiondef('security.reader_build_confirm_v1(text,text)'::regprocedure);
  a := $a$declare v_ev jsonb; v_id bigint; v_by text;
$a$;
  b := $b$declare v_ev jsonb; v_id bigint; v_by text;
        v_rq jsonb;  -- CF-247 D74-ConfirmSubmitsRequalifyReads
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 'D74-ConfirmSubmitsRequalifyReads: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$  return jsonb_build_object('confirmation', v_id, 'build', p_build, 'evidence', v_ev, 'confirmed_by', v_by);
$a$;
  b := $b$  -- CF-247 D74-ConfirmSubmitsRequalifyReads (COORD-S1 release 255 §3, 493 §1): a confirmed build submits, once, the sample re-reads of the setting versions
  -- still bound to the build it supersedes (security.mapping_requalify_reads_v1: stored copies only, no capture). A failure to submit is logged by name and
  -- never fails the confirmation; no scheduled job is switched on. Clearing the build (null) submits nothing.
  if p_build is not null then
    begin
      v_rq := security.mapping_requalify_reads_v1(null);
    exception when others then
      v_rq := jsonb_build_object('failed', sqlstate, 'message', left(sqlerrm, 300));
    end;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('reader', case when v_rq ? 'failed' then 'build_confirm_requalify_failed' else 'build_confirm_requalify_submitted' end, v_id::text,
            jsonb_build_object('build', p_build, 'confirmation', v_id, 'requalify', v_rq, 'decision', 'COORD-S1 release 255 §3: D74-ConfirmSubmitsRequalifyReads'), auth.uid());
  end if;
  return jsonb_build_object('confirmation', v_id, 'build', p_build, 'evidence', v_ev, 'confirmed_by', v_by, 'requalify', v_rq);
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 'D74-ConfirmSubmitsRequalifyReads: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.reader_build_confirm_v1(text,text)'::regprocedure) is distinct from '1225507338fc83d247658046c28077be' then
    raise exception 'D74-ConfirmSubmitsRequalifyReads read-back: security.reader_build_confirm_v1 is not the definition of this change'; end if;
end $post$;
