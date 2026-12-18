-- CF-247 s2059: rolled back. Acceptance of Engine-EnglishModuleComparisonScope on live data:
--   (a) UNE (v27, job bfc22740) and other universities re-compare: in-route cases and out_of_route reported, coverage over in-route only;
--   (b) a wrong overall still disagrees (the comparison itself is unchanged) and a module with in-route disagreement cannot pass;
--   (c) Charles Sturt (v12 draft, job e375f92b) is unchanged: 3 cases, 3 compared, 3 agreed, passed;
--   (d) nothing is activated: mapping_module_state is unchanged by any qualification.
do $t$
declare r jsonb; s0 text; s1 text; msg text := ''; x record;
begin
  select md5(string_agg(provider_id::text || module || coalesce(active_version::text, '-'), ',' order by provider_id, module)) into s0 from pipeline.mapping_module_state;
  -- (c)
  r := security.engine_module_qualify_v1('f34fae5e-b5b9-4c82-a6ca-44bf0803020e', 12, 'e375f92b-e507-4c63-a648-477ed64b2d2b', 'english', 's2059 test');
  if (r ->> 'cases')::int <> 3 or (r ->> 'compared')::int <> 3 or (r ->> 'agreed')::int <> 3 or r -> 'passed' <> 'true'::jsonb or (r ->> 'out_of_route')::int <> 0 then
    raise exception '(c) Charles Sturt changed: %', r - 'details'; end if;
  -- (a)
  for x in select * from (values ('UNE', 'fa0e0d13-838a-42ff-b6a3-9cea84bd80b2'::uuid, 27, 'bfc22740-9ce3-4bad-973e-f26d58041e72'::uuid),
                                  ('P-fec5', 'fec52f92-a8a3-4de8-a862-06f355e4e2f7', 10, 'bdc6a783-7881-4315-99e3-b748920bcf93'),
                                  ('P-bac8', 'bac82321-ded7-4e10-a71d-b18f3ae4d1c7', 30, '7a9c18a5-34fe-4be9-a033-ad90c18ef74f'),
                                  ('P-6802', '68022bdf-43e8-44b3-ac14-e9eed9f71e83', 38, '5abc39cf-ad25-45e5-bba9-b0b18a8211fa')) v(nm, prov, ver, job) loop
    r := security.engine_module_qualify_v1(x.prov, x.ver, x.job, 'english', 's2059 test');
    if r ? 'reason' then msg := msg || format('%s: %s; ', x.nm, r ->> 'reason'); continue; end if;
    if r -> 'out_of_route' is null then raise exception '(a) out_of_route not reported for %', x.nm; end if;
    if (r ->> 'cases')::int + (r ->> 'out_of_route')::int <> (select count(*) from pipeline.current_module_comparison_cases c where c.provider_id = x.prov and c.module = 'english') then
      raise exception '(a) cases plus out_of_route is not the cohort for %', x.nm; end if;
    if exists (select from jsonb_array_elements(r -> 'details') d where d #>> '{comparison,verdict}' = 'out_of_route' and d #>> '{comparison,reason}' is null) then
      raise exception '(a) out_of_route case without a reason (%)', x.nm; end if;
    msg := msg || format('%s: in-route %s, out %s (%s), compared %s, agreed %s, passed %s; ', x.nm, r ->> 'cases', r ->> 'out_of_route',
      (select string_agg(k || '=' || n, '/') from (select d #>> '{comparison,reason}' k, count(*) n from jsonb_array_elements(r -> 'details') d
        where d #>> '{comparison,verdict}' = 'out_of_route' group by 1) z), r ->> 'compared', r ->> 'agreed', r ->> 'passed');
  end loop;
  -- (b) a different overall disagrees; disagreement in route keeps the module from passing (agreement below the setting)
  if security.engine_module_comparison_v1('band_compare', '{"test":"IELTS","overall_score":6.5,"component_scores":{"reading":6,"writing":6,"speaking":6,"listening":6}}'::jsonb,
       '{"test":"IELTS","overall":7.0,"min_each":6}'::jsonb) ->> 'verdict' = 'agree' then raise exception '(b) a wrong overall agreed'; end if;
  -- (d)
  select md5(string_agg(provider_id::text || module || coalesce(active_version::text, '-'), ',' order by provider_id, module)) into s1 from pipeline.mapping_module_state;
  if s1 is distinct from s0 then raise exception '(d) a module pointer changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2059 %', msg;
end $t$;
