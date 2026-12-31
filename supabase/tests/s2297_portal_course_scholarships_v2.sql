-- Guards: CF-247 s2297 Portal-StudentCountryScholarships, the server read public.portal_course_scholarships_v2 (COORD-S1 release 472 section 2). Run after its migration in one
-- transaction, then rolled back (scripts/ci/db-test.sh). No temporary objects; nothing is written.
--   (A) signed out it is refused; only authenticated and the service role may run it; an unknown country is refused (22023).
--   (B) no country: exactly v1's answer, with "country": null.
--   (C) a country, on the order's cases (Victoria 080229E for India and Nepal, Federation 117557B for India) and #2608's added case (Queensland 080729G for India and Nepal):
--       the four counts add up to v1's total; the totals are v1's; nothing outside v1's list appears; the order is named, open, check, other; each line's fit agrees with the
--       countries it lists; every line carries its closing date and a list of minimum scores; the counts equal #2608's live reading of 30 Dec 2026 08:31.
-- Ends with CF-DBTEST-PASSED and the counts.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_user uuid; v_max int := security.portal_setting_v1('course_scholarships_max'); c record; v_id uuid; a jsonb; b jsonb; n int; v_seen text := ''; v_bad text;
  v_rank int; v_prev int; it jsonb;
begin
  if has_function_privilege('anon', 'public.portal_course_scholarships_v2(uuid,text)', 'execute') or not has_function_privilege('authenticated', 'public.portal_course_scholarships_v2(uuid,text)', 'execute')
     or not has_function_privilege('service_role', 'public.portal_course_scholarships_v2(uuid,text)', 'execute') then raise exception 's2297 (A): grants are not authenticated and service role only'; end if;
  select id into v_id from catalogue.courses where course_code = '080229E' and lifecycle_status = 'active';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  begin perform public.portal_course_scholarships_v2(v_id, 'IN'); raise exception 's2297 (A): a signed-out call was answered';
  exception when insufficient_privilege then null; end;
  select ur.user_id into v_user from security.user_roles ur join security.roles r on r.code = ur.role_code
   where r.status = 'active' and coalesce(r.access_rank, r.rank) >= 1 and (ur.expires_at is null or ur.expires_at > now()) order by coalesce(r.access_rank, r.rank), ur.user_id limit 1;
  if v_user is null then raise exception 's2297 fixture: no signed-in role'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
  if exists (select 1 from ref.countries where iso_alpha2 = 'QQ') then raise exception 's2297 fixture: QQ is a held country'; end if;
  begin perform public.portal_course_scholarships_v2(v_id, 'QQ'); raise exception 's2297 (A): an unknown country was answered';
  exception when invalid_parameter_value then null; end;

  for c in select * from (values ('080229E', 'IN', 0, 1, 0, 0), ('080229E', 'NP', 0, 1, 0, 0), ('117557B', 'IN', 0, 17, 1, 0),
                                 ('080729G', 'IN', 2, 18, 0, 1), ('080729G', 'NP', 1, 18, 0, 2)) x(code, country, named, open, chk, other) loop
    select id into v_id from catalogue.courses where course_code = c.code and lifecycle_status = 'active';
    if v_id is null then raise exception 's2297 fixture: % is not an active course', c.code; end if;
    a := public.portal_course_scholarships_v1(v_id);
    -- (B)
    if public.portal_course_scholarships_v2(v_id, null) is distinct from a || '{"country": null}'::jsonb
       or public.portal_course_scholarships_v2(v_id, '  ') is distinct from a || '{"country": null}'::jsonb then raise exception 's2297 (B): % without a country is not v1', c.code; end if;
    b := public.portal_course_scholarships_v2(v_id, lower(c.country));
    -- (C)
    if b->>'country' is distinct from c.country then raise exception 's2297 (C): % answers country %', c.code, b->>'country'; end if;
    if (b->'total', b->'provider_total', b->'provider_id', b->'course_intake_years') is distinct from (a->'total', a->'provider_total', a->'provider_id', a->'course_intake_years') then
      raise exception 's2297 (C): % totals differ from v1', c.code; end if;
    if (select sum(value::int) from jsonb_each_text(b->'country_counts')) is distinct from (a->>'total')::int then raise exception 's2297 (C): % counts % do not add up to %', c.code, b->'country_counts', a->>'total'; end if;
    if ((b->'country_counts'->>'named')::int, (b->'country_counts'->>'open')::int, (b->'country_counts'->>'check')::int, (b->'country_counts'->>'other')::int)
       is distinct from (c.named, c.open, c.chk, c.other) then raise exception 's2297 (C): % for % counts %, #2608 read named %, open %, check %, other %', c.code, c.country, b->'country_counts', c.named, c.open, c.chk, c.other; end if;
    n := least((b->'country_counts'->>'named')::int + (b->'country_counts'->>'open')::int + (b->'country_counts'->>'check')::int, v_max) + least((b->'country_counts'->>'other')::int, v_max);
    if jsonb_array_length(b->'items') <> n or (b->>'shown')::int <> n then raise exception 's2297 (C): % shows %, expected %', c.code, jsonb_array_length(b->'items'), n; end if;
    if (a->>'total')::int <= v_max and (select array_agg(e->>'id' order by e->>'id') from jsonb_array_elements(b->'items') e) is distinct from (select array_agg(e->>'id' order by e->>'id') from jsonb_array_elements(a->'items') e) then
      raise exception 's2297 (C): % lists other scholarships than v1', c.code; end if;
    v_prev := 0;
    for it in select e from jsonb_array_elements(b->'items') e loop
      v_rank := array_position(array['named','open','check','other'], it->>'country_fit');
      if v_rank is null or v_rank < v_prev then raise exception 's2297 (C): % out of order at %', c.code, it->>'name'; end if; v_prev := v_rank;
      if not (it ? 'application_close_date') or jsonb_typeof(it->'minimums') <> 'array' or jsonb_typeof(it->'countries') <> 'array' or jsonb_typeof(it->'regions') <> 'array' then
        raise exception 's2297 (C): % line % lacks its closing date or its lists', c.code, it->>'name'; end if;
      v_bad := case it->>'country_fit'
        when 'open' then case when jsonb_array_length(it->'countries') + jsonb_array_length(it->'regions') > 0 then 'open but limited' end
        when 'named' then case when not exists (select 1 from jsonb_array_elements(it->'countries') q where q->>'code' = c.country) and jsonb_array_length(it->'regions') = 0 then 'named without the country' end
        when 'other' then case when jsonb_array_length(it->'countries') = 0 or exists (select 1 from jsonb_array_elements(it->'countries') q where q->>'code' = c.country) then 'other but names the country' end
        when 'check' then case when jsonb_array_length(it->'regions') = 0 then 'check without a region or code' end end;
      if v_bad is not null then raise exception 's2297 (C): % line %: %', c.code, it->>'name', v_bad; end if;
    end loop;
    v_seen := v_seen || format(' %s %s: %s of %s shown, %s;', c.code, c.country, b->>'shown', a->>'total', b->'country_counts');
  end loop;
  raise exception 'CF-DBTEST-PASSED s2297: signed out refused, unknown country refused, no country = v1;%', v_seen;
end $t$;
