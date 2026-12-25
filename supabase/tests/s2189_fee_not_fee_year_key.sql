-- CF-247 s2189 (COORD-S1 release 212 §2 case 4): fees.schedule_not_fee_year_patterns, rolled back. No university, word, month or year is written here
-- except an invented pattern for an invented phrase, set and read inside this transaction only.
--   (1) the key is registered as an optional regular expression list with no value at any scope;
--   (2) a pattern that does not compile is refused by security.reader_rule_check_v1;
--   (3) a pattern that compiles is accepted by the check;
--   (4) part (iv), release 215 §4: the Admit now intake writer holds a dated start whose read does not prove the international view
--       (dated_audience_not_proved), before any campus lookup or write, and its month-only rule is unchanged; measured on live reads of the last
--       14 days: dated start readings by the read's international view (the ones not true are those now held), printed with the marker.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare k pipeline.reader_rule_keys%rowtype; v_refused boolean := false; d text; m jsonb;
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
  d := pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure);
  if d not like '%elsif r.d is not null and r.iv is distinct from ''true''::jsonb then%''dated_audience_not_proved''%' then
    raise exception 's2189 (4): the dated view check is missing'; end if;
  if position('dated_audience_not_proved' in d) > position('v_campus := security.intake_named_campus_v1' in d) then
    raise exception 's2189 (4): the dated view check comes after a campus lookup or write'; end if;
  if d not like '%''month_only_audience_not_proved''%' then raise exception 's2189 (4): the month-only rule changed'; end if;
  select coalesce(jsonb_object_agg(iv, n), '{}'::jsonb) into m from (
    select coalesce(res.output->>'international_view', 'null') iv, count(*) n
      from pipeline.reader_job_item_results res
      join pipeline.reader_jobs j on j.id = res.job_id and j.route in ('fields_v1', 'crawl_page', 'reparse')
      cross join lateral jsonb_array_elements(res.output->'intakes') x(v)
     where res.status = 'ok' and res.output->>'intake_status' = 'read' and jsonb_typeof(res.output->'intakes') = 'array'
       and res.recorded_at > now() - interval '14 days' and x.v->>'date' is not null and pg_input_is_valid(x.v->>'date', 'date')
     group by 1) z;  -- fixed: a two-week read-only measure window for the ITEM
  raise exception 'CF-DBTEST-PASSED s2189 dated readings by view (14 days): %', m;
end $t$;
