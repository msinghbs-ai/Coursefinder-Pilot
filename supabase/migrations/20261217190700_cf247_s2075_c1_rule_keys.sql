-- CF-247 s2075 Untether-Core C1 rule keys (COORD-S1 releases 57 and 61; Platform Admin named approval "column-role map setting kind", release 57): the
-- reader rule keys the C1 container operations name (fee-schedule block, term-date join, table) are registered, with no value, and the map value kind.
--   * The map value kind (an object of pattern to text; all.table_column_roles, header pattern to column role): the check below is added here; the
--     value-kind constraint and the key itself are the Platform Admin's paste file (a constraint replace is refused by the deploy).
--   * security.reader_rule_check_v1 (guarded edit): a map value must be an object, each pattern a regular expression that compiles, each value a
--     non-empty text (one of the key's accepted choices when it has any).
--   * 14 keys registered with label, help, kind, unit and used_by. No value is set here: every value is configuration, set through
--     security.reader_rule_set_v1 by the configuration lanes (Rule 0 §2), so nothing reads differently when this is applied.
-- No catalogue value (no word, pattern, month name, role or university). G3 untouched. Nothing dropped or deleted. Spend: none.
-- Replaces: nothing (new keys and one new value kind)
-- Retires: nothing
-- Guards: md5 pre-check of security.reader_rule_check_v1; edit point found exactly once; keys inserted only when absent.
-- Spec: tests/uat/cf-247-s2075-c1-rule-keys-contract.spec.mjs.

set local lock_timeout = '5s';  -- fixed: lock wait for the constraint and the function replace

-- 1. the map value kind: widening the value-kind check needs a constraint replace, which the deploy refuses, so it is the Platform Admin's paste file
--    (admin docs/paste/PASTE-S2075-MAP-VALUE-KIND.sql: the same check plus 'map', then the key all.table_column_roles). Until it is pasted, no map
--    key exists and the check below is never reached.

-- 2. the value check for a map
do $e$
declare v_def text := replace(pg_get_functiondef('security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure), chr(13), '');
        v_old text := $o$if jsonb_typeof(p_value) <> 'array' then$o$; v_c int;
begin
  if md5(v_def) <> 'f6cf94c507a61866533d146503f6e4d3' then raise exception 's2075 pre-check: security.reader_rule_check_v1 changed since it was read (md5 %)', md5(v_def); end if;
  v_c := (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old);
  if v_c <> 1 then raise exception 's2075 pre-check: the edit point occurs % times', v_c; end if;
  execute replace(v_def, v_old, $n$-- CF-247 s2075 (release 57): a map is an object of pattern to text (for example a header pattern to a column role)
  if k.value_kind = 'map' then
    if jsonb_typeof(p_value) <> 'object' then raise exception '%.% needs an object of pattern to value', p_field, p_key using errcode = '22023'; end if;
    for x in select e.key from jsonb_each(p_value) e loop
      if btrim(x) = '' then raise exception '%.%: a pattern is empty', p_field, p_key using errcode = '22023'; end if;
      begin perform '' ~* x; exception when others then raise exception '%.%: % is not a valid regular expression (%)', p_field, p_key, x, sqlerrm using errcode = '22023'; end;
    end loop;
    if exists (select 1 from jsonb_each(p_value) e where jsonb_typeof(e.value) <> 'string' or btrim(e.value #>> '{}') = '') then
      raise exception '%.%: every value is a non-empty text', p_field, p_key using errcode = '22023'; end if;
    if k.allowed is not null and exists (select 1 from jsonb_each_text(p_value) e where not (k.allowed ? e.value)) then
      raise exception '%.% accepts only %', p_field, p_key, k.allowed using errcode = '22023'; end if;
    return;
  end if;
  if jsonb_typeof(p_value) <> 'array' then$n$);
end $e$;

-- 3. the keys (no value: configuration sets each one)
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
select f, k, l, h, vk, null, mi, u, ub, true, srt, 'CF-247 s2075 Untether-Core C1 rule keys (COORD-S1 releases 57 and 61)'
from (values
  ('fees', 'schedule_range_patterns', 'Fee schedule: printed range of amounts', 'Patterns for a printed range of amounts. Such a cell is skipped and never read as one fee.', 'regex_list', 0, 'patterns', 'reader container op fee_schedule_block (C1)', 625),
  ('fees', 'schedule_amount_marker_patterns', 'Fee schedule: a line that carries an amount', 'Patterns for a line that carries an amount. Such a line is a data line, never a heading.', 'regex_list', 0, 'patterns', 'reader container op fee_schedule_block (C1)', 626),
  ('fees', 'schedule_heading_fee_patterns', 'Fee schedule: fee word in a table heading', 'Patterns for the fee word a table heading prints, so a table is known to be a fee table.', 'regex_list', 0, 'patterns', 'reader container op fee_schedule_block (C1)', 627),
  ('fees', 'schedule_heading_audience_patterns', 'Fee schedule: audience in a table heading', 'Patterns for the audience a table heading states itself.', 'regex_list', 0, 'patterns', 'reader container op fee_schedule_block (C1)', 628),
  ('fees', 'schedule_period_heading_patterns', 'Fee schedule: period in a heading', 'How a heading states each period, written "period=pattern" (one line for each period the schedule can print).', 'text_list', 0, 'period=pattern lines', 'reader container op fee_schedule_block (C1)', 629),
  ('fees', 'schedule_table_end_patterns', 'Fee schedule: end of a table', 'Patterns for a non-data line that opens the next table, so a table stops there.', 'regex_list', 0, 'patterns', 'reader container op fee_schedule_block (C1)', 630),
  ('fees', 'schedule_amount_unit_patterns', 'Fee schedule: unit an amount cell prints', 'The unit an amount cell prints, written "period=pattern". A cell printing another period''s unit holds the row.', 'text_list', 0, 'period=pattern lines', 'reader container op fee_schedule_block (C1)', 631),
  ('fees', 'schedule_inline_amount_patterns', 'Fee schedule: amount after a split-block fee label', 'Patterns for the amount printed after a split-block fee label; one capture group holds the amount.', 'regex_list', 0, 'patterns', 'reader container op fee_schedule_block (C1)', 632),
  ('fees', 'schedule_amount_footnote_patterns', 'Fee schedule: amount with a footnote mark', 'Patterns for an amount cell carrying a footnote mark; capture group 1 is the amount kept.', 'regex_list', 0, 'patterns', 'reader container op fee_schedule_block (C1)', 633),
  ('fees', 'schedule_bare_amount_patterns', 'Fee schedule: cell that is only a bare amount', 'Patterns for a cell that is wholly a bare amount (no currency sign), read only where the schedule''s registration allows it.', 'regex_list', 0, 'patterns', 'reader container op fee_schedule_block (C1)', 634),
  ('fees', 'schedule_bare_amount_prefix', 'Fee schedule: sign added to a bare amount', 'The sign a bare-amount registration adds to such a cell (the first value is used).', 'text_list', 0, 'sign', 'reader container op fee_schedule_block (C1)', 635),
  ('all', 'month_names', 'Month names', 'The twelve month names, in calendar order, as the documents print them.', 'text_list', 12, 'names', 'reader container op term_date_join (C1)', 636),
  ('all', 'month_abbreviations', 'Month short names', 'The twelve short month names, in calendar order.', 'text_list', 12, 'names', 'reader container op term_date_join (C1)', 637),
  ('all', 'day_ordinal_suffixes', 'Day-number suffixes', 'The suffix a day number prints, written "day=suffix", with "*=suffix" for every other day.', 'text_list', 0, 'day=suffix lines', 'reader container op term_date_join (C1)', 638)
) z(f, k, l, h, vk, mi, u, ub, srt)
where not exists (select 1 from pipeline.reader_rule_keys r where r.field = z.f and r.rule_key = z.k);
