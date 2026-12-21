-- CF-247 s2143 Engine-EvidenceRefresh: the exact-copy bind recovers a course whose coverage row is mismatch on an older copy (COORD-S1 release 116
-- §5(b), restated in release 122 §5; UNSW 110672M on copy ea66fa91, event 442900, 22 Dec 2026 02:31 AEDT).
--   * Fault (live definition after s2141, security.course_page_bind_copy_v1): the gate answers not_bound unless the course's coverage row is
--     status bound, so a course whose row is mismatch (an older copy at its address did not prove it) can never take a newer copy of the same
--     address that does, and no preparatory step exists that does not bind another copy first (9,064 mismatch rows, read live 03:05).
--   * Fix: a mismatch row with an address is accepted like a bound one; every other check of the gate is unchanged (the copy at the row's own
--     address or declared query, open, owned, stored; the declared view; the newest signed read on the intended build under the switched-on
--     version's digest; own code or exact identity, never another course's code; the international view; locks, blocks, Layer 4). A bind of
--     a mismatch row sets it bound, and its event keeps the old status.
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the bound-only row check of the bind gate
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2143-bind-recovers-mismatch-row-contract.spec.mjs; rolled-back database test supabase/tests/s2141_bind_copy_saved_copy.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2143 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2143 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure, '3a40dad5bcd398bf1711e1a4fe950425',
  array[
$oa$    if g.course_id is null or g.status <> 'bound' or nullif(btrim(g.url), '') is null then v_why := 'not_bound'; exit; end if;$oa$,
$ob$  update pipeline.coverage_course_pages set evidence_id = e.id, identity_basis = v_basis, read_status = 'read', read_at = now()
   where course_id = c.id;$ob$,
$oc$                             'old', jsonb_build_object('evidence_id', g.evidence_id, 'identity_basis', g.identity_basis, 'read_status', g.read_status, 'read_at', g.read_at),$oc$],
  array[
$na$    -- CF-247 s2143 (release 116 §5(b)): a mismatch row (an older copy did not prove the course) is recovered by the same checks as a bound one
    if g.course_id is null or g.status not in ('bound', 'mismatch') or nullif(btrim(g.url), '') is null then v_why := 'not_bound'; exit; end if;$na$,
$nb$  update pipeline.coverage_course_pages set evidence_id = e.id, identity_basis = v_basis, read_status = 'read', read_at = now(), status = 'bound'
   where course_id = c.id;$nb$,
$nc$                             'old', jsonb_build_object('evidence_id', g.evidence_id, 'identity_basis', g.identity_basis, 'read_status', g.read_status, 'read_at', g.read_at,
                                                       'status', g.status),$nc$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure);
begin
  if strpos(d, 'g.status not in (''bound'', ''mismatch'')') = 0 or strpos(d, 'read_at = now(), status = ''bound''') = 0 then
    raise exception 's2143 read-back: a mismatch row is still refused, or is not set bound'; end if;
  if strpos(d, 'v_why := ''other_code''') = 0 or strpos(d, 'v_why := ''identity_not_on_read''') = 0 or strpos(d, 'v_why := ''no_read_under_declared_view''') = 0 then
    raise exception 's2143 read-back: a gate check is missing'; end if;
end $rb$;
