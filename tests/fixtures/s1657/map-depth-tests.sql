-- CF-247 s1657 executed cases. Runs only inside a rolled-back rehearsal after 20261213101500. Every map, plan and run here rolls back; no request leaves.
create temp table s1657_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare mon uuid := '543b87b8-f0dd-4bc7-80d6-76252cfaabec'; r jsonb; s jsonb; v_run uuid; v_pm uuid; ok boolean; v_urls text[]; g jsonb;
begin
  update pipeline.university_runs set state = 'failed', ended_at = now() where provider_id = mon and state in ('mapping', 'planned');  -- rolled back: frees the university for the case
  -- 1 a Monash run maps the website root and the course area from the active mapping (/study/), one map each
  r := security.university_run_start_v1(mon, 's1657 rolled-back test');
  v_run := (r->>'run')::uuid;
  select (x->>'map_id')::uuid into v_pm from jsonb_array_elements(r->'maps') x where x->>'url' like '%/study' and x->>'state' = 'starting' limit 1;
  insert into s1657_t values (1, 'run: the website root and the course-area path /study/ are mapped', r->'course_paths' = '["/study/"]'::jsonb
    and jsonb_array_length(r->'maps') = 2 and v_pm is not null, r - 'modules');
  -- 2 the course-area answer: Monash's own course pages planned by code within the mapping's pattern; a study-abroad page is not a course page
  v_urls := array(select distinct e.source_url from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e on e.id = g.evidence_id join catalogue.courses c on c.id = g.course_id
                   where c.provider_id = mon and g.status = 'bound' and e.source_url ~* 'monash\.edu/study/') || array['https://www.monash.edu/study/study-abroad/inbound/study-options'];
  s := public.svc_ondemand_site_map_store_v1(v_pm, v_urls, 1, null);
  g := (select report->'plan_gate' from pipeline.university_runs where id = v_run);
  insert into s1657_t values (2, 'course-area plan by the mapping pattern; no study-abroad course page; the gate decides once every map answered',
    (s->>'ok')::boolean and not exists (select 1 from pipeline.university_fetch_plans f where f.provider_id = mon and f.kind = 'course' and f.url like '%study-abroad%' and f.map_id = v_pm)
    and jsonb_typeof(g) = 'object'
    and (select state from pipeline.university_runs where id = v_run) = case when (g->>'passed')::boolean then 'planned' else 'failed' end,
    s || jsonb_build_object('gate', g, 'urls', cardinality(v_urls)));
  -- 3 a host that is not the provider's own is refused
  ok := false; begin perform security.ondemand_site_map_v2(mon, 'www.topuniversities.com', null, 's1657 test', 'claude_session', null); exception when sqlstate '22023' then ok := true; end;
  insert into s1657_t values (3, 'a host that is not the provider''s site or an approved extra domain is refused', ok, '{}'::jsonb);
  -- 4 v1 answers as before (the website root)
  r := security.ondemand_site_map_v1(mon, null, 's1657 test v1', 'claude_session', null);
  insert into s1657_t values (4, 'v1 is v2 on the website root', r->>'url' = 'https://www.monash.edu' and r ? 'map_id', r);
  insert into s1657_t values (5, 'md5s and grants', (select proacl::text from pg_proc where oid = 'security.university_run_plan_gate_v1(uuid)'::regprocedure) = '{postgres=X/postgres,service_role=X/postgres}',
    jsonb_build_object('store', md5(pg_get_functiondef('public.svc_ondemand_site_map_store_v1(uuid,text[],numeric,text)'::regprocedure)),
                       'map_v2', md5(pg_get_functiondef('security.ondemand_site_map_v2(uuid,text,text[],text,text,uuid)'::regprocedure)),
                       'run_start', md5(pg_get_functiondef('security.university_run_start_v1(uuid,text)'::regprocedure)),
                       'gate', md5(pg_get_functiondef('security.university_run_plan_gate_v1(uuid)'::regprocedure))));
end $t$;
