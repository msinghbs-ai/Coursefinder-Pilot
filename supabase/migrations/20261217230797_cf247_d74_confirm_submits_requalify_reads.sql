-- CF-247 D74-ConfirmSubmitsRequalifyReads (approved by COORD-S1, release 255 §3, under the Platform Admin's delegation of 26 Dec 2026 for general engine fixes; 493 §1: "build it after the second image").
-- Generic engine: no country, university, build, address or value.
--   When a reader build is confirmed, the setting versions qualified on the build it supersedes need their sample pages read again on the new build before their settings can carry forward.
--   Until now COORD-S1 submitted those re-reads by hand after each confirm (488 §1, 497 §2). security.reader_build_confirm_v1 now submits them itself, once, in the same call:
--   security.mapping_requalify_reads_v1 (the existing routine: stored copies only, no capture). It is called with the count of qualified and active versions as its limit
--   (its batch setting, 20, would leave most of a confirm's 60 to 70 due versions behind) and again while it stops on its own time setting and still submits, so every due
--   version is submitted in the one confirm. The answer and the log say whether every due version was reached (complete) and, if not, why (stopped): only then is a call by
--   hand still needed. A failure, a time limit or a cancel (query_canceled, which `when others` does not catch) is caught and never fails or undoes the confirmation.
--   Logged by name in pipeline.admin_control_events: build_confirm_requalify_submitted (complete), build_confirm_requalify_incomplete, build_confirm_requalify_failed.
--   Clearing the build (null) submits nothing. No scheduled job is switched on (release 83 stands). The carry-forward itself stays as it is.
-- Consumer API: untouched (G3). No table, job, schedule, setting or rule key. Nothing dropped or deleted. No temporary objects. Spend: none (re-reads of stored copies only).
-- Replaces: security.reader_build_confirm_v1, edited in place; every other line is the live definition. The by-hand re-read step after a confirm (488 §1) is needed only when the confirm answers complete false.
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
        v_rq jsonb; v_one jsonb; v_cap integer;  -- CF-247 D74-ConfirmSubmitsRequalifyReads
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 'D74-ConfirmSubmitsRequalifyReads: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$  return jsonb_build_object('confirmation', v_id, 'build', p_build, 'evidence', v_ev, 'confirmed_by', v_by);
$a$;
  b := $b$  -- CF-247 D74-ConfirmSubmitsRequalifyReads (COORD-S1 release 255 §3, 493 §1; S1-Acceptance 30 Dec 2026 14:15 §1): a confirmed build submits the sample
  -- re-reads of every setting version still due on the build it supersedes (security.mapping_requalify_reads_v1: stored copies only, no capture). The routine is
  -- called with the count of qualified and active versions as its limit, so its batch setting never cuts the list, and called again while it stops on its own time
  -- setting (mapping.requalify_run_seconds) and still submits. Each call is its own step: what one call submitted stays if a later one fails. The answer says
  -- whether every due version was reached (complete) and, when not, why (stopped). A failure, a time limit or a cancel (query_canceled) is caught, logged by name
  -- and never fails the confirmation; no scheduled job is switched on. Clearing the build (null) submits nothing.
  if p_build is not null then
    v_rq := jsonb_build_object('calls', 0, 'items', 0, 'jobs', 0, 'submissions', 0, 'complete', false);
    v_cap := greatest(1, (select count(*)::integer from pipeline.uni_adapter_mapping_versions m where m.state in ('qualified', 'active')));
    loop
      begin
        v_one := security.mapping_requalify_reads_v1(v_cap);
      exception
        when query_canceled then v_one := jsonb_build_object('failed', sqlstate, 'message', left(sqlerrm, 300));
        when others then v_one := jsonb_build_object('failed', sqlstate, 'message', left(sqlerrm, 300));
      end;
      if v_one ? 'failed' or v_one ? 'held' or v_one ? 'skipped' then v_rq := v_rq || jsonb_build_object('stopped', v_one); exit; end if;
      v_rq := v_rq || jsonb_build_object('calls', (v_rq->>'calls')::integer + 1, 'items', (v_rq->>'items')::integer + coalesce((v_one->>'items')::integer, 0),
                                         'jobs', (v_rq->>'jobs')::integer + coalesce((v_one->>'jobs')::integer, 0),
                                         'submissions', (v_rq->>'submissions')::integer + coalesce(jsonb_array_length(v_one->'submissions'), 0));
      if coalesce((v_one->>'stopped_for_time')::boolean, false) is not true then v_rq := v_rq || jsonb_build_object('complete', true); exit; end if;
      if coalesce(jsonb_array_length(v_one->'submissions'), 0) = 0 then v_rq := v_rq || jsonb_build_object('stopped', 'NO_PROGRESS_WITHIN_TIME'); exit; end if;
    end loop;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('reader', case when v_rq->'stopped' ? 'failed' then 'build_confirm_requalify_failed'
                           when (v_rq->>'complete')::boolean then 'build_confirm_requalify_submitted' else 'build_confirm_requalify_incomplete' end, v_id::text,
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
  if (select md5(prosrc) from pg_proc where oid = 'security.reader_build_confirm_v1(text,text)'::regprocedure) is distinct from 'cfb8e37946fb5324fe4a5c2367e6ebd2' then
    raise exception 'D74-ConfirmSubmitsRequalifyReads read-back: security.reader_build_confirm_v1 is not the definition of this change'; end if;
end $post$;
