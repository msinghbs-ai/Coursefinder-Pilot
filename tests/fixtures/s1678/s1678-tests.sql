-- CF-247 s1678 executed cases. Runs only inside a rolled-back rehearsal after 20261213108500. Every capture row, reservation and request rolls back.
create temp table s1678_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare car uuid := '881a0ebc-9e8c-4e7e-8172-6c1e6f149e67'; src uuid; r jsonb; ok boolean; e text; q record; v_c1 uuid; v_c2 uuid;
begin
  select id into src from pipeline.university_api_sources where provider_id = car;
  insert into s1678_t values (1, 'Carleton registered: 131 programs x 12 backgrounds', (select count(*) from pipeline.university_api_requests where source_id = src) = 1572
     and (select count(distinct program_key) from pipeline.university_api_requests where source_id = src) = 131,
     jsonb_build_object('requests', (select count(*) from pipeline.university_api_requests where source_id = src)));
  select * into q from pipeline.university_api_requests where source_id = src and program_key = '431' and background_key = '1256-uk-a-levels';
  insert into s1678_t values (2, 'a request carries its address and rendered cookie', q.url = 'https://admissions.carleton.ca/applicant-type/international-applicants/'
     and q.cookie = 'apply_type=1256; apply_program=431; apply_type_intl=UK%2FBritish%20System%20A%20Levels', jsonb_build_object('cookie', q.cookie));
  ok := false; begin perform security.ondemand_page_capture_v2(car, q.url, 's1678 test', 'claude_session', 'direct_first', 'apply_type=1256;bad'); exception when others then ok := sqlerrm like 'INVALID_INPUT: the cookie%'; end;
  e := null; begin perform security.ondemand_page_capture_v2(car, q.url, 's1678 test', 'claude_session', 'firecrawl', q.cookie); exception when others then e := sqlerrm; end;
  insert into s1678_t values (3, 'a malformed cookie, and a cookie on a Firecrawl read, are refused', ok and e like 'INVALID_INPUT: a cookie capture is a direct read only%', jsonb_build_object('e', e));
  e := null; begin perform security.university_api_source_register_v1(car, 's1678 off-host', '[{"key":"1"}]', '[{"key":"x","url":"https://example.com/a/","cookie":"a={program}"}]', null, 's1678 test'); exception when others then e := sqlerrm; end;
  insert into s1678_t values (4, 'a background off the provider''s hosts is refused', e like 'INVALID_INPUT: background x%', jsonb_build_object('e', e));
  r := security.university_api_capture_next_v1(src, 's1678 test', 'claude_session', 1);
  v_c1 := (r->'started'->0->>'crawl_id')::uuid;
  insert into s1678_t values (5, 'capture_next starts one capture with the request''s cookie', jsonb_array_length(r->'started') = 1 and r->'started'->0->>'state' = 'starting'
     and exists (select 1 from pipeline.ondemand_crawls c join pipeline.university_api_requests x on x.crawl_id = c.id where c.id = v_c1 and c.request_cookie = x.cookie and c.page_url = x.url), r);
  select * into q from pipeline.university_api_requests where crawl_id = v_c1;
  r := security.ondemand_page_capture_v2(car, q.url, 's1678 test', 'claude_session', 'direct_first', q.cookie);
  v_c2 := (security.ondemand_page_capture_v2(car, q.url, 's1678 test', 'claude_session', 'direct_first', q.cookie || 'x')->>'crawl_id')::uuid;
  insert into s1678_t values (6, 'in progress is per address and cookie', r->>'state' = 'refused' and r->>'refused' = 'a capture of this address is in progress'
     and (select state from pipeline.ondemand_crawls where id = v_c2) = 'starting', r);
  r := security.university_api_requests_v1(src);
  insert into s1678_t values (7, 'the read shows one running and the rest planned', (r->'counts'->>'running')::int = 1 and (r->'counts'->>'planned')::int = 1571, r->'counts');
  insert into s1678_t values (8, 'v1 is v2 with no cookie; grants postgres only', pg_get_functiondef('security.ondemand_page_capture_v1(uuid,text,text,text,text)'::regprocedure) like '%security.ondemand_page_capture_v2(p_provider, p_url, p_reason, p_via, p_read, null)%'
     and not has_function_privilege('service_role', 'security.ondemand_page_capture_v2(uuid,text,text,text,text,text)', 'execute')
     and not has_function_privilege('authenticated', 'security.university_api_capture_next_v1(uuid,text,text,integer)', 'execute'), '{}'::jsonb);
  insert into s1678_t values (9, 'md5', true, jsonb_build_object('v1', md5(pg_get_functiondef('security.ondemand_page_capture_v1(uuid,text,text,text,text)'::regprocedure)),
     'v2', md5(pg_get_functiondef('security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure)),
     'register', md5(pg_get_functiondef('security.university_api_source_register_v1(uuid,text,jsonb,jsonb,text,text,text)'::regprocedure)),
     'next', md5(pg_get_functiondef('security.university_api_capture_next_v1(uuid,text,text,integer)'::regprocedure)),
     'read', md5(pg_get_functiondef('security.university_api_requests_v1(uuid)'::regprocedure))));
end $t$;
