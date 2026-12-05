-- CF-247 s1675 executed cases. Runs only inside a rolled-back rehearsal after 20261213108000. Every run, capture row and evidence here rolls back.
create temp table s1675_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare mon uuid := '543b87b8-f0dd-4bc7-80d6-76252cfaabec'; csu uuid; r jsonb; v_id uuid := gen_random_uuid(); v_ver int;
begin
  -- 1 the Monash gate counts a shared bound address for every course bound to it
  update pipeline.university_runs set state = 'failed', ended_at = now() where provider_id = mon and state in ('mapping', 'planned');
  r := security.university_run_start_v1(mon, 's1675 rolled-back test');
  insert into s1675_t values (1, 'shared bound addresses count for every course (on_host_in_pattern_not_planned falls to 0)',
    (r->'gate'->'unplanned_by_reason'->>'on_host_in_pattern_not_planned')::int = 0, r->'gate');
  -- 2 a redirect target on the provider's hosts is recorded and the page stored at it; another host is refused
  select id into csu from catalogue.providers where website ilike '%csu.edu.au%' limit 1;
  insert into pipeline.ondemand_crawls (id, provider_id, mapping_version, reservation_key, include_paths, page_limit, page_url, page_read, state, reason, requested_via, firecrawl_job_id)
  values (v_id, csu, 0, 's1675-test:' || v_id, '{}', 1, 'https://study.csu.edu.au/international/apply/course-entry-requirements', 'direct_first', 'running', 's1675 test', 'claude_session', 'page:' || v_id || ':direct');
  r := public.svc_ondemand_crawl_redirect_v1(v_id, 'https://evil.example.com/x');
  insert into s1675_t values (2, 'a redirect to another host is not recorded', r->>'code' = 'NOT_A_PROVIDER_HOST', r);
  r := public.svc_ondemand_crawl_redirect_v1(v_id, 'https://study.csu.edu.au/international/entry-requirements');
  r := r || jsonb_build_object('page', public.svc_ondemand_crawl_page_v1('page:' || v_id || ':direct', 'https://study.csu.edu.au/international/entry-requirements', 'layer2/AU/test/s1675.html.gz', repeat('a', 64)));
  insert into s1675_t values (3, 'a redirect on the provider host is recorded and the page is kept at the final address',
    (r->>'ok')::boolean and (r->'page'->>'ok')::boolean and (select redirected_to from pipeline.ondemand_crawls where id = v_id) = 'https://study.csu.edu.au/international/entry-requirements', r);
  -- 4 a sample_only pass needs enough pages (Monash's 6-page job against its pattern's page list)
  select max(version) into v_ver from pipeline.uni_adapter_mapping_versions where provider_id = mon and mapping->>'url_pattern' is not null;
  r := security.uni_adapter_mapping_qualify_v2(mon, v_ver, '6a7ba7b0-e57f-4b47-ac9b-b452d2b81417', 's1675 rolled-back test', 'sample_only');
  insert into s1675_t values (4, 'sample_only on too few pages is not a pass (sample_too_small)', jsonb_typeof(r->'sample_too_small') = 'object' and not (r->'modules_passed' ? 'intakes'),
    jsonb_build_object('sample_too_small', r->'sample_too_small', 'passed', r->'passed'));
  insert into s1675_t values (5, 'capture passes the provider hosts; md5s', pg_get_functiondef('security.ondemand_page_capture_v1(uuid,text,text,text,text)'::regprocedure) like '%''hosts'', to_jsonb(security.provider_hosts_v1(p_provider))%',
    jsonb_build_object('gate', md5(pg_get_functiondef('security.university_run_plan_gate_v1(uuid)'::regprocedure)),
                       'capture', md5(pg_get_functiondef('security.ondemand_page_capture_v1(uuid,text,text,text,text)'::regprocedure)),
                       'page', md5(pg_get_functiondef('public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure)),
                       'redirect', md5(pg_get_functiondef('public.svc_ondemand_crawl_redirect_v1(uuid,text)'::regprocedure)),
                       'qualify_v2', md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure))));
end $t$;
