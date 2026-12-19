-- CF-247 s2068, rolled back: without a provider row every university gets the global minimum (5); a provider row of 2 gives 2 for that university only;
-- an out-of-range value is not read; the schedule route reports the provider's minimum; the global setting is unchanged. Ends with CF-DBTEST-PASSED.
do $t$
declare a uuid; b uuid; g int := security.pipeline_num_v1('mapping.schedule_only_min_rows', 5)::int; r jsonb;
begin
  select id into a from catalogue.providers order by id limit 1;
  select id into b from catalogue.providers where id <> a order by id limit 1;
  if g <> 5 then raise exception 'global minimum is not 5 (%)', g; end if;
  if security.schedule_only_min_rows_v1(a) <> g or security.schedule_only_min_rows_v1(b) <> g then raise exception '(1) a university without a row is not on the global minimum'; end if;
  perform security.reader_rule_set_v1('provider', a, 'fees', 'schedule_only_min_rows', '"2"'::jsonb, 's2068 test');
  if security.schedule_only_min_rows_v1(a) <> 2 then raise exception '(2) the provider row is not read: %', security.schedule_only_min_rows_v1(a); end if;
  if security.schedule_only_min_rows_v1(b) <> g then raise exception '(2) another university changed'; end if;
  r := security.mapping_schedule_route_v1(a);
  if r ? 'min_rows' and (r->>'min_rows')::int <> 2 then raise exception '(3) the route does not report the provider minimum: %', r; end if;
  update pipeline.reader_rules set value = '"50"'::jsonb where scope = 'provider' and provider_id = a and field = 'fees' and rule_key = 'schedule_only_min_rows';
  if security.schedule_only_min_rows_v1(a) <> g then raise exception '(4) an out-of-range value was read'; end if;
  if security.pipeline_num_v1('mapping.schedule_only_min_rows', 5)::int <> 5 then raise exception '(5) the global setting changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2068';
end $t$;
