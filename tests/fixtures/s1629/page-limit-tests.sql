-- CF-247 s1629 executed cases. Runs only inside a rolled-back rehearsal after 20261213080500. Nothing here is kept: the crawl rows, the on-demand
-- request, the spend reservation, the switch change and the queued dispatch request all roll back with the transaction (a queued request is sent
-- only once committed).
create temp table s1629_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare fl uuid; qu uuid; fl_site text; qu_site text; r jsonb; r2 jsonb; r3 jsonb; lim int; dflt int; ok boolean; acl1 text; acl2 text; q jsonb;
begin
  select p.id, p.website into fl, fl_site from catalogue.providers p where p.website ilike '%flinders.edu.au%' limit 1;
  select p.id, p.website into qu, qu_site from catalogue.providers p where p.website ilike '%queensu.ca%' limit 1;
  select ceil(count(*) * security.pipeline_num_v1('ondemand.crawl_limit_factor', 1.3))::int into dflt
    from catalogue.courses c where c.provider_id = fl and c.lifecycle_status = 'active';
  -- the switch is turned off for cases 1 to 3 (refused crawls still record their page limit)
  update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'ondemand.crawl_on';
  -- 1 a given limit is the crawl's page limit
  r := security.ondemand_discovery_crawl_v2(fl, fl_site, '{}'::text[], 's1629 rolled-back test', 'claude_session', p_page_limit => 100);
  select c.page_limit into lim from pipeline.ondemand_crawls c where c.id = (r->>'crawl_id')::uuid;
  insert into s1629_t values (1, 'v2 with p_page_limit 100: the crawl row holds page limit 100 (switch off: refused HELD:CRAWL_OFF)', lim = 100 and r->>'refused' = 'HELD:CRAWL_OFF', r || jsonb_build_object('page_limit', lim));
  -- 2 no limit given: the D24 limit (active courses x the factor)
  r2 := security.ondemand_discovery_crawl_v2(fl, fl_site, '{}'::text[], 's1629 rolled-back test');
  select c.page_limit into lim from pipeline.ondemand_crawls c where c.id = (r2->>'crawl_id')::uuid;
  insert into s1629_t values (2, 'v2 with no limit: active courses x ondemand.crawl_limit_factor', lim = dflt, jsonb_build_object('page_limit', lim, 'expected', dflt));
  -- 3 the five-argument v1 gives the same default limit
  r3 := security.ondemand_discovery_crawl_v1(fl, fl_site, '{}'::text[], 's1629 rolled-back test');
  select c.page_limit into lim from pipeline.ondemand_crawls c where c.id = (r3->>'crawl_id')::uuid;
  insert into s1629_t values (3, 'v1 (five arguments) gives the same default limit as before', lim = dflt and r3->>'refused' = 'HELD:CRAWL_OFF', jsonb_build_object('page_limit', lim, 'expected', dflt));
  -- 4 out-of-range limits are refused as INVALID_INPUT
  ok := false;
  begin perform security.ondemand_discovery_crawl_v2(fl, fl_site, '{}'::text[], 'x', 'claude_session', 0); exception when sqlstate '22023' then ok := true; end;
  begin perform security.ondemand_discovery_crawl_v2(fl, fl_site, '{}'::text[], 'x', 'claude_session', security.pipeline_num_v1('ondemand.crawl_page_limit_max', 1000)::int + 1);
        ok := false; exception when sqlstate '22023' then ok := ok and true; end;
  insert into s1629_t values (4, 'page limit 0 and ondemand.crawl_page_limit_max + 1 are refused (22023)', ok, null);
  -- 5 grants: v2 as v1, execute for the owner only
  select p.proacl::text into acl1 from pg_proc p where p.oid = 'security.ondemand_discovery_crawl_v1(uuid,text,text[],text,text)'::regprocedure;
  select p.proacl::text into acl2 from pg_proc p where p.oid = 'security.ondemand_discovery_crawl_v2(uuid,text,text[],text,text,integer)'::regprocedure;
  insert into s1629_t values (5, 'v2 has the same grants as v1 (proacl, owner only)', acl1 = acl2 and acl2 = '{postgres=X/postgres}', jsonb_build_object('v1', acl1, 'v2', acl2));
  -- 6 switch on (rolled back): a started crawl reserves and dispatches the given limit, and says it came from the argument
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'ondemand.crawl_on';
  r := security.ondemand_discovery_crawl_v2(qu, qu_site, '{}'::text[], 's1629 rolled-back test', 'claude_session', p_page_limit => 100);
  select convert_from(x.body, 'UTF8')::jsonb into q from net.http_request_queue x
   where convert_from(x.body, 'UTF8')::jsonb->>'crawl_id' = r->>'crawl_id' order by x.id desc limit 1;
  insert into s1629_t values (6, 'started with p_page_limit 100: limit, reservation and dispatch 100, limit_source argument (or refused only for a crawl in progress or spend)',
    (r->>'state' = 'starting' and (r->>'limit')::int = 100 and (r->>'reserved')::int = 100 and r->>'limit_source' = 'argument' and (q->>'limit')::int = 100)
    or r->>'refused' = 'a crawl of this university is in progress' or r->>'refused' like 'spend %', r || jsonb_build_object('dispatch_limit', q->'limit'));
  -- 7 the definitions after the change
  insert into s1629_t values (7, 'md5 after', true, jsonb_build_object(
    'v1', md5(pg_get_functiondef('security.ondemand_discovery_crawl_v1(uuid,text,text[],text,text)'::regprocedure)),
    'v2', md5(pg_get_functiondef('security.ondemand_discovery_crawl_v2(uuid,text,text[],text,text,integer)'::regprocedure)),
    'start_v1', md5(pg_get_functiondef('security.ondemand_crawl_start_v1(uuid,text,text)'::regprocedure))));
end $t$;
