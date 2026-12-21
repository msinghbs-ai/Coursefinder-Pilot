-- CF-247 s2141 Engine-EvidenceRefresh: a none view binds from a read under a version that carries the switched-on version's own full digest, such
-- as the tested draft a qualify saved under a new number (COORD-S1 release 122 §1 to §4, P0; UNSW 106117F, 22 Dec 2026 02:20 to 02:34 AEDT).
--   * Fault (live definition read 22 Dec 2026 03:55 AEDT, security.course_page_bind_copy_v1 as left by s2137): for a none view the selected copy's
--     newest signed read must come from a job that sent the switched-on version itself, compared by version number. A qualify
--     (uni_adapter_mapping_qualify_v2) saves the tested draft under a new number: UNSW draft v31 was read (job 9673d017), qualified and saved as
--     v32 with the same mapping (both digests 9fcbd4c4, read live), and v32 switched on. The read's manifest names v31, so the gate refused
--     no_read_under_declared_view; a fresh submission under v32 is a reuse (the same input hash), so no v32 read can ever be made.
--   * Fix: the read also counts when its manifest's mapping digest (already checked against the stored version it names) equals the switched-on
--     version's own full digest. A read under a version whose page view or any other key differs is still refused (the s2128 rule: none binds
--     only from a read under the switched-on version's own digest), and every other check of the gate is unchanged.
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the none-view version-number comparison of the bind gate (s2128)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2141-none-read-saved-copy-contract.spec.mjs; rolled-back database test supabase/tests/s2128_bind_copy_none_marker.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2141 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2141 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure, 'b04b45ae88503b697f5f44c4be7d73ce',
  array[
$oa$                      and (mv.version = v_ver
$oa$],
  array[
$na$                      and (mv.version = v_ver
                           -- CF-247 s2141 (release 122): or the read's version carries the switched-on version's own full digest (a qualify's saved copy)
                           or v_mp ->> 'mapping_sha256' = (select encode(sha256(convert_to(av.mapping::text, 'UTF8')), 'hex')
                                                             from pipeline.uni_adapter_mapping_versions av
                                                            where av.provider_id = c.provider_id and av.version = v_ver)
$na$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure);
begin
  if strpos(d, 'or v_mp ->> ''mapping_sha256'' = (select encode(sha256(convert_to(av.mapping::text, ''UTF8'')), ''hex'')') = 0 then
    raise exception 's2141 read-back: a none read under the switched-on version''s own digest is still refused by number'; end if;
  if strpos(d, 'v_why := ''identity_not_on_read''') = 0 or strpos(d, 'v_why := ''no_read_under_declared_view''') = 0 then
    raise exception 's2141 read-back: a gate check is missing'; end if;
end $rb$;
