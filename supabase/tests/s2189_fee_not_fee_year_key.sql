-- CF-247 s2189 (COORD-S1 release 212 §2 case 4): fees.schedule_not_fee_year_patterns, rolled back. No university, word, month or year is written here
-- except an invented pattern for an invented phrase, set and read inside this transaction only.
--   (1) the key is registered as an optional regular expression list with no value at any scope;
--   (2) a pattern that does not compile is refused by security.reader_rule_check_v1;
--   (3) a pattern that compiles is accepted by the check.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare k pipeline.reader_rule_keys%rowtype; v_refused boolean := false;
begin
  select * into k from pipeline.reader_rule_keys where field = 'fees' and rule_key = 'schedule_not_fee_year_patterns';
  if k.field is null then raise exception 's2189: the key is not registered'; end if;
  if k.value_kind <> 'regex_list' or coalesce(k.min_items, 0) <> 0 then raise exception 's2189: the key kind is % (min %)', k.value_kind, k.min_items; end if;
  if exists (select 1 from pipeline.reader_rules r where r.field = 'fees' and r.rule_key = 'schedule_not_fee_year_patterns') then
    raise exception 's2189: a value is set'; end if;
  begin perform security.reader_rule_check_v1('fees', 'schedule_not_fee_year_patterns', '["(unclosed"]'::jsonb, null);
  exception when others then v_refused := true; end;
  if not v_refused then raise exception 's2189: a pattern that does not compile was accepted'; end if;
  perform security.reader_rule_check_v1('fees', 'schedule_not_fee_year_patterns', '["issued on"]'::jsonb, null);
  raise exception 'CF-DBTEST-PASSED s2189';
end $t$;
