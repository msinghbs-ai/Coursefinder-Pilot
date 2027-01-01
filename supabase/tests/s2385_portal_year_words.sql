-- CF-247 s2385 MainGreen-PortalYearWords, rolled back, as a signed-in person of the Portal.
--   (1) an amount typed with "/year", "/yr", " / year" or "/annum" finds what the same words with "per year" find: the same total, the same words understood, and no programme called "Year";
--   (2) the same with a minimum ("over") and with "k";
--   (3) a slash after anything that is no amount is read as before, a space: a course name, a word ending in k, a school year.
-- A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare u record; base jsonb; r jsonb; p record; n int := 0; v_t text := '';
begin
  for u in select id from auth.users order by created_at loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u.id, 'role', 'authenticated')::text, true);
    exit when coalesce(security.current_role_rank(), 0) >= 2;
  end loop;
  if coalesce(security.current_role_rank(), 0) < 2 then raise exception 'test setup: no signed-in person with a Portal role'; end if;
  for p in select * from (values
      ('Melbourne under $40,000 per year', 'Melbourne under $40,000/year', true), ('Melbourne under $40,000 per year', 'Melbourne under $40,000 / year', true),
      ('Melbourne under $40,000 per year', 'Melbourne under $40,000/yr', true), ('Melbourne under $40,000 per year', 'Melbourne under $40,000/annum', true),
      ('Sydney under 40k per year', 'Sydney under 40k/year', true), ('Nursing over $30,000 per year', 'Nursing over $30,000/year', true),
      ('Sydney under 40000 per year', 'Sydney under 40000/year', true), ('Sydney under 40,000 per year', 'Sydney under 40,000/year', true),
      ('Arts Law Sydney', 'Arts/Law Sydney', false), ('Social work year', 'Social work/year', false), ('Network year', 'Network/year', false), ('grade 10 year 11', 'grade 10/year 11', false)) v(plain, slash, money) loop
    base := public.portal_course_search_v2(jsonb_build_object('q', p.plain)); r := public.portal_course_search_v2(jsonb_build_object('q', p.slash));
    if p.money and coalesce((base->>'exact_total')::int, 0) = 0 then raise exception 'test setup: "%" finds nothing', p.plain; end if;
    if r->>'exact_total' is distinct from base->>'exact_total' or r->'understood' is distinct from base->'understood' then
      raise exception '"%" finds % as %, "%" finds % as %', p.slash, r->>'exact_total', left((r->'understood')::text, 300), p.plain, base->>'exact_total', left((base->'understood')::text, 300); end if;
    if p.money and exists (select 1 from jsonb_array_elements(r->'understood') x where x->>'key' = 'programme' and lower(x->>'label') = 'year') then raise exception '"%" still looks for a programme called Year', p.slash; end if;
    n := n + 1; v_t := v_t || format('%s %s; ', p.slash, r->>'exact_total');
  end loop;
  raise exception 'CF-DBTEST-PASSED s2385: % pairs equal: %', n, v_t;
end $t$;
