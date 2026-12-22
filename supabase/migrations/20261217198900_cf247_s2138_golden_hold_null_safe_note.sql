-- CF-247 s2138 Engine-ReaderGateMaintenance: a held fees specimen refuses a roll-over that clears a fee's note to NULL; the held-specimen exemption
-- is null-safe as a whole (S3-Build QA HOLD on merged #2473 at fd1e4a34, 22 Dec 2026 01:24:33; MARATHON-PLAN §4 queue).
--   * Fault (live definition read 22 Dec 2026 02:40 AEDT, security.mdg_write_fence_trg_v1 from s2136): with a non-empty old note and new.notes
--     NULL, `new.notes is not distinct from old.notes` is false and `new.notes = <the roll-over note>` is NULL, so the note test is NULL; the
--     enclosing `if g.held and not (<exemption>)` is then NULL and the write passes the held specimen without GOLDEN_PAGE_HOLD.
--   * Fix: the roll-over note comparison is coalesced to false, and the exemption is tested with `is not true`, so any NULL inside it refuses.
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the NULL-passing note comparison and exemption test of s2136
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2138-golden-hold-null-safe-note-contract.spec.mjs; rolled-back database test supabase/tests/s2129_golden_hold_first_fill.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2138 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2138 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.mdg_write_fence_trg_v1()'::regprocedure, 'b06ff74fa1b6b87ef0c7ffa5802d264d',
  array[
$oa$    if g.held and not (v_governed and tg_table_name = 'course_fees' and ($oa$,
$ob$                  or new.notes = coalesce(old.notes || ' | ', '') || 'superseded by the ' || security.d74_reporting_year_v1()
                                 || ' fee of the same course, type and audience (s1764) ' || to_char(now() at time zone 'Australia/Melbourne', 'YYYY-MM-DD'))$ob$,
$oc$f.fee_year > old.fee_year)))) then
      raise exception 'GOLDEN_PAGE_HOLD$oc$],
  array[
$na$    -- CF-247 s2138 (QA HOLD #2473 01:24:33): the exemption must be explicitly true; any NULL inside it refuses
    if g.held and (v_governed and tg_table_name = 'course_fees' and ($na$,
$nb$                  or coalesce(new.notes = coalesce(old.notes || ' | ', '') || 'superseded by the ' || security.d74_reporting_year_v1()
                                 || ' fee of the same course, type and audience (s1764) ' || to_char(now() at time zone 'Australia/Melbourne', 'YYYY-MM-DD'), false))$nb$,
$nc$f.fee_year > old.fee_year)))) is not true then
      raise exception 'GOLDEN_PAGE_HOLD$nc$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.mdg_write_fence_trg_v1()'::regprocedure);
begin
  if strpos(d, 'if g.held and not (v_governed') > 0 or strpos(d, 'f.fee_year > old.fee_year)))) is not true then') = 0 then
    raise exception 's2138 read-back: the held-specimen exemption can still pass on NULL'; end if;
  if strpos(d, 'or coalesce(new.notes = coalesce(old.notes || '' | '', '''')') = 0 then
    raise exception 's2138 read-back: the roll-over note comparison is not null-safe'; end if;
end $rb$;
