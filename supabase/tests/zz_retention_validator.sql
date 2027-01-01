set local statement_timeout = '98s';
do $t$
declare t timestamptz; r jsonb; m text := ''; v_id bigint; n0 int; n1 int; i int; p bigint;
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  for i in 1..2 loop r := security.check_history_trim_v1(900000, 'numbers, rolled back'); m := m || (r->>'rows') || ' rows; '; end loop;
  select o.receipt_event_id into v_id from pipeline.pilot_write_outcomes o where o.receipt_event_id <= (r->>'last_receipt')::bigint and o.state = 'valid' order by o.id desc limit 1;
  select count(*), max(id) into n0, p from pipeline.pilot_write_outcomes where receipt_event_id = v_id;
  t := clock_timestamp(); perform security.pilot_write_validate_v1(v_id, 0, true);
  select count(*) into n1 from pipeline.pilot_write_outcomes where receipt_event_id = v_id;
  m := m || format('one check after: %s then %s rows, state %s, linked to the newest before: %s, %s ms', n0, n1, (select state from pipeline.pilot_write_outcomes where receipt_event_id = v_id order by id desc limit 1), (select prior_outcome_id = p from pipeline.pilot_write_outcomes where receipt_event_id = v_id order by id desc limit 1), (extract(epoch from clock_timestamp() - t) * 1000)::int);
  if clock_timestamp() > timestamptz '2000-01-01' then raise exception 'SIM %', m; end if;
  raise exception 'CF-DBTEST-PASSED %', m;
end $t$;
