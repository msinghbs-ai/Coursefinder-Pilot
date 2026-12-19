-- Guards: CF-247 s1962 Engine-CardFeeYearParity (Build-UI FEE-YEAR-CARD-SPEC cases C1-C7, B1-B5). Disposable copies only: never run against the live project.
-- Synthetic tuition options on named courses of the disposable copy; the probe reads search v2 for each.
create temp table s1962_cases(k text, code text, opts jsonb, amt numeric);
insert into s1962_cases values
 ('C1', '050336F', '[{"basis":"indicative_annual","amount":42565,"currency":"AUD","fee_year":2027}]', null),
 ('C2', '065874A', '[{"basis":"annual","amount":40000,"currency":"AUD","fee_year":2026},{"basis":"annual","amount":42000,"currency":"AUD","fee_year":2027}]', null),
 ('C3', '078137E', '[{"basis":"annual","amount":40000,"currency":"AUD","fee_year":2026},{"basis":"indicative_annual","amount":42000,"currency":"AUD","fee_year":2027}]', null),
 ('C4', '077744A', '[{"basis":"annual","amount":42000,"currency":"AUD","fee_year":2027}]', null),
 ('C5', '003691K', '[]', 41000),
 ('C6', '121378D', '[{"basis":"total","amount":120000,"currency":"AUD","fee_year":2027}]', null),
 ('B5', '094977J', '[{"basis":"annual","amount":40000,"currency":"AUD","fee_year":2026},{"basis":"annual","amount":47000,"currency":"AUD","fee_year":2027}]', null);
update search.course_documents d set provider_tuition_options = c.opts, provider_annual_tuition_amount = c.amt, provider_annual_tuition_currency = 'AUD'
  from s1962_cases c where d.course_code = c.code;
select k, code,
  catalogue.portal_course_search_v2(jsonb_build_object('q', code, 'scope', 'all'))->'exact'->0->'fee' as fee_no_year,
  catalogue.portal_course_search_v2(jsonb_build_object('q', code || ' 2027 fee', 'scope', 'all'))->'exact'->0->'fee' as fee_2027,
  jsonb_array_length(coalesce(catalogue.portal_course_search_v2(jsonb_build_object('q', code || ' under $45,000', 'scope', 'all'))->'exact', '[]')) as under_45k
  from s1962_cases order by k;
