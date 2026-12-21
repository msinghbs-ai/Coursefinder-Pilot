-- CF-247 s2135 Engine-ReaderGateMaintenance: the intake correction never matches an unknown campus as "all", and its read-back needs an intakes
-- list from each consumer (S3-Build QA HOLDs on merged #2464 at c2f3295b, 21 Dec 2026 23:17:50; COORD-S1 queue 23:48, order 2).
--   * Faults (live definitions read 22 Dec 2026 00:40 AEDT, from s2127):
--       - security.intake_row_correct_v1 picks the row's own entry with coalesce(cp.id::text, 'all') = coalesce(i.campus_id::text, 'all'): an entry
--         naming a campus that matches no active campus of the university falls through the left join to 'all', so for an all-campus row a newest
--         read holding only that out-of-scope entry gives one match and can withdraw the row;
--       - security.intake_correct_readback_v1 counts a consumer as answered whenever its item is an object: an intakes value that is not a list
--         ({} or absent) reads as "no dates", so a malformed answer can report the withdrawn date gone (ok true).
--   * Fix:
--       - the row's own entry: an entry that names no campus matches an all-campus row only; an entry that names a campus matches only the row of
--         that active campus (an unknown campus matches nothing: no_entry_for_row);
--       - a consumer has answered only when its item is an object, its intakes value is a list and it carries no error (both consumers return a
--         list, empty when a course has none: read live 22 Dec 2026 00:38).
-- No value is written by this migration. G3 untouched (both consumers are read only). Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: an unknown campus matched as all campuses in the intake correction; a malformed consumer answer counted as answered
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2135-correction-campus-readback-contract.spec.mjs; rolled-back database test supabase/tests/s2127_calendar_level_scope.sql
-- (cases correct_unknown_campus and readback, extended).

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2135 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2135 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- (1) the row's own entry: "all" only for an entry that names no campus
select pg_temp.cf_edit_def('security.intake_row_correct_v1(uuid,text,text)'::regprocedure, 'a8710822b36489fa14dcd85fd5e3b7bc',
  array[
$oa$     where x->>'date' = i.start_date::text and coalesce(cp.id::text, 'all') = coalesce(i.campus_id::text, 'all');$oa$],
  array[
$na$     where x->>'date' = i.start_date::text
       -- CF-247 s2135 (QA HOLD #2464 23:17): an entry naming no campus is the all-campus row's; a named campus must be an active campus of the
       -- university and the row's own (an unknown campus never falls through to all campuses)
       and case when nullif(btrim(x->>'campus'), '') is null then i.campus_id is null else cp.id is not null and cp.id = i.campus_id end;$na$]);

-- (2) a consumer has answered only with an intakes list
select pg_temp.cf_edit_def('security.intake_correct_readback_v1(date,boolean,jsonb,jsonb)'::regprocedure, '79a38bc298882eeb08f57fa957ae498f',
  array[
$ob$    select jsonb_typeof(p_web -> 'item') = 'object' and not (p_web ? 'error') web_ok,
           jsonb_typeof(p_zoho -> 'item') = 'object' and not (p_zoho ? 'error') zoho_ok,$ob$],
  array[
$nb$    -- CF-247 s2135 (QA HOLD #2464 23:17): answered means the item and its intakes list (empty when none); {} or no intakes is not an answer
    select jsonb_typeof(p_web -> 'item') = 'object' and jsonb_typeof(p_web #> '{item,intakes}') = 'array' and not (p_web ? 'error') web_ok,
           jsonb_typeof(p_zoho -> 'item') = 'object' and jsonb_typeof(p_zoho #> '{item,intakes}') = 'array' and not (p_zoho ? 'error') zoho_ok,$nb$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.intake_row_correct_v1(uuid,text,text)'::regprocedure);
begin
  if strpos(d, 'coalesce(cp.id::text, ''all'') = coalesce(i.campus_id::text, ''all'')') > 0
     or strpos(d, 'else cp.id is not null and cp.id = i.campus_id end;') = 0 then
    raise exception 's2135 read-back: an unknown campus can still match all campuses'; end if;
  if (security.intake_correct_readback_v1(current_date, false, '{"item": {"intakes": {}}}'::jsonb, '{"item": {"intakes": []}}'::jsonb) ->> 'ok')::boolean
     or (security.intake_correct_readback_v1(current_date, false, '{"item": {"intakes": []}}'::jsonb, '{"item": {"intakes": {}}}'::jsonb) ->> 'ok')::boolean
     or (security.intake_correct_readback_v1(current_date, false, '{"item": {}}'::jsonb, '{"item": {"intakes": []}}'::jsonb) ->> 'ok')::boolean
     or not (security.intake_correct_readback_v1(current_date, false, '{"item": {"intakes": []}}'::jsonb, '{"item": {"intakes": []}}'::jsonb) ->> 'ok')::boolean then
    raise exception 's2135 read-back: a malformed consumer answer is still counted, or two empty lists are not'; end if;
end $rb$;
