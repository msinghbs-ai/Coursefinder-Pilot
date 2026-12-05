-- CF-247 s1659 executed cases. Runs only inside a rolled-back rehearsal after 20261213103000. Every capture, map, plan and run here rolls back; no request leaves.
create temp table s1659_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare cqu uuid := 'f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6'; mon uuid := '543b87b8-f0dd-4bc7-80d6-76252cfaabec'; r jsonb; ok boolean; v_err text;
begin
  -- 1 read-back (COORD-197): a capture of CQU's added host is accepted (not refused as another site)
  begin
    r := security.ondemand_page_capture_v1(cqu, 'https://delivery-cqucontenthub.stylelabs.cloud/api/public/content/english-requirements', 's1659 rolled-back test', 'claude_session', 'direct_first');
    ok := r->>'url' like 'https://delivery-cqucontenthub.stylelabs.cloud/%' and coalesce(r->>'refused', '') not like '%host%';
  exception when sqlstate '22023' then ok := false; v_err := sqlerrm; end;
  insert into s1659_t values (1, 'capture of an approved extra domain is accepted', ok, coalesce(r, jsonb_build_object('error', v_err)));
  -- 2 a host that is not the provider's is still refused
  ok := false; begin perform security.ondemand_page_capture_v1(cqu, 'https://www.topuniversities.com/x', 's1659 test', 'claude_session', 'direct_first'); exception when sqlstate '22023' then ok := true; end;
  insert into s1659_t values (2, 'capture of another site is refused', ok, '{}'::jsonb);
  -- 3 the map accepts the added host
  r := security.ondemand_site_map_v2(cqu, 'delivery-cqucontenthub.stylelabs.cloud', null, 's1659 rolled-back test', 'claude_session', null);
  insert into s1659_t values (3, 'site map of the added host is accepted', r->>'state' in ('starting', 'done', 'refused') and r->>'url' like 'https://delivery-cqucontenthub.stylelabs.cloud%', r);
  -- 4 a Monash run plans each linked course's own bound address; the gate reports the remainder by reason
  r := security.university_run_start_v1(mon, 's1659 rolled-back test');
  insert into s1659_t values (4, 'run plan includes bound links; gate with unplanned_by_reason',
    exists (select 1 from pipeline.university_run_steps x where x.run_id = (r->>'run')::uuid and x.step = 'plan' and (x.detail->>'bound_links')::boolean)
    and jsonb_typeof(r->'gate'->'unplanned_by_reason') = 'object', r->'gate');
  insert into s1659_t values (5, 'md5s', true, jsonb_build_object(
    'capture', md5(pg_get_functiondef('security.ondemand_page_capture_v1(uuid,text,text,text,text)'::regprocedure)),
    'crawl', md5(pg_get_functiondef('security.ondemand_discovery_crawl_v2(uuid,text,text[],text,text,integer)'::regprocedure)),
    'map_v2', md5(pg_get_functiondef('security.ondemand_site_map_v2(uuid,text,text[],text,text,uuid)'::regprocedure)),
    'run_start', md5(pg_get_functiondef('security.university_run_start_v1(uuid,text)'::regprocedure)),
    'gate', md5(pg_get_functiondef('security.university_run_plan_gate_v1(uuid)'::regprocedure))));
end $t$;
