-- CF-247 s2075, rolled back: the 14 C1 keys exist with no value; with the Platform Admin's paste file applied inside this transaction, a map value is
-- checked (object, patterns that compile, non-empty text values); every other kind is checked as before; nothing reads differently (no reader_rules
-- row for the new keys). Ends with CF-DBTEST-PASSED.
do $t$
declare n int;
begin
  select count(*) into n from pipeline.reader_rule_keys where change_ref like 'CF-247 s2075%';
  if n <> 14 then raise exception '(1) % keys registered, expected 14', n; end if;
  if exists (select 1 from pipeline.reader_rules r join pipeline.reader_rule_keys k on k.field = r.field and k.rule_key = r.rule_key where k.change_ref like 'CF-247 s2075%') then
    raise exception '(1) a new key already has a value'; end if;
  if exists (select 1 from pipeline.reader_rule_keys where field = 'all' and rule_key = 'table_column_roles') then raise exception '(1) the map key came before the paste file'; end if;
  -- the Platform Admin's paste file (admin docs/paste/PASTE-S2075-MAP-VALUE-KIND.sql), byte for byte, inside this test only
  alter table pipeline.reader_rule_keys drop constraint reader_rule_keys_value_kind_check, add constraint reader_rule_keys_value_kind_check
    check (value_kind in ('text_list', 'regex_list', 'pattern_list', 'enum', 'enum_list', 'number_pair', 'campus_map', 'map'));
  insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
  select 'all', 'table_column_roles', 'Table column roles', 'A map of a header pattern to the role of that column (for example a deadline column). A column whose header matches no pattern has no role and is never read as one.', 'map', null, 0, 'header pattern: role', 'reader container op table (C1)', true, 639, 'CF-247 s2075 Untether-Core C1 rule keys (COORD-S1 releases 57 and 61), paste file'
  where not exists (select 1 from pipeline.reader_rule_keys where field = 'all' and rule_key = 'table_column_roles');
  -- (2) a valid map passes; invalid maps are refused
  perform security.reader_rule_check_v1('all', 'table_column_roles', '{"^a$": "r1", "^b": "r2"}'::jsonb, null);
  begin perform security.reader_rule_check_v1('all', 'table_column_roles', '["^a$"]'::jsonb, null); raise exception 'x2a';
  exception when sqlstate '22023' then null; end;
  begin perform security.reader_rule_check_v1('all', 'table_column_roles', '{"(": "r1"}'::jsonb, null); raise exception 'x2b';
  exception when sqlstate '22023' then null; end;
  begin perform security.reader_rule_check_v1('all', 'table_column_roles', '{"^a$": ""}'::jsonb, null); raise exception 'x2c';
  exception when sqlstate '22023' then null; end;
  begin perform security.reader_rule_check_v1('all', 'table_column_roles', '{"^a$": 3}'::jsonb, null); raise exception 'x2d';
  exception when sqlstate '22023' then null; end;
  -- (3) other kinds as before: month names need twelve; a list key refuses an object
  begin perform security.reader_rule_check_v1('all', 'month_names', '["m1"]'::jsonb, null); raise exception 'x3a';
  exception when sqlstate '22023' then null; end;
  begin perform security.reader_rule_check_v1('fees', 'schedule_range_patterns', '{"a": "b"}'::jsonb, null); raise exception 'x3b';
  exception when sqlstate '22023' then null; end;
  begin perform security.reader_rule_check_v1('fees', 'schedule_range_patterns', '["("]'::jsonb, null); raise exception 'x3c';
  exception when sqlstate '22023' then null; end;
  perform security.reader_rule_check_v1('fees', 'schedule_range_patterns', '["^a+$"]'::jsonb, null);
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception '(4) validator md5 changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2075: 14 keys; with the paste file, the map kind is checked; other kinds unchanged';
end $t$;
