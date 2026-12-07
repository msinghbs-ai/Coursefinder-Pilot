-- CF-247 s1766 integration fixture (COORD-20261207-355, D79). Run by scripts/ci/db-test.sh inside one transaction that always ends in an
-- exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: Website v2 course 114557D (a 2026 fee, no 2027 fee): tuition keeps every existing field and value and adds year_status previous_year,
--     year_label "2026 fee, <ry> not yet published" and reporting_year; it equals the v3 tuition.
-- T2: a course with a reporting-year fee shows year_status current and no label.
-- T3: intakes: an intake with a numeric year gets year_status; an intake with no year is unchanged (no key added).
-- T4: Zoho v2 lookup 114557D: fee_used adds the three fields and keeps its existing ones; its intakes follow T3.
-- T5: the consumer API baseline was re-taken with the D79 reason.
-- T6: Zoho v2 course 114557D (zoho-api-v2) carries the same tuition label as Website v2.

do $t$
declare v_ry int := security.d74_reporting_year_v1(); w jsonb; w3 jsonb; z jsonb; v_code text; x jsonb; v_old text[] := array['amount','currency','basis','basis_label','source','year','annual_amount','annual_is_derived'];
begin
  w := public.website_v2_course('114557D')->'item'->'tuition';
  if (w->>'year')::int <> v_ry - 1 then raise exception 'T1.0 fixture course 114557D no longer has a % fee (%)', v_ry - 1, w; end if;
  if not (w ?& v_old) or (w->>'amount')::numeric <> 12333.33 or w->>'source' <> 'provider_current' or w->>'basis' <> 'annual' then raise exception 'T1.1 existing fields changed: %', w; end if;
  if w->>'year_status' is distinct from 'previous_year' or w->>'year_label' is distinct from (v_ry - 1) || ' fee, ' || v_ry || ' not yet published' or (w->>'reporting_year')::int <> v_ry then
    raise exception 'T1.2 %', w; end if;
  w3 := public.website_v3_course('114557D')->'item'->'tuition';
  if w is distinct from w3 then raise exception 'T1.3 v2 % differs from v3 %', w, w3; end if;

  select d.course_code into v_code from search.course_documents d
    join catalogue.course_fees f on f.course_id = d.course_id and f.status = 'active' and f.fee_year = v_ry and f.fee_type = 'provider_current_tuition' and f.basis = 'annual'
   where d.course_code is not null and (api.website_v2_latest_fee(d.provider_tuition_options)->>'fee_year')::int = v_ry order by d.course_code limit 1;
  w := public.website_v2_course(v_code)->'item'->'tuition';
  if w->>'year_status' is distinct from 'current' or w->'year_label' <> 'null'::jsonb then raise exception 'T2 % %', v_code, w; end if;

  select d.course_code into v_code from search.course_documents d
   where d.course_code is not null and exists (select from jsonb_array_elements(coalesce(d.intake_options, '[]'::jsonb)) e where jsonb_typeof(e->'year') = 'number')
   order by d.course_code limit 1;
  for x in select e from jsonb_array_elements(public.website_v2_course(v_code)->'item'->'intakes') e loop
    if jsonb_typeof(x->'year') = 'number' and x->>'year_status' is distinct from (case when (x->>'year')::int < v_ry then 'previous_year' else 'current' end) then raise exception 'T3.1 % %', v_code, x; end if;
    if jsonb_typeof(x->'year') <> 'number' and x ? 'year_status' then raise exception 'T3.2 key added to a yearless intake %', x; end if;
  end loop;
  for x in select e from jsonb_array_elements(public.website_v2_course('114557D')->'item'->'intakes') e loop
    if x ? 'year_status' then raise exception 'T3.3 key added to a yearless intake %', x; end if;
  end loop;

  z := api.zoho_course_lookup_v1('114557D')->'item';
  if z->'fee_used'->>'year_status' is distinct from 'previous_year' or (z->'fee_used'->>'reporting_year')::int <> v_ry
     or z->'fee_used'->>'source' <> 'page' or (z->'fee_used'->>'per_year')::numeric <> 12333.33 or z->'fee_used'->>'rule' <> 'rule_2' then raise exception 'T4.1 %', z->'fee_used'; end if;
  for x in select e from jsonb_array_elements(z->'intakes') e loop
    if jsonb_typeof(x->'year') <> 'number' and x ? 'year_status' then raise exception 'T4.2 key added to a yearless Zoho intake %', x; end if;
  end loop;
  for x in select e from jsonb_array_elements(api.zoho_course_lookup_v1(v_code)->'item'->'intakes') e loop
    if jsonb_typeof(x->'year') = 'number' and not x ? 'year_status' then raise exception 'T4.3 Zoho intake without year_status %', x; end if;
  end loop;

  z := public.zoho_v2_course('114557D')->'item';
  if z->'tuition' is distinct from public.website_v2_course('114557D')->'item'->'tuition' or z->'tuition'->>'year_status' is distinct from 'previous_year' then
    raise exception 'T6 Zoho v2 course tuition %', z->'tuition'; end if;
  if not exists (select from pipeline.consumer_api_baseline b where b.reason like 'D79, Platform Admin 07 Dec 2026 11:19 AEDT%') then raise exception 'T5 baseline not re-taken'; end if;
end $t$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1766 (T1 v2 label additive and equal to v3, T2 current, T3 intakes, T4 Zoho v2, T5 baseline, T6 Zoho v2 course)'; end $done$;
