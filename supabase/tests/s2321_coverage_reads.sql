-- Guards: CF-247 s2321, the reads of UI-CompletenessReasons and UI-UniversityClaims (COORD-S1 release 519 section 2). Run after the migration in one transaction, then rolled back.
--   (A) as a signed-in person of rank 3 or above: one row for every row of the coverage section, the same courses, and missing = courses minus filled in all seven fields;
--   (B) the four reasons add up to missing in every row and field; the two "part of" counts are never larger than their whole; no count where the outcome is not recorded; one time, one row count;
--   (C) the time of the read: from disk under 15 s, then from memory under 6 s (its own limit is 20 s); (D) signed out, or below rank 3: refused, both reads;
--   (E) claims: opened, asked again (the same), a second lane, closed with an outcome, closed again (refused), an unknown provider and an empty lane (refused); the read shows the open ones only.
-- Ends with CF-DBTEST-PASSED. No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare v_user uuid; v_low uuid; v_cov jsonb; v_why jsonb; t0 timestamptz; v_ms int[] := '{}'; n int; v_bad text; v_p uuid; v_a jsonb; v_b jsonb; v_c jsonb; v_list jsonb; v_sum text; v_msg text; v_rank int; u record;
begin
  -- a real person of each kind, found by their rank as the reads find it
  for u in select id from auth.users order by created_at loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u.id, 'role', 'authenticated')::text, true); v_rank := coalesce(security.current_role_rank(), 0);
    if v_rank >= 3 and v_user is null then v_user := u.id; elsif v_rank < 3 and v_low is null then v_low := u.id; end if;
    exit when v_user is not null and v_low is not null;
  end loop;
  if v_user is null then raise exception 's2321: nobody of rank 3 was found'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  v_cov := public.admin_course_delivery_v1('coverage');
  for n in 1..2 loop t0 := clock_timestamp(); v_why := public.admin_coverage_reasons_v1(); v_ms := v_ms || (extract(epoch from clock_timestamp() - t0) * 1000)::int; end loop;
  if jsonb_array_length(v_why) = 0 or jsonb_array_length(v_why) <> jsonb_array_length(v_cov) then raise exception '(A) % rows for % of the section', jsonb_array_length(v_why), jsonb_array_length(v_cov); end if;
  select string_agg(c->>'scope' || ' ' || (c->>'provider_id') || ' field ' || i, '; ') into v_bad from jsonb_array_elements(v_cov) c cross join generate_series(0, 6) i
    left join jsonb_array_elements(v_why) w on w->>'scope' = c->>'scope' and w->>'provider_id' = c->>'provider_id'
   where w is null or w->'courses' is distinct from c->'courses' or w->'yr' is distinct from c->'yr' or (w->'missing'->>i)::int is distinct from (c->>'courses')::int - (c->'filled'->>i)::int;
  if v_bad is not null then raise exception '(A) differs from the section: %', left(v_bad, 700); end if;
  select string_agg(w->>'scope' || ' ' || (w->>'provider_id') || ' field ' || i, '; ') into v_bad from jsonb_array_elements(v_why) w cross join generate_series(0, 6) i
   where (w->'not_published'->>i)::int + (w->'held'->>i)::int + (w->'withdrawn'->>i)::int + (w->'not_fetched'->>i)::int <> (w->'missing'->>i)::int
      or (w->'not_published_check_again'->>i)::int > (w->'not_published'->>i)::int or (w->'not_fetched_page_stored'->>i)::int > (w->'not_fetched'->>i)::int
      or (not (w->'not_published_recorded'->>i)::boolean and (w->'not_published'->>i)::int > 0) or (w->>'report_rows')::int <> jsonb_array_length(v_why) or w->>'measured_at' <> v_why->0->>'measured_at'
      or ((w->>'oldest_not_published_check') is null) is distinct from ((select sum(x::int) from jsonb_array_elements_text(w->'not_published') x) = 0);
  if v_bad is not null then raise exception '(B) does not add up: %', left(v_bad, 700); end if;
  select string_agg(format('%s: missing %s, not published %s (check again %s), held %s, withdrawn %s, not fetched %s (page stored %s)', (array['description','link','fees','starts','entry','english','scholarships'])[i + 1], a, b, c, d, e, f, g), '; ' order by i) into v_sum
    from (select i, sum((w->'missing'->>i)::int) a, sum((w->'not_published'->>i)::int) b, sum((w->'not_published_check_again'->>i)::int) c, sum((w->'held'->>i)::int) d, sum((w->'withdrawn'->>i)::int) e, sum((w->'not_fetched'->>i)::int) f, sum((w->'not_fetched_page_stored'->>i)::int) g
            from jsonb_array_elements(v_why) w cross join generate_series(0, 6) i where w->>'scope' = 'international' group by i) z;
  -- (E)
  select (v_cov->0->>'provider_id')::uuid into v_p;
  v_a := security.university_claim_open_v1(v_p, ' Lane one ', 'Fees'); v_b := security.university_claim_open_v1(v_p, 'lane ONE', 'fees'); v_c := security.university_claim_open_v1(v_p, 'Lane two', 'English');
  if v_a->'opened' is distinct from 'true'::jsonb or v_b->'opened' is distinct from 'false'::jsonb or v_b->'claim_id' is distinct from v_a->'claim_id' or v_c->'opened' is distinct from 'true'::jsonb then raise exception '(E) opening: % % %', v_a, v_b, v_c; end if;
  v_list := public.admin_university_claims_v1();
  if jsonb_array_length(v_list) <> 2 or v_list->0->>'lane' <> 'Lane one' or v_list->0->>'provider_id' <> v_p::text or (select count(*) from jsonb_object_keys(v_list->0)) <> 4 then raise exception '(E) the read: %', v_list; end if;
  perform security.university_claim_close_v1((v_a->>'claim_id')::bigint, 'closed');
  v_list := public.admin_university_claims_v1();
  if jsonb_array_length(v_list) <> 1 or v_list->0->>'lane' <> 'Lane two' then raise exception '(E) after closing: %', v_list; end if;
  begin perform security.university_claim_close_v1((v_a->>'claim_id')::bigint, 'again'); raise exception 'not refused'; exception when sqlstate '22023' then null; end;
  begin perform security.university_claim_open_v1(gen_random_uuid(), 'Lane', 'Fees'); raise exception 'not refused'; exception when sqlstate '22023' then null; end;
  begin perform security.university_claim_open_v1(v_p, ' ', 'Fees'); raise exception 'not refused'; exception when sqlstate '22023' then null; end;
  if (security.university_claim_open_v1(v_p, 'Lane one', 'Fees'))->'opened' is distinct from 'true'::jsonb then raise exception '(E) a closed claim cannot be taken again'; end if;
  -- (D)
  perform set_config('request.jwt.claims', '{}', true);
  begin perform public.admin_coverage_reasons_v1(); raise exception '(D) signed out: the reasons answered'; exception when insufficient_privilege then null; end;
  begin perform public.admin_university_claims_v1(); raise exception '(D) signed out: the claims answered'; exception when insufficient_privilege then null; end;
  if v_low is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', v_low, 'role', 'authenticated')::text, true);
    begin perform public.admin_coverage_reasons_v1(); raise exception '(D) below rank 3: the reasons answered'; exception when insufficient_privilege then null; end;
    begin perform public.admin_university_claims_v1(); raise exception '(D) below rank 3: the claims answered'; exception when insufficient_privilege then null; end;
  end if;
  if v_ms[1] > 15000 or v_ms[2] > 6000 then raise exception '(C) the reads take % ms; the aim is 15000 from disk and 6000 from memory', v_ms; end if;
  raise exception 'CF-DBTEST-PASSED s2321: % rows equal the section, all add up; % ms (two reads); a person below rank 3 %; international courses: %', jsonb_array_length(v_why), v_ms,
    case when v_low is null then 'not found, so not tried' else 'refused' end, v_sum;
end $t$;
