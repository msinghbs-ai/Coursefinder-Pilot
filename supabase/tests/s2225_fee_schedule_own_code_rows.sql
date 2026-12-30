-- CF-247 s2225 FeeSchedule-OwnCodeRows stage 2a (COORD-S1 release 287 §1 and §2), rolled back. No university, code or amount is written here; the
-- route is exercised on the first active registration (by schedule key order) inside this transaction only.
--   (1) the key is registered as an optional regular expression list with no value at any scope; a pattern that does not compile is refused;
--   (2) every registration keeps the defaults (registry, false), and the registrations read carries neither new field for any of them, so every
--       registration's answer is as before;
--   (3) the route refuses an unknown row code, a short reason, and amount_by_header with no amount header;
--   (4) with an amount header set, own_code and amount_by_header are set, the registrations read hands both on for that registration only, the
--       control event carries before, after and the reverse call, and the reverse puts the defaults back.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare k pipeline.reader_rule_keys%rowtype; v_refused boolean; v_key text; v_hdr text; reg jsonb; ev jsonb; n int;
begin
  -- (1)
  select * into k from pipeline.reader_rule_keys where field = 'fees' and rule_key = 'schedule_own_code_cell_patterns';
  if k.field is null then raise exception 's2225 (1): the key is not registered'; end if;
  if k.value_kind <> 'regex_list' or coalesce(k.min_items, 0) <> 0 then raise exception 's2225 (1): the key kind is % (min %)', k.value_kind, k.min_items; end if;
  if exists (select 1 from pipeline.reader_rules r where r.field = 'fees' and r.rule_key = 'schedule_own_code_cell_patterns') then raise exception 's2225 (1): a value is set'; end if;
  v_refused := false;
  begin perform security.reader_rule_check_v1('fees', 'schedule_own_code_cell_patterns', '["(unclosed"]'::jsonb, null); exception when others then v_refused := true; end;
  if not v_refused then raise exception 's2225 (1): a pattern that does not compile was accepted'; end if;
  -- (2)
  select count(*) into n from pipeline.fee_schedule_registrations where row_code <> 'registry' or amount_by_header;
  if n <> 0 then raise exception 's2225 (2): % registrations do not keep the defaults', n; end if;
  select count(*) into n from jsonb_each(public.svc_fee_schedule_registrations_v2(true)) e where e.value ? 'rowCode' or e.value ? 'amountByHeader';
  if n <> 0 then raise exception 's2225 (2): the registrations read carries a new field for % registrations', n; end if;
  -- (3)
  select schedule_key, amount_header_quote into v_key, v_hdr from pipeline.fee_schedule_registrations where state = 'active' order by schedule_key limit 1;
  if v_key is null then raise exception 's2225 (3): no active registration to test on'; end if;
  v_refused := false;
  begin perform security.fee_schedule_registration_row_reading_set_v1(v_key, 'title', false, 's2225 rolled-back test'); exception when others then v_refused := sqlerrm like 'INVALID_INPUT: row code%'; end;
  if not v_refused then raise exception 's2225 (3): an unknown row code was not refused'; end if;
  v_refused := false;
  begin perform security.fee_schedule_registration_row_reading_set_v1(v_key, 'own_code', false, 'short'); exception when others then v_refused := sqlerrm like 'INVALID_INPUT: give the reason%'; end;
  if not v_refused then raise exception 's2225 (3): a short reason was not refused'; end if;
  if v_hdr is not null then
    perform security.fee_schedule_registration_amount_header_set_v1(v_key, null, 's2225 rolled-back test: header cleared'); end if;
  v_refused := false;
  begin perform security.fee_schedule_registration_row_reading_set_v1(v_key, 'own_code', true, 's2225 rolled-back test'); exception when others then v_refused := sqlerrm like 'INVALID_INPUT: set the amount header first%'; end;
  if not v_refused then raise exception 's2225 (3): amount_by_header with no amount header was not refused'; end if;
  -- (4)
  perform security.fee_schedule_registration_amount_header_set_v1(v_key, 'Invented amount heading', 's2225 rolled-back test: header set');
  perform security.fee_schedule_registration_row_reading_set_v1(v_key, 'own_code', true, 's2225 rolled-back test: own code by heading');
  reg := public.svc_fee_schedule_registrations_v2(true) -> v_key;
  if reg->>'rowCode' is distinct from 'own_code' or reg->'amountByHeader' is distinct from 'true'::jsonb then raise exception 's2225 (4): the registrations read gives %', reg; end if;
  select count(*) into n from jsonb_each(public.svc_fee_schedule_registrations_v2(true)) e where e.key <> v_key and (e.value ? 'rowCode' or e.value ? 'amountByHeader');
  if n <> 0 then raise exception 's2225 (4): % other registrations changed', n; end if;
  select detail into ev from pipeline.admin_control_events where action = 'fee_schedule_row_reading' and target = v_key order by created_at desc limit 1;
  if ev->'before' is distinct from '{"row_code": "registry", "amount_by_header": false}'::jsonb or ev->'after' is distinct from '{"row_code": "own_code", "amount_by_header": true}'::jsonb
     or ev->>'reverse' not like format('select security.fee_schedule_registration_row_reading_set_v1(%L, %L, false, <reason>)', v_key, 'registry') then
    raise exception 's2225 (4): the control event is %', ev; end if;
  -- (5) s2285: the code on the line below its row needs the amount read under its heading and no named table, and no table is named beside it
  v_refused := false;
  begin perform security.fee_schedule_registration_row_reading_set_v1(v_key, 'registry_below', false, 's2285 rolled-back test'); exception when others then v_refused := sqlerrm like 'INVALID_INPUT: registry_below needs%'; end;
  if not v_refused then raise exception 's2285 (5): registry_below without the amount column was not refused'; end if;
  perform security.fee_schedule_registration_table_set_v1(v_key, 'Invented table heading', 's2285 rolled-back test: table named');
  v_refused := false;
  begin perform security.fee_schedule_registration_row_reading_set_v1(v_key, 'registry_below', true, 's2285 rolled-back test'); exception when others then v_refused := sqlerrm like 'INVALID_INPUT: registry_below needs%'; end;
  if not v_refused then raise exception 's2285 (5): registry_below beside a named table was not refused'; end if;
  perform security.fee_schedule_registration_table_set_v1(v_key, null, 's2285 rolled-back test: table cleared');
  perform security.fee_schedule_registration_row_reading_set_v1(v_key, 'registry_below', true, 's2285 rolled-back test: code below its row');
  if public.svc_fee_schedule_registrations_v2(true) -> v_key ->> 'rowCode' is distinct from 'registry_below' then raise exception 's2285 (5): the registrations read does not hand registry_below on'; end if;
  v_refused := false;
  begin perform security.fee_schedule_registration_table_set_v1(v_key, 'Invented table heading', 's2285 rolled-back test'); exception when others then v_refused := sqlerrm like 'INVALID_INPUT: name the amount column first%'; end;
  if not v_refused then raise exception 's2285 (5): a table was named beside registry_below'; end if;
  perform security.fee_schedule_registration_row_reading_set_v1(v_key, 'registry', false, 's2225 rolled-back test: reverse');
  reg := public.svc_fee_schedule_registrations_v2(true) -> v_key;
  if reg ? 'rowCode' or reg ? 'amountByHeader' then raise exception 's2225 (4): the reverse left %', reg; end if;
  raise exception 'CF-DBTEST-PASSED s2225 (key registered with no value; % registrations keep the defaults; route refused 3 inputs; set, read and reversed on one registration; the code below its row set only as allowed)',
    (select count(*) from pipeline.fee_schedule_registrations);
end $t$;
