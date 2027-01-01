-- Guards: CF-247 s2384 UI-CoverageToCourses (Platform Admin, 1 Jan 2027 09:26; COORD-S1 release 670 section 2). Run after the migration in one transaction, then rolled back.
--   (A) as a signed-in person of rank 3 or above, for every provider together and for four universities alone: the total of the list equals the number of the coverage section (missing, one short, the priority checks) and
--       of the reasons read (each reason) for every field, in both course groups;
--   (B) the pages of one list hold every course once; every course carries the reason asked for; a search narrows the list;
--   (C) one value added by the course editor's own function takes its course off the list, and one added report of the Portal lands in the Reported issues list (rolled back);
--   (D) the time: every provider under 12 s, one university under 3 s; (E) signed out, below rank 3, or a wrong word: refused.
-- Ends with CF-DBTEST-PASSED. No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare v_user uuid; v_low uuid; v_cov jsonb; v_why jsonb; v_rank int; u record; r record; f record; v jsonb; t0 timestamptz; v_ms int; v_all int := 0; v_one int := 0; v_n int := 0; v_ids uuid[]; v_seen uuid[]; v_args jsonb; v_course uuid; v_rep jsonb; v_list jsonb;
  c_fields text[] := array['description','official_link','fees','intakes','entry','english','scholarships']; c_core text[] := array['official_link','fees','intakes'];
begin
  for u in select id from auth.users order by created_at loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u.id, 'role', 'authenticated')::text, true); v_rank := coalesce(security.current_role_rank(), 0);
    if v_rank >= 3 and v_user is null then v_user := u.id; elsif v_rank < 3 and v_low is null then v_low := u.id; end if;
    exit when v_user is not null and v_low is not null;
  end loop;
  if v_user is null then raise exception 's2384: nobody of rank 3 was found'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  v_cov := public.admin_course_delivery_v1('coverage'); v_why := public.admin_coverage_reasons_v1();
  -- (A) what each number says: one row for each group, field, count, reason and set of providers
  for f in
    with c as (select x->>'scope' scope, (x->>'provider_id')::uuid pid, x, w from jsonb_array_elements(v_cov) x join jsonb_array_elements(v_why) w on w->>'scope' = x->>'scope' and w->>'provider_id' = x->>'provider_id'),
    four as (select pid from c where scope = 'international' order by (select count(*) from jsonb_array_elements_text(c.w->'withdrawn') z where z::int > 0) desc, (x->>'courses')::int desc limit 4),
    said as (
      select scope, pid, c_fields[i + 1] field, k.count, k.reason, k.n from c cross join generate_series(0, 6) i cross join lateral (values ('missing', null, (x->>'courses')::int - (x->'filled'->>i)::int), ('one_short', null, (x->'last_gaps'->>i)::int),
        ('missing', 'not_published', (w->'not_published'->>i)::int), ('missing', 'not_fetched', (w->'not_fetched'->>i)::int), ('missing', 'held', (w->'held'->>i)::int), ('missing', 'withdrawn', (w->'withdrawn'->>i)::int)) k(count, reason, n)
      union all select scope, pid, c_core[i + 1], k.count, null, k.n from c cross join generate_series(0, 2) i cross join lateral (values ('priority_missing', (x->>'courses')::int - (x->'core'->>i)::int), ('priority_one_short', (x->'core_last'->>i)::int)) k(count, n))
    select scope, null::uuid pid, field, count, reason, sum(n)::int n from said where (scope = 'international' and (reason is null or field in ('fees', 'intakes'))) or (scope = 'dashboard' and count = 'missing' and reason is null) group by 1, 3, 4, 5
    union all select scope, pid, field, count, reason, n from said where scope = 'international' and pid in (select pid from four)
  loop
    t0 := clock_timestamp();
    v := public.admin_coverage_courses_v1(jsonb_strip_nulls(jsonb_build_object('scope', f.scope, 'field', f.field, 'count', f.count, 'reason', f.reason, 'provider_ids', case when f.pid is not null then jsonb_build_array(f.pid) end, 'limit', 50)));
    v_ms := (extract(epoch from clock_timestamp() - t0) * 1000)::int; v_n := v_n + 1;
    if f.pid is null then v_all := greatest(v_all, v_ms); else v_one := greatest(v_one, v_ms); end if;
    if (v->>'total')::int <> f.n then raise exception '(A) % % % % %: the list has %, the screen says %', f.scope, coalesce(f.pid::text, 'all'), f.field, f.count, coalesce(f.reason, ''), v->>'total', f.n; end if;
    if jsonb_array_length(v->'items') <> least(f.n, 50) or exists (select 1 from jsonb_array_elements(v->'items') x where (f.reason is not null and x->>'reason' <> f.reason) or (f.pid is not null and x->>'provider_id' <> f.pid::text) or coalesce(x->>'course', '') = ''
        or (f.count in ('missing', 'one_short') and x->>'reason' = 'value_held')) then raise exception '(A) % % %: an item does not belong', f.field, f.count, f.reason; end if;
  end loop;
  -- (B) every course once, over the pages, in the largest list of one university
  select (x->>'provider_id')::uuid pid, c_fields[i + 1] field, (x->>'courses')::int - (x->'filled'->>i)::int n into r from jsonb_array_elements(v_cov) x cross join generate_series(0, 6) i where x->>'scope' = 'international' order by 3 desc limit 1;
  v_args := jsonb_build_object('scope', 'international', 'field', r.field, 'provider_ids', jsonb_build_array(r.pid), 'limit', 200); v_seen := '{}';
  for i in 0..((r.n - 1) / 200) loop
    v := public.admin_coverage_courses_v1(v_args || jsonb_build_object('offset', i * 200)); v_seen := v_seen || array(select (x->>'course_id')::uuid from jsonb_array_elements(v->'items') x);
  end loop;
  if cardinality(v_seen) <> r.n or (select count(distinct x) from unnest(v_seen) x) <> r.n then raise exception '(B) % of % courses over the pages', cardinality(v_seen), r.n; end if;
  v := public.admin_coverage_courses_v1(v_args || jsonb_build_object('find', v->'items'->0->>'code'));
  if (v->>'total')::int not between 1 and r.n then raise exception '(B) the search by code: %', v->>'total'; end if;
  -- (C) a value added by the existing editor; the report of the Portal
  select (x->>'provider_id')::uuid into r.pid from jsonb_array_elements(v_cov) x where x->>'scope' = 'international' and (x->>'courses')::int > (x->'filled'->>0)::int order by (x->>'courses')::int - (x->'filled'->>0)::int limit 1;
  v_args := jsonb_build_object('scope', 'international', 'field', 'description', 'provider_ids', jsonb_build_array(r.pid), 'limit', 200);
  v := public.admin_coverage_courses_v1(v_args); v_course := (v->'items'->0->>'course_id')::uuid;
  perform public.admin_course_edit(v_course, 'set_core', '{"field":"description","value":"A description added by hand in a rolled-back test.","reason":"s2384 test"}'::jsonb);
  v_list := public.admin_coverage_courses_v1(v_args);
  if (v_list->>'total')::int <> (v->>'total')::int - 1 or exists (select 1 from jsonb_array_elements(v_list->'items') x where x->>'course_id' = v_course::text) then raise exception '(C) the course stays on the list: % then %', v->>'total', v_list->>'total'; end if;
  if (v->>'can_edit')::boolean is not true then raise exception '(C) can_edit for rank 3'; end if;
  v_rep := public.counsellor_feedback_submit_v1(jsonb_build_object('course_id', v_course, 'issue_categories', jsonb_build_array('intake'), 'notes', 'The value is missing. s2384 test', 'displayed_snapshot', '{"screen":"portal_course_details","problem":"missing"}'::jsonb, 'origin', 'portal', 'idempotency_key', 's2384-test'));
  v_list := public.admin_reported_issues_v1('{"origin":"portal","state":"open"}'::jsonb);
  if v_rep->>'ok' <> 'true' or position(v_rep->>'id' in v_list::text) = 0 then raise exception '(C) the Portal''s report is not in the Reported issues list: %', left(v_list::text, 400); end if;
  -- (E)
  for u in select x from unnest(array['{"scope":"none","field":"fees"}','{"scope":"international","field":"none"}','{"scope":"international","field":"entry","count":"priority_missing"}','{"scope":"international","field":"fees","reason":"none"}','{"scope":"international","field":"fees","provider_ids":["x"]}']) x loop
    begin perform public.admin_coverage_courses_v1(u.x::jsonb); raise exception '(E) not refused: %', u.x; exception when sqlstate '22023' then null; end;
  end loop;
  perform set_config('request.jwt.claims', '{}', true);
  begin perform public.admin_coverage_courses_v1('{"scope":"international","field":"fees"}'); raise exception '(E) signed out: answered'; exception when insufficient_privilege then null; end;
  if v_low is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', v_low, 'role', 'authenticated')::text, true);
    begin perform public.admin_coverage_courses_v1('{"scope":"international","field":"fees"}'); raise exception '(E) below rank 3: answered'; exception when insufficient_privilege then null; end;
  end if;
  if v_all > 12000 or v_one > 3000 then raise exception '(D) slow: every provider % ms, one university % ms', v_all, v_one; end if;
  raise exception 'CF-DBTEST-PASSED s2384: % numbers equal their list; slowest: every provider % ms, one university % ms; % courses read over the pages; a value added takes its course off the list; the Portal report is listed; below rank 3 %', v_n, v_all, v_one, r.n,
    case when v_low is null then 'not found, so not tried' else 'refused' end;
end $t$;
