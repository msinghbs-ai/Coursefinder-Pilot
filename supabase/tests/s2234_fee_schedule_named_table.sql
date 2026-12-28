-- CF-247 s2234 FeeSchedule-NamedTableAndColumn stage 2 (COORD-S1 releases 370 §4 and 400 §2), rolled back. Run after 20261217229950 (s2225, which
-- carries s2234's database half). No university, heading, code or amount is written here; the route is exercised on the first active registration (by schedule key
-- order) inside this transaction only.
--   (1) no registration names a table, and the registrations read carries no tableHeading for any of them, so every answer is as before;
--   (2) the route refuses a short reason, a heading of fewer than four characters, and a table named before the amount column is named;
--   (3) with the amount column named (s2225's route), the table is named; the registrations read hands it on for that registration only; the
--       control event carries before, after and the reverse call; clearing it (the reverse) puts the answer back as it was.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_refused boolean; v_key text; v_hdr text; reg jsonb; reg0 jsonb; ev jsonb; n int;
begin
  -- (1)
  select count(*) into n from pipeline.fee_schedule_registrations where table_heading is not null;
  if n <> 0 then raise exception 's2234 (1): % registrations name a table', n; end if;
  select count(*) into n from jsonb_each(public.svc_fee_schedule_registrations_v2(true)) e where e.value ? 'tableHeading';
  if n <> 0 then raise exception 's2234 (1): the registrations read carries tableHeading for % registrations', n; end if;
  -- (2)
  select schedule_key, amount_header_quote into v_key, v_hdr from pipeline.fee_schedule_registrations where state = 'active' order by schedule_key limit 1;
  if v_key is null then raise exception 's2234 (2): no active registration to test on'; end if;
  reg0 := public.svc_fee_schedule_registrations_v2(true) -> v_key;
  v_refused := false;
  begin perform security.fee_schedule_registration_table_set_v1(v_key, 'Invented table words', 'short'); exception when others then v_refused := sqlerrm like 'INVALID_INPUT: give the reason%'; end;
  if not v_refused then raise exception 's2234 (2): a short reason was not refused'; end if;
  v_refused := false;
  begin perform security.fee_schedule_registration_table_set_v1(v_key, 'Inv', 's2234 rolled-back test'); exception when others then v_refused := sqlerrm like 'INVALID_INPUT: the table heading is at least%'; end;
  if not v_refused then raise exception 's2234 (2): a three-character heading was not refused'; end if;
  v_refused := false;
  begin perform security.fee_schedule_registration_table_set_v1(v_key, 'Invented table words', 's2234 rolled-back test'); exception when others then v_refused := sqlerrm like 'INVALID_INPUT: name the amount column first%'; end;
  if not v_refused then raise exception 's2234 (2): a table named before its amount column was not refused'; end if;
  -- (3)
  perform security.fee_schedule_registration_amount_header_set_v1(v_key, 'Invented amount heading', 's2234 rolled-back test: header set');
  perform security.fee_schedule_registration_row_reading_set_v1(v_key, 'registry', true, 's2234 rolled-back test: amount column named');
  perform security.fee_schedule_registration_table_set_v1(v_key, 'Invented table words', 's2234 rolled-back test: table named');
  reg := public.svc_fee_schedule_registrations_v2(true) -> v_key;
  if reg->>'tableHeading' is distinct from 'Invented table words' or reg->'amountByHeader' is distinct from 'true'::jsonb then raise exception 's2234 (3): the registrations read gives %', reg; end if;
  select count(*) into n from jsonb_each(public.svc_fee_schedule_registrations_v2(true)) e where e.key <> v_key and e.value ? 'tableHeading';
  if n <> 0 then raise exception 's2234 (3): % other registrations changed', n; end if;
  select detail into ev from pipeline.admin_control_events where action = 'fee_schedule_table_heading' and target = v_key order by created_at desc limit 1;
  if ev->'before' is distinct from 'null'::jsonb or ev->>'after' is distinct from 'Invented table words'
     or ev->>'reverse' is distinct from format('select security.fee_schedule_registration_table_set_v1(%L, %L, <reason>)', v_key, null::text) then
    raise exception 's2234 (3): the control event is %', ev; end if;
  perform security.fee_schedule_registration_table_set_v1(v_key, null, 's2234 rolled-back test: reverse');
  reg := public.svc_fee_schedule_registrations_v2(true) -> v_key;
  if reg ? 'tableHeading' then raise exception 's2234 (3): the reverse left %', reg; end if;
  perform security.fee_schedule_registration_row_reading_set_v1(v_key, 'registry', false, 's2234 rolled-back test: reverse');
  perform security.fee_schedule_registration_amount_header_set_v1(v_key, v_hdr, 's2234 rolled-back test: header put back');
  if public.svc_fee_schedule_registrations_v2(true) -> v_key is distinct from reg0 then raise exception 's2234 (3): the registration did not read back as before'; end if;
  raise exception 'CF-DBTEST-PASSED s2234 (no registration names a table; route refused 3 inputs; named, read and cleared on one registration; % registrations read as before)',
    (select count(*) from pipeline.fee_schedule_registrations);
end $t$;
