-- CF-247 s1766 (COORD-20261207-355, Decision D79): Website v2 and Zoho v2 label an earlier-year fee or intake, additively.
-- Consumer API change approved: Platform Admin, 07 Dec 2026 11:19 AEDT (D79), additive previous-year label in v2 and Zoho v2 for fees and intakes
--   s1764 labelled earlier-year fees and intakes in the Admin, Website v3 and Zoho v3, and held the frozen v2 surfaces (HELD:G3, S2DEVC-026).
--   The Platform Admin chose option 2: add the same fields to Website v2 and Zoho v2. Nothing is renamed, retyped or removed, and no existing
--   value changes. The fields are added beside the existing ones:
--     - Website v2, course and search items (api.website_v2_tuition, api.website_v2_course_item): tuition gets year_status ("previous_year"
--       or "current"), year_label ("2026 fee, 2027 not yet published") and reporting_year; each intake with a numeric year gets year_status.
--     - Zoho v2, course lookup and search (security.course_fee_used_v1, api.zoho_course_lookup_v1): fee_used, when it is the course page fee
--       with a year, gets year_status, year_label and reporting_year; each intake with a numeric year gets year_status.
--   The values come from security.course_year_status_v1 (s1764): the reporting year is the Melbourne year plus d74.intake_reporting_year_ahead.
--   Two small SECURITY DEFINER wrappers make them readable from the invoker-rights api functions.
--   The consumer API baseline is re-taken in this migration (security.consumer_api_rebaseline_v1). The edge functions are unchanged, so
--   tests/uat/consumer-api-baseline.json keeps its file hashes.
-- Replaces: four exact lines (api.website_v2_tuition's closing object, api.website_v2_course_item's intake object, security.course_fee_used_v1's
--           page-fee return, api.zoho_course_lookup_v1's intakes), each found once.
-- Retires: an earlier-year fee or intake in Website v2 and Zoho v2 with no "not yet published" label.
-- Two new functions. No table, column, setting or job. Nothing dropped or deleted.

create function security.consumer_year_status_v1(p_year integer, p_kind text default 'fee') returns jsonb
language sql stable security definer set search_path='' as $fn$
  select security.course_year_status_v1(p_year, p_kind)
$fn$;
comment on function security.consumer_year_status_v1(integer, text) is
  'CF-247 s1766 (D79): year_status, year_label and reporting_year of a fee or intake year, readable from the consumer api functions (wraps security.course_year_status_v1).';
revoke all on function security.consumer_year_status_v1(integer, text) from public;
grant execute on function security.consumer_year_status_v1(integer, text) to anon, authenticated, service_role;

create function security.consumer_intake_year_status_v1(p_year jsonb) returns jsonb
language sql stable security definer set search_path='' as $fn$
  select case when jsonb_typeof(p_year) = 'number'
              then jsonb_build_object('year_status', security.course_year_status_v1((p_year #>> '{}')::numeric::integer, 'intake')->'year_status')
              else '{}'::jsonb end
$fn$;
comment on function security.consumer_intake_year_status_v1(jsonb) is
  'CF-247 s1766 (D79): {"year_status": ...} for an intake whose year is a number, else {} (nothing added).';
revoke all on function security.consumer_intake_year_status_v1(jsonb) from public;
grant execute on function security.consumer_intake_year_status_v1(jsonb) to anon, authenticated, service_role;

do $dlabel$
declare
  r record;
begin
  for r in select * from (values
    ('api.website_v2_tuition(search.course_documents)',
     $o$    'annual_is_derived', (t.basis = 'course_total' and coalesce((select weeks from w),0) >= 52)) end$o$,
     $n$    'annual_is_derived', (t.basis = 'course_total' and coalesce((select weeks from w),0) >= 52))
    || security.consumer_year_status_v1(t.fee_year, 'fee') end  -- s1766 (D79): additive previous-year label$n$),
    ('api.website_v2_course_item(uuid,text[],text[])',
     $o$'start_date', i->'start_date', 'application_deadline', i->'application_deadline'))$o$,
     $n$'start_date', i->'start_date', 'application_deadline', i->'application_deadline') || security.consumer_intake_year_status_v1(i->'year'))$n$),
    ('security.course_fee_used_v1(uuid)',
     $o$                     else 'The provider''s own course page gives this fee' || coalesce(' for ' || pg.fee_year, '') || ' and its evidence is captured, so it is used over the CRICOS registered fee (Rule 2).' end);$o$,
     $n$                     else 'The provider''s own course page gives this fee' || coalesce(' for ' || pg.fee_year, '') || ' and its evidence is captured, so it is used over the CRICOS registered fee (Rule 2).' end)
      || case when pg.fee_year is not null then security.course_year_status_v1(pg.fee_year, 'fee') else '{}'::jsonb end;  -- s1766 (D79)$n$),
    ('api.zoho_course_lookup_v1(text)',
     $o$      'intakes',coalesce(intake_options,'[]'::jsonb),$o$,
     $n$      'intakes',(select coalesce(jsonb_agg(case when jsonb_typeof(e) = 'object' then e || security.consumer_intake_year_status_v1(e->'year') else e end order by o), '[]'::jsonb)
                   from jsonb_array_elements(coalesce(intake_options,'[]'::jsonb)) with ordinality x(e, o)),  -- s1766 (D79)$n$)
  ) v(fn, o, n) loop
    declare d text := pg_get_functiondef(r.fn::regprocedure);
    begin
      if (length(d) - length(replace(d, r.o, ''))) / length(r.o) <> 1 then raise exception 's1766: % is not as expected', r.fn; end if;
      execute replace(d, r.o, r.n);
    end;
  end loop;
end $dlabel$;

select security.consumer_api_rebaseline_v1('D79, Platform Admin 07 Dec 2026 11:19 AEDT: additive previous-year label (year_status, year_label, reporting_year) in Website v2 and Zoho v2 (CF-247 s1766)');
