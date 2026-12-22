-- CF-247 s2108 Engine-ReaderGateMaintenance: Admit now writes an official link only when it is exactly the read evidence's stored address,
-- fragment included (COORD-S1 release 95 §2(e); S3-Build QA-9 21 Dec 06:10 on #2443).
--   * Defect (QA-9): s2105 compared the chosen address with the read evidence's address after dropping the fragment, so two routed addresses
--     (https://host/#/course/A and https://host/#/course/B) compared equal while the writer stores the full chosen address.
--   * Fix: the chosen address must equal the read evidence's stored address exactly, fragment included; otherwise the course is held
--     URL_NOT_THE_READ_EVIDENCE with nothing written, no receipt and no refresh (as s2105). No rule names a harmless anchor today, so none is
--     excepted. Live at 21 Dec 06:58 AEDT: 32 active bound pages choose an address that differs from their read evidence only by a fragment;
--     Admit now holds them until a read of the chosen address; their current values are not changed.
--   * The s2103 rolled-back test (release 95 §2(d)) now compares the university's complete run id set before and after a refusal, with a planted
--     closed run without request text as the control the set comparison must catch.
-- No row is changed by this migration. G3 untouched. Nothing dropped or deleted. No catalogue value in code. No job, schedule or spend.
-- Replaces: the fragment-free address comparison of s2105 in security.admit_now_links_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2108-admit-now-link-exact-address-contract.spec.mjs; rolled-back database tests supabase/tests/s2105_admit_now_link_read_evidence.sql and
--   supabase/tests/s2103_governed_stop_ended_runs.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2108 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2108 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.admit_now_links_v1(uuid,uuid[],uuid,uuid)'::regprocedure, 'bba9192a136b361ee01a9e4e29f5fc61',
  array[$oa$      -- CF-247 s2105 (release 93 §4): the address written is exactly the stored address of the evidence read (only a fragment is ignored)
      when not exists (select 1 from pipeline.evidence_artifacts e
                        where e.id = r.ev and regexp_replace(coalesce(e.source_url, ''), '#.*$', '') = regexp_replace(v_url, '#.*$', '')) then 'URL_NOT_THE_READ_EVIDENCE'$oa$],
  array[$na$      -- CF-247 s2105 (release 93 §4), s2108 (release 95 §2(e)): the address written is exactly the stored address of the evidence read,
      -- fragment included (routed addresses such as #/course/A and #/course/B are different pages)
      when not exists (select 1 from pipeline.evidence_artifacts e where e.id = r.ev and e.source_url = v_url) then 'URL_NOT_THE_READ_EVIDENCE'$na$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.admit_now_links_v1(uuid,uuid[],uuid,uuid)'::regprocedure);
begin
  if strpos(d, 'where e.id = r.ev and e.source_url = v_url) then ''URL_NOT_THE_READ_EVIDENCE''') = 0 then
    raise exception 's2108 read-back: the link writer does not compare the full address'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2108 read-back: build drift is not empty'; end if;
end $rb$;
