set local statement_timeout = '98s';
do $t$
declare t timestamptz; r jsonb; m text := ''; a jsonb; b jsonb; v_user uuid; u record; i int; v_from bigint;
begin
  for u in select id from auth.users order by created_at loop perform set_config('request.jwt.claims', jsonb_build_object('sub', u.id, 'role', 'authenticated')::text, true); if coalesce(security.current_role_rank(), 0) >= 6 then exit; end if; end loop;
  a := public.admin_served_and_cost_v1(30)->'served'->'totals';
  for i in 1..6 loop t := clock_timestamp(); r := security.check_history_trim_v1(900000, 'numbers, rolled back'); m := m || format('batch %s: %s rows, %s links, %s ms; ', i, r->>'rows', r->>'links_moved', (extract(epoch from clock_timestamp() - t) * 1000)::int); end loop;
  b := public.admin_served_and_cost_v1(30)->'served'->'totals';
  m := m || format('served before %s after %s; ', a, b);
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  t := clock_timestamp(); r := security.pilot_write_validator_run_v1('batch', 5); m := m || format('validator run after: %s, %s ms; ', left(r::text, 500), (extract(epoch from clock_timestamp() - t) * 1000)::int);
  if clock_timestamp() > timestamptz '2000-01-01' then raise exception 'SIM %', m; end if;
  raise exception 'CF-DBTEST-PASSED %', m;
end $t$;
