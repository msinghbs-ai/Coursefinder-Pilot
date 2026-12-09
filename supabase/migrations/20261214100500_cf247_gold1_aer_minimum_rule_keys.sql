-- CF-247 gold1-fix item 10 (same approved PR; Platform Admin 9 Dec 2026 22:35 AEDT: "this is readers job fix with configuration and if in engine
-- remove or retire it"). Generic engine work: no pattern, word, university, amount or year is written here (Rule 0 item 5).
--
-- The AER minimum patterns were a list written into reader code (supabase/functions/coverage-sweep/entry-cells.ts MINIMUMS). Its first pattern took
-- one digit with no end boundary, so "an overall GPA of 60%" was read as GPA 6, "GPA 12 out of 20" as GPA 1 and "GPA of 6.5 out of 10" as "out of 1"
-- (14 WSU entry rows flagged 17668569 to 17668582). The list is removed from the code; the readers now take two reader rules:
--   aer.minimum_patterns      "<scale>=<regex>" (scale percentage, points, aggregate, gpa, letter or rank; "<scale>/<flags>=" for other flags, "i"
--                             by default); the first capture group is the number (none for letter);
--   aer.grade_scale_patterns  "percentage=<regex>" or "out_of=<regex>" (first group: N), read right after the number.
-- The readers read a number only whole (no digit, and no decimal point followed by a digit, on either side) and keep the printed scale: a number
-- followed by a percentage sign is a percentage, never a GPA; "out of N" and "/N" keep N, read whole.
-- This migration only registers the two keys (no value: COORD sets the global rows with security.reader_rule_set_v1) and puts their global values
-- into the settings snapshot of the reader container's entry-tables jobs (security.aer_container_submit_v1, public.svc_module_compare_submit_v1).
-- The coverage-sweep edge function reads the same rules once a call. With no rule row no minimum is read (a gap, never a wrong value).
-- Guards: each live body is md5-checked first and each edit point must be found exactly once. G1: no new job. G2: no operational value. G3: no
-- consumer object. No spend. Nothing is dropped or deleted.
-- live md5 before (read 9 Dec 2026 23:30 AEDT): security.aer_container_submit_v1(uuid[],text,text) prosrc 4fae21fdba8b2042b92f6c32840d0e9d;
--   public.svc_module_compare_submit_v1(uuid,integer,text,text,text) prosrc 505019bac5ec44ca647f17893a0cf613.
-- Replaces: the minimum pattern list in reader code (entry-cells.ts MINIMUMS, removed in the same change); security.aer_container_submit_v1 and
--   public.svc_module_compare_submit_v1 (their job settings carry the two rule values)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_container_submit_v1(uuid[],text,text)'::regprocedure) <> '4fae21fdba8b2042b92f6c32840d0e9d' then
    raise exception 'gold1-fix item 10: security.aer_container_submit_v1 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_module_compare_submit_v1(uuid,integer,text,text,text)'::regprocedure) <> '505019bac5ec44ca647f17893a0cf613' then
    raise exception 'gold1-fix item 10: public.svc_module_compare_submit_v1 is not the expected live body';
  end if;
end
$do$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('aer', 'minimum_patterns', 'Entry minimum patterns',
   'One line per pattern, written "<scale>=<regular expression>" (scale: percentage, points, aggregate, gpa, letter or rank; "<scale>/<flags>=" to give other flags than "i"). The first capture group is the number (a letter grade has none). A number is read only whole, and a number followed by a percentage sign is a percentage. No row: no entry minimum is read.',
   'text_list', null, 1, 'patterns', 'supabase/functions/coverage-sweep/entry-cells.ts entryCellMinimum (coverage-sweep entry modes; reader container entry-tables-v1)', true, 95, 'CF-247 gold1-fix item 10'),
  ('aer', 'grade_scale_patterns', 'Entry grade scale after the number',
   'One line per pattern, written "percentage=<regular expression>" or "out_of=<regular expression>" (the first capture group is N), read right after an entry minimum''s number ("%", "out of 20", "/4"). The scale is kept as printed; N is read whole. No row: no scale is read after the number.',
   'text_list', null, 0, 'patterns', 'supabase/functions/coverage-sweep/entry-cells.ts entryCellMinimum (coverage-sweep entry modes; reader container entry-tables-v1)', true, 96, 'CF-247 gold1-fix item 10')
on conflict (field, rule_key) do nothing;

do $do$
declare
  v_def text;
  v_old text := $a$    'opts', jsonb_build_object('minRows', security.pipeline_num_v1('reading.entry_html_table_min_rows', 5)),
$a$;
  v_new text := $b$    'opts', jsonb_build_object('minRows', security.pipeline_num_v1('reading.entry_html_table_min_rows', 5)),
    -- gold1-fix item 10: the entry minimum and grade-scale patterns are global reader rules, carried by the job's settings snapshot
    'minimum_patterns', coalesce(security.reader_rule_v1(null, 'aer', 'minimum_patterns', null), '[]'::jsonb),
    'grade_scale_patterns', coalesce(security.reader_rule_v1(null, 'aer', 'grade_scale_patterns', null), '[]'::jsonb),
$b$;
begin
  v_def := pg_get_functiondef('security.aer_container_submit_v1(uuid[],text,text)'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 'gold1-fix item 10: the edit point of security.aer_container_submit_v1 is not found exactly once';
  end if;
  execute replace(v_def, v_old, v_new);

  v_old := $a$'opts',jsonb_build_object('minRows',security.pipeline_num_v1('reading.entry_html_table_min_rows',5)),'mappings_by_evidence',maps);$a$;
  v_new := $b$'opts',jsonb_build_object('minRows',security.pipeline_num_v1('reading.entry_html_table_min_rows',5)),'mappings_by_evidence',maps,
    -- gold1-fix item 10: the entry minimum and grade-scale patterns are global reader rules, carried by the job's settings snapshot
    'minimum_patterns',coalesce(security.reader_rule_v1(null,'aer','minimum_patterns',null),'[]'::jsonb),
    'grade_scale_patterns',coalesce(security.reader_rule_v1(null,'aer','grade_scale_patterns',null),'[]'::jsonb));$b$;
  v_def := pg_get_functiondef('public.svc_module_compare_submit_v1(uuid,integer,text,text,text)'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 'gold1-fix item 10: the edit point of public.svc_module_compare_submit_v1 is not found exactly once';
  end if;
  execute replace(v_def, v_old, v_new);

  if position('''minimum_patterns''' in (select prosrc from pg_proc where oid = 'security.aer_container_submit_v1(uuid[],text,text)'::regprocedure)) = 0
     or position('''minimum_patterns''' in (select prosrc from pg_proc where oid = 'public.svc_module_compare_submit_v1(uuid,integer,text,text,text)'::regprocedure)) = 0 then
    raise exception 'gold1-fix item 10: settings snapshot read-back failed';
  end if;
  if (select count(*) from pipeline.reader_rule_keys where field = 'aer' and rule_key in ('minimum_patterns', 'grade_scale_patterns')) <> 2 then
    raise exception 'gold1-fix item 10: the two keys are not registered';
  end if;
end
$do$;
