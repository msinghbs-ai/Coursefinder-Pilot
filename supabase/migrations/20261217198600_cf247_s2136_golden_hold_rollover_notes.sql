-- CF-247 s2136 Engine-ReaderGateMaintenance: a held fees specimen lets through only the writer's own previous-year roll-over note, and the lane
-- route ondemand-run accepts golden_recheck (S3-Build QA HOLDs on merged #2467 at 5599ea0f, 21 Dec 2026 23:17:50; COORD-S1 queue 23:48, order 3).
--   * Fault (live definition read 22 Dec 2026 00:50 AEDT, security.mdg_write_fence_trg_v1 from s2129): while a fees specimen is held, the
--     previous-year roll-over exemption (a governed active -> superseded update with a later active fee of the same type and audience) compared
--     both rows without `notes`, so the same update could rewrite `notes` to anything.
--   * Fix: the exemption holds only when `notes` is unchanged, or is exactly the note security.course_previous_year_supersede_v1 writes:
--     the previous note, " | ", then "superseded by the <reporting year> fee of the same course, type and audience (s1764) <date in Melbourne>".
--   The other two HOLDs are in the same change outside this file: the rolled-back test's roll-over proof can no longer skip (a year-before row the
--   fee-year gate does not keep active fails setup), and supabase/functions/ondemand-run accepts action golden_recheck with its own payload
--   (universities and module only).
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: a held-specimen roll-over that could rewrite a fee's notes
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2136-golden-hold-followup-contract.spec.mjs; rolled-back database test supabase/tests/s2129_golden_hold_first_fill.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2136 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2136 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.mdg_write_fence_trg_v1()'::regprocedure, '732a980f2a4ef6ce51565726b41b1ae5',
  array[
$oa$             and (to_jsonb(new) - array['status', 'updated_at', 'notes']) = (to_jsonb(old) - array['status', 'updated_at', 'notes'])$oa$],
  array[
$na$             and (to_jsonb(new) - array['status', 'updated_at', 'notes']) = (to_jsonb(old) - array['status', 'updated_at', 'notes'])
             -- CF-247 s2136 (QA HOLD #2467 23:17): notes unchanged, or exactly the roll-over's own note (security.course_previous_year_supersede_v1)
             and (new.notes is not distinct from old.notes
                  or new.notes = coalesce(old.notes || ' | ', '') || 'superseded by the ' || security.d74_reporting_year_v1()
                                 || ' fee of the same course, type and audience (s1764) ' || to_char(now() at time zone 'Australia/Melbourne', 'YYYY-MM-DD'))$na$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.mdg_write_fence_trg_v1()'::regprocedure);
        w text := pg_get_functiondef('security.course_previous_year_supersede_v1(uuid[])'::regprocedure);
begin
  if strpos(d, 'and (new.notes is not distinct from old.notes') = 0 then raise exception 's2136 read-back: a held roll-over can still rewrite notes'; end if;
  -- the note the fence allows is the note the roll-over writes
  if strpos(w, 'notes = coalesce(f.notes || '' | '', '''') || ''superseded by the '' || v_year || '' fee of the same course, type and audience (s1764) '' || to_char(now() at time zone ''Australia/Melbourne'', ''YYYY-MM-DD'')') = 0
     or strpos(w, 'v_year integer := security.d74_reporting_year_v1();') = 0 then
    raise exception 's2136 read-back: the roll-over writes another note than the fence allows'; end if;
end $rb$;
