do $cases$ declare fee jsonb:='{"currency":"AUD","basis":"annual","year":2027,"amount":29800}';
 receipt jsonb:='{"currency_code":"AUD","basis":"annual","fee_year":2027,"audience":"international","amount":29800}';
 dates jsonb:='{"year":2027,"dates":["1 March 2027"]}'; stored jsonb:='{"intake_year":2027,"start_date":"2027-03-01"}';
begin
 if not security.brain_reader_gap_value_v1('fee',fee,receipt) then raise exception 'Equal fee refused'; end if;
 if security.brain_reader_gap_value_v1('fee',fee,receipt||'{"amount":29801}') then raise exception 'Different amount accepted'; end if;
 if security.brain_reader_gap_value_v1('fee',fee,receipt||'{"audience":"domestic"}') then raise exception 'Domestic receipt accepted'; end if;
 if security.brain_reader_gap_value_v1('fee',fee||'{"basis":"semester"}',receipt) then raise exception 'Unverified converted unit accepted'; end if;
 if not security.brain_reader_gap_value_v1('intakes',dates,stored) then raise exception 'Equal date refused'; end if;
 if security.brain_reader_gap_value_v1('intakes',dates,stored||'{"start_date":"2027-03-02"}') then raise exception 'Different date accepted'; end if;
 if security.brain_reader_gap_value_v1('intakes',dates,stored||'{"start_date":"not a date"}') then raise exception 'Invalid date accepted'; end if;
 if (select count(*) from pipeline.brain_playbook_steps s join pipeline.brain_playbooks b using(class_key,version) join pipeline.brain_action_routes r using(action_kind,toolset_key) where s.class_key='reader_gap' and b.active and s.enabled and r.target is not null)<>2 then raise exception 'Enabled reader handlers missing'; end if;
 if not exists(select from pipeline.brain_action_routes where action_kind='ai_plan' and target='security.engine_pilot_start_v1()'::regprocedure) then raise exception 'D63 planner changed'; end if;
end $cases$;
