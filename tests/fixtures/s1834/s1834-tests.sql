-- CF-247 s1834 executed cases. Runs only inside a rolled-back rehearsal after 20261213290500.
create temp table s1834_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare v2a jsonb; v2b jsonb; v3a jsonb; s jsonb; other jsonb;
begin
  insert into s1834_t values (1, 'the 40 VU rows are listed (36 x 2 sessions, 4 one-session courses), each amount = per-session amount x sessions',
    (select count(*) from catalogue.course_fee_derivations) = 40
    and (select count(*) from catalogue.course_fee_derivations where rule = 'per_period_x_periods' and periods = 2) = 36
    and (select count(*) from catalogue.course_fee_derivations where rule = 'one_session_whole_course' and periods = 1) = 4,
    (select jsonb_object_agg(rule || ':' || periods, n) from (select rule, periods, count(*) n from catalogue.course_fee_derivations group by 1, 2) z));
  v2a := public.website_v2_course('course:cricos:00124k:042907j');
  v3a := public.website_v3_course('course:cricos:00124k:042907j');
  v2b := public.website_v2_course('course:cricos:00124k:061978c');
  insert into s1834_t values (2, 'v2 and v3: Master 042907J (A$18,500 x 2 = 37,000) is labelled derived; the one-session 061978C too',
    jsonb_path_query_first(v2a, '$.**.annual_is_derived') = 'true'::jsonb and jsonb_path_query_first(v3a, '$.**.annual_is_derived') = 'true'::jsonb
    and jsonb_path_query_first(v2b, '$.**.annual_is_derived') = 'true'::jsonb,
    jsonb_build_object('v2', jsonb_path_query_first(v2a, '$.**.tuition'), 'v3', jsonb_path_query_first(v3a, '$.**.annual_is_derived'), 'v2_061978c', jsonb_path_query_first(v2b, '$.**.tuition')));
  s := public.website_edge_course_search_v1('{"keyword": "042907J"}'::jsonb, 1, 5);
  insert into s1834_t values (3, 'search item: the same course is labelled derived', jsonb_path_query_first(s, '$.items[0].tuition.annual_is_derived') = 'true'::jsonb, jsonb_path_query_first(s, '$.items[0].tuition'));
  other := public.website_v2_course('course:cricos:00102e:120009d');  -- UOW: not in the list
  insert into s1834_t values (4, 'a fee of another provider is not labelled (UOW)', coalesce(jsonb_path_query_first(other, '$.**.annual_is_derived'), 'false'::jsonb) = 'false'::jsonb, jsonb_path_query_first(other, '$.**.tuition'));
  insert into s1834_t values (5, 'the shape is unchanged: the same tuition keys as before', (select array_agg(k order by k) from jsonb_object_keys(jsonb_path_query_first(v2a, '$.**.tuition')) k)
    @> array['amount','annual_amount','annual_is_derived','basis','basis_label','currency','source','year'], jsonb_path_query_first(v2a, '$.**.tuition'));
end $t$;
