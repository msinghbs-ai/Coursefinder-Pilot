-- CF-247 s1673 executed cases. Runs only inside a rolled-back rehearsal after 20261213106500. Every read row and event here rolls back; no request leaves.
create temp table s1673_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare r jsonb; s jsonb; ok boolean; v_c uuid; mon uuid := '543b87b8-f0dd-4bc7-80d6-76252cfaabec';
begin
  -- 1 a page_scripts read of Carleton's stored page starts; the store keeps the answer
  r := security.page_scripts_read_v1('375ba05d-341e-45b6-94a7-565ff7bc024a', 's1673 rolled-back test', 'aer');
  s := public.svc_page_scripts_store_v1((r->>'read_id')::uuid, '{"scripts":["/a.js"],"inline_urls":["https://x/api/y"],"inline_scripts":1,"sha256_matches":true}'::jsonb, null);
  insert into s1673_t values (1, 'page_scripts: read starts for a stored HTML page; the answer is kept',
    r->>'state' = 'starting' and (s->>'ok')::boolean
    and (select state = 'done' and scripts = '["/a.js"]'::jsonb and sha256_matches from pipeline.page_script_reads where id = (r->>'read_id')::uuid), r);
  -- 2 a page with no stored copy is refused
  ok := false; begin perform security.page_scripts_read_v1(gen_random_uuid(), 'x', 'aer'); exception when sqlstate '22023' then ok := true; end;
  insert into s1673_t values (2, 'no stored page: refused', ok, '{}'::jsonb);
  -- 3 a proposer's withdrawal closes the proposal
  select g.course_id into v_c from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id where c.provider_id = mon and g.status = 'bound' and c.lifecycle_status = 'active'
     and not exists (select 1 from pipeline.admin_control_events e where e.target = g.course_id::text and e.area = 'layer1') limit 1;
  insert into pipeline.admin_control_events (area, action, target, detail, actor) values ('layer1', 'course_lifecycle_proposal', v_c::text, '{"reason":"no_public_page","by":"s1673 test"}', null);
  ok := security.layer1_course_lifecycle_list_v1(mon) @> jsonb_build_array(jsonb_build_object('course_id', v_c));
  insert into pipeline.admin_control_events (area, action, target, detail, actor, created_at) values ('layer1', 'course_lifecycle_proposal_withdrawn', v_c::text, '{"by":"s1673 test"}', null, clock_timestamp() + interval '1 second');
  insert into s1673_t values (3, 'a withdrawal closes the proposal', ok and not security.layer1_course_lifecycle_list_v1(mon) @> jsonb_build_array(jsonb_build_object('course_id', v_c)), '{}'::jsonb);
  insert into s1673_t values (4, 'md5s and grants', (select proacl::text from pg_proc where oid = 'public.svc_page_scripts_store_v1(uuid,jsonb,text)'::regprocedure) = '{postgres=X/postgres,service_role=X/postgres}',
    jsonb_build_object('read', md5(pg_get_functiondef('security.page_scripts_read_v1(uuid,text,text)'::regprocedure)),
                       'store', md5(pg_get_functiondef('public.svc_page_scripts_store_v1(uuid,jsonb,text)'::regprocedure)),
                       'list', md5(pg_get_functiondef('security.layer1_course_lifecycle_list_v1(uuid)'::regprocedure))));
end $t$;
