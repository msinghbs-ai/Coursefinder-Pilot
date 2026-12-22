-- CF-247 s2105 Engine-ReaderGateMaintenance: Admit now writes an official link only when it is the exact stored address of the evidence it read
-- (COORD-S1 release 93 §4; S3-UniAdmit receipt 437908; S3-Build QA-8 05:14 link provenance).
--   * Defect: security.admit_now_links_v1 chose the address to write as the bound page's candidates.final_url, else its bound url, and checked
--     only that an evidence id existed. When the final address (or a fallback) differed from the page that was read, the writer wrote another
--     page (a generic subject page) with the read page's evidence id in its receipt. The link normaliser folds path case and drops fragments,
--     so it cannot prove identity on its own.
--   * Fix: before every other step, including the unchanged branch, the chosen address must equal the stored address of the evidence that was
--     read for that course (exact, case-sensitive; only a fragment is ignored). Otherwise the course is held URL_NOT_THE_READ_EVIDENCE: nothing
--     is written, no receipt, no refresh. The value then waits for a fresh read of the right page; no hand edit.
-- Generic: no university, address or course value in code. G3 untouched. Nothing dropped or deleted. No job, schedule or spend.
-- Replaces: the evidence-id-only check of the Admit now link writer
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2105-admit-now-link-read-evidence-contract.spec.mjs; rolled-back database test supabase/tests/s2105_admit_now_link_read_evidence.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2105 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2105 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.admit_now_links_v1(uuid,uuid[],uuid,uuid)'::regprocedure, '94c3bf6f8c8e48bcfc7a6d7e98dc5577',
  array[$o1$      when v_url is null or v_url !~* '^https?://' then 'BOUND_URL_NOT_WEB'$o1$],
  array[$n1$      when v_url is null or v_url !~* '^https?://' then 'BOUND_URL_NOT_WEB'
      -- CF-247 s2105 (release 93 §4): the address written is exactly the stored address of the evidence read (only a fragment is ignored)
      when not exists (select 1 from pipeline.evidence_artifacts e
                        where e.id = r.ev and regexp_replace(coalesce(e.source_url, ''), '#.*$', '') = regexp_replace(v_url, '#.*$', '')) then 'URL_NOT_THE_READ_EVIDENCE'$n1$]);

-- read-back
do $rb$
begin
  if strpos(pg_get_functiondef('security.admit_now_links_v1(uuid,uuid[],uuid,uuid)'::regprocedure), 'URL_NOT_THE_READ_EVIDENCE') = 0 then
    raise exception 's2105 read-back: the link writer does not check the read evidence address'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2105 read-back: build drift is not empty'; end if;
end $rb$;
