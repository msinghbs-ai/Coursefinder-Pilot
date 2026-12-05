-- CF-247 s1672 executed cases. Runs only inside a rolled-back rehearsal after 20261213105500. Every save, event, activation and row here rolls back.
create temp table s1672_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare uq uuid := 'e55396d2-869a-46ef-9d17-841c7eab1313'; mon uuid := '543b87b8-f0dd-4bc7-80d6-76252cfaabec'; r jsonb; s jsonb; v_c uuid; v_id uuid := gen_random_uuid(); ok boolean;
begin
  -- 1 UQ v5 (active for intakes) requalified on job 01545296: the pass is kept per module and the service reads it
  r := security.uni_adapter_mapping_qualify_v2(uq, 5, '01545296-081b-4fbe-840f-7f99a0239d15', 's1672 rolled-back test', 'admitted');
  s := security.mapping_module_activate_service_v1(uq, 'fees', 5, 's1672 rolled-back test');
  insert into s1672_t values (1, 'a requalified version keeps its module passes; the service reads the newest (no MODULE_NOT_PASSED)',
    r->'saved'->'module_results_saved' ? 'fees' and exists (select 1 from pipeline.mapping_module_qualifications x where x.provider_id = uq and x.version = 5 and x.module = 'fees')
    and coalesce(s->>'refused', '') <> 'MODULE_NOT_PASSED' and (s->>'agreement')::numeric = 1,
    jsonb_build_object('saved', r->'saved', 'service', s - 'mapping_version'));
  -- 2 the Layer 1 lifecycle list: a proposal puts a course on it; the gate leaves it out and reports it
  select g.course_id into v_c from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id where c.provider_id = mon and g.status = 'bound' and c.lifecycle_status = 'active' limit 1;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('layer1', 'course_lifecycle_proposal', v_c::text, jsonb_build_object('reason', 'own_page_gone', 'evidence_id', null, 'contract', 'pilot_write_v1', 'by', 's1672 test'), null);
  r := security.university_run_start_v1(mon, 's1672 rolled-back test');
  insert into s1672_t values (2, 'lifecycle list: the proposal is listed; the gate reports on_lifecycle_list',
    security.layer1_course_lifecycle_list_v1(mon) @> jsonb_build_array(jsonb_build_object('course_id', v_c))
    and (r->'gate'->>'on_lifecycle_list')::int >= 1
    and pg_get_functiondef('security.admin_layer1_operations_read'::regproc) like '%course_lifecycle_proposals%', r->'gate');  -- the read needs a signed-in user
  -- 3 intake_block_re: a valid pattern passes the checker, an invalid one fails
  ok := (security.uni_adapter_mapping_check_v1(jsonb_build_object('page_view', jsonb_build_object('type', 'none'), 'discovery', jsonb_build_object('method', 'map'),
          'identity', jsonb_build_object('rule', 'cricos_on_page'), 'intake_block_re', 'Start date'))->>'ok')::boolean
    and not (security.uni_adapter_mapping_check_v1(jsonb_build_object('page_view', jsonb_build_object('type', 'none'), 'discovery', jsonb_build_object('method', 'map'),
          'identity', jsonb_build_object('rule', 'cricos_on_page'), 'intake_block_re', '(unclosed'))->>'ok')::boolean;
  insert into s1672_t values (3, 'intake_block_re checked as a pattern', ok, '{}'::jsonb);
  -- 4 the edge's reason replaces the placeholder
  insert into pipeline.ondemand_crawls (id, provider_id, mapping_version, reservation_key, include_paths, page_limit, page_url, page_read, state, refused, reason, requested_via, finished_at, pages_refused)
  values (v_id, mon, 0, 's1672-test:' || v_id, '{}', 1, 'https://www.monash.edu/x', 'direct_first', 'failed', 'PAGES_REFUSED: 1 page(s) refused; no reason reported yet', 's1672 test', 'claude_session', now(), 1);
  r := public.svc_ondemand_crawl_reason_v1(v_id, 'REDIRECTED');
  insert into s1672_t values (4, 'the edge''s code replaces the placeholder reason', (select refused from pipeline.ondemand_crawls where id = v_id) = 'REDIRECTED', r);
  insert into s1672_t values (5, 'md5s', true, jsonb_build_object(
    'qualify_v2', md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)),
    'service', md5(pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure)),
    'gate', md5(pg_get_functiondef('security.university_run_plan_gate_v1(uuid)'::regprocedure)),
    'layer1_read', md5(pg_get_functiondef('security.admin_layer1_operations_read'::regproc)),
    'check', md5(pg_get_functiondef('security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure)),
    'finish', md5(pg_get_functiondef('public.svc_ondemand_crawl_finish_v1(text,boolean,numeric,integer)'::regprocedure)),
    'reason', md5(pg_get_functiondef('public.svc_ondemand_crawl_reason_v1(uuid,text)'::regprocedure)),
    'list', md5(pg_get_functiondef('security.layer1_course_lifecycle_list_v1(uuid)'::regprocedure))));
end $t$;
