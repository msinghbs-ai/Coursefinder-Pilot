-- CF-247 s1770 executed cases. Runs only inside a rolled-back rehearsal after 20261213200000.
create temp table s1770_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare mel uuid := 'de6d32b0-f91b-4dd0-a3da-a542f1aba5f2'; r jsonb; again jsonb; pat text; fit int; total int; nocourse int;
begin
  select v.mapping->>'url_pattern' into pat from pipeline.uni_adapter_mapping_versions v where v.provider_id = mel and v.version = 12;
  r := security.university_run_plan_links_v1(mel);
  select count(*), count(*) filter (where f.url ~* pat), count(*) filter (where f.course_id is null) into total, fit, nocourse
    from pipeline.university_fetch_plans f where f.provider_id = mel and f.kind = 'course' and f.url like '%residency=international%' and f.created_at > now() - interval '1 minute';
  insert into s1770_t values (1, 'Melbourne: each own-host course plan is also planned at its declared international view, inside v12''s pattern, at the same course',
     (r->>'planned_international_views')::int > 0 and total >= (r->>'planned_international_views')::int and fit = total and nocourse = 0,
     r || jsonb_build_object('new_view_plans', total, 'fit_v12_pattern', fit));
  again := security.university_run_plan_links_v1(mel);
  insert into s1770_t values (2, 'a second pass plans nothing new; a view address is not planned again with the query twice',
     (again->>'planned_international_views')::int = 0 and not exists (select 1 from pipeline.university_fetch_plans f where f.provider_id = mel and f.url like '%residency=international%residency=international%'),
     again);
  insert into s1770_t values (3, 'md5 and the qualification page count before fetching', true, jsonb_build_object(
     'links', md5(pg_get_functiondef('security.university_run_plan_links_v1(uuid)'::regprocedure)),
     'mel_v12_pages', security.mapping_qualify_pages_v2(mel, 12)->'count'));
end $t$;
