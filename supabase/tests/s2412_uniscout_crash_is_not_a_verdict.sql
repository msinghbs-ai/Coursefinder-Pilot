-- Guards: CF-247 s2412 UniScout-CrashIsNotAVerdict (PA-2027-01-02-2216; engine test 2). Run after its own migration, then rolled back. Institutions are picked at run time: one in each of three countries whose newest profile was
-- left open on the plain page by a run that has ended, and one that has no profile at all.
--   (A) before its next run the profile is closed by the existing route, as the next run does first; the plain page is then still to be tried;
--   (B) a profile with a verdict that failed on this view: the view is skipped; a verdict on another view, or one older than the setting's days, does not count;
--   (C) an institution without a profile: the first view of the list;
--   (D) a whole run on stored pages gives its verdict with the view it was given on, and that one counts.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No site is asked. No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare x record; v_cand jsonb; v_n integer := 0; v_cc text[] := '{}'; v_id uuid; v_free uuid; v_first jsonb; v_run uuid; r jsonb; v_prof pipeline.university_profiles; v_pages jsonb;
begin
  update pipeline.platform_toolset_settings set value = '[{"type": "none"}]' where toolset_key = 'pipeline' and key = 'uniscout.view_candidates';  -- test only: rolled back
  v_first := '{"type": "none"}';
  for x in select distinct on (k.iso_alpha2) u.provider_id, u.id, k.iso_alpha2 cc from (select distinct on (q.provider_id) q.* from pipeline.university_profiles q order by q.provider_id, q.version desc) u join pipeline.university_runs n on n.id = u.run_id and n.state in ('done', 'failed', 'refused')
             join catalogue.providers p on p.id = u.provider_id and p.lifecycle_status = 'active' join ref.countries k on k.id = p.country_id and k.iso_alpha2 in ('AU', 'NZ', 'CA')
            where u.state = 'probing' and u.profile #> '{probe,candidate}' = v_first
              and not exists (select 1 from pipeline.university_profiles z where z.provider_id = u.provider_id and z.state = 'failed') order by k.iso_alpha2, md5(u.id::text) loop
    -- (A)
    perform security.uniscout_profile_close_ended_v1(x.provider_id, true, true);
    if (select z.state from pipeline.university_profiles z where z.id = x.id) <> 'failed' then raise exception '(A) % is not closed', x.cc; end if;
    if security.uniscout_view_candidate_v1(x.provider_id) is distinct from v_first then raise exception '(A) %: our own crash counts as a verdict', x.cc; end if;
    -- (B)
    insert into pipeline.university_profiles (provider_id, version, state, run_id, reason, profile) select z.provider_id, (select max(w.version) + 1 from pipeline.university_profiles w where w.provider_id = z.provider_id), 'failed', z.run_id, 's2412 test',
      jsonb_build_object('probe', jsonb_build_object('candidate', '{"type": "query"}'::jsonb, 'passed', false)) from pipeline.university_profiles z where z.id = x.id returning id into v_id;
    if security.uniscout_view_candidate_v1(x.provider_id) is distinct from v_first then raise exception '(B) %: a verdict on another view counts', x.cc; end if;
    update pipeline.university_profiles set profile = jsonb_build_object('probe', jsonb_build_object('candidate', v_first, 'passed', false)) where id = v_id;
    if security.uniscout_view_candidate_v1(x.provider_id) is not null then raise exception '(B) %: a view that was judged and failed is tried again', x.cc; end if;
    update pipeline.university_profiles set created_at = now() - interval '400 days' where id = v_id;
    if security.uniscout_view_candidate_v1(x.provider_id) is distinct from v_first then raise exception '(B) %: an old verdict still counts', x.cc; end if;
    v_cc := v_cc || x.cc::text;
  end loop;
  if cardinality(v_cc) < 2 then raise exception 's2412 setup: % countries', v_cc; end if;

  -- (C)
  select p.id into v_free from catalogue.providers p where p.lifecycle_status = 'active' and not exists (select 1 from pipeline.university_profiles u where u.provider_id = p.id) limit 1;
  if v_free is not null and security.uniscout_view_candidate_v1(v_free) is distinct from v_first then raise exception '(C) an institution without a profile'; end if;

  -- (D) a judged profile of today's kind is judged again on its stored pages
  for x in select u.* from pipeline.university_profiles u where u.state = 'failed' and jsonb_typeof(u.profile #> '{probe,passed}') = 'boolean' and u.profile #>> '{international_view,proven_by}' = 'uniscout_probe'
              and not exists (select 1 from jsonb_array_elements(u.profile #> '{probe,pages}') e where e->>'evidence_id' is null) order by u.created_at desc limit 5 loop
    select jsonb_agg(jsonb_build_object('course_id', e->'course_id', 'view_url', e->'view_url', 'crawl_id', (select g.crawl_id from pipeline.ondemand_crawl_pages g where g.evidence_id = (e->>'evidence_id')::uuid order by g.stored_at desc limit 1))) into v_pages from jsonb_array_elements(x.profile #> '{probe,pages}') e;
    continue when v_pages is null or exists (select 1 from jsonb_array_elements(v_pages) e where e->>'crawl_id' is null);
    update pipeline.university_profiles z set state = 'probing', version = (select max(w.version) + 1 from pipeline.university_profiles w where w.provider_id = x.provider_id), profile = profile || jsonb_build_object('probe', jsonb_build_object('pages', v_pages, 'candidate', v_first)) where id = x.id;
    r := security.uniscout_stage_v1(x.run_id, 'uniscout', '{}');
    select * into v_prof from pipeline.university_profiles where id = x.id;
    continue when v_prof.state = 'probing';  -- its page text is not at hand
    if v_prof.profile #> '{probe,candidate}' is distinct from v_first or jsonb_typeof(v_prof.profile #> '{probe,passed}') <> 'boolean' then raise exception '(D) the verdict does not name its view: %', v_prof.profile->'probe'; end if;
    update pipeline.university_profiles set created_at = now() where id = x.id;
    if v_prof.state = 'failed' and security.uniscout_view_candidate_v1(x.provider_id) is not null then raise exception '(D) the verdict does not count'; end if;
    v_n := v_n + 1; exit;
  end loop;
  if v_n = 0 then raise exception 's2412 setup: no stored probe to judge again'; end if;
  raise exception 'CF-DBTEST-PASSED s2412: % : a run that ended is no verdict; a judged view counts; a stored probe judged again names its view', array_to_string(v_cc, ',');
end $t$;
