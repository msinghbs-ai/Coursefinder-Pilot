-- CF-247 s2194 (FeeSchedule-AmountCellPosition): fees.schedule_amount_cell_position, rolled back. No university or value is written here; the values
-- checked are invented and only passed to the check function inside this transaction.
--   (1) the key is registered as an optional number_pair with no value at any scope;
--   (2) a value that is not two numbers, lowest first, is refused by security.reader_rule_check_v1;
--   (3) a position and count that are two numbers, lowest first, are accepted by the check.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare k pipeline.reader_rule_keys%rowtype; v jsonb; v_refused int := 0;
begin
  select * into k from pipeline.reader_rule_keys where field = 'fees' and rule_key = 'schedule_amount_cell_position';
  if k.field is null then raise exception 's2194: the key is not registered'; end if;
  if k.value_kind <> 'number_pair' or coalesce(k.min_items, 0) <> 0 then raise exception 's2194: the key kind is % (min %)', k.value_kind, k.min_items; end if;
  if exists (select 1 from pipeline.reader_rules r where r.field = 'fees' and r.rule_key = 'schedule_amount_cell_position') then
    raise exception 's2194: a value is set'; end if;
  foreach v in array array['[2, 1]', '["2", "2"]', '[2]', '[1, 2, 3]']::jsonb[] loop
    begin perform security.reader_rule_check_v1('fees', 'schedule_amount_cell_position', v, null);
    exception when others then v_refused := v_refused + 1; end;
  end loop;
  if v_refused <> 4 then raise exception 's2194: % of 4 invalid values refused', v_refused; end if;
  perform security.reader_rule_check_v1('fees', 'schedule_amount_cell_position', '[2, 2]'::jsonb, null);
  perform security.reader_rule_check_v1('fees', 'schedule_amount_cell_position', '[1, 3]'::jsonb, null);
  raise exception 'CF-DBTEST-PASSED s2194 key registered with no value; 4 invalid values refused; 2 valid values accepted';
end $t$;
