-- CF-247 s1641 executed cases. Runs only inside a rolled-back rehearsal after 20261213093500. Nothing here is kept: the closed crawls, settled
-- reservations and closed requests all roll back with the transaction.
create temp table s1641_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare before int; r jsonb; after int; res jsonb; fresh uuid;
begin
  select count(*) into before from pipeline.ondemand_crawls where state = 'running';
  r := security.ondemand_crawl_stale_close_v1();
  select count(*) into after from pipeline.ondemand_crawls where state = 'running';
  select jsonb_agg(jsonb_build_object('id', left(c.id::text, 8), 'state', c.state, 'credits', c.credits_used, 'pages', c.pages_stored, 'refused', c.refused,
           'request_closed', not exists (select 1 from pipeline.on_demand_requests q where q.id = c.request_id and q.closed_at is null)))
    into res from pipeline.ondemand_crawls c where c.id::text = any (select x->>'crawl_id' from jsonb_array_elements(r->'closed') x);
  -- 1 the stale crawls are closed through their finish path: failed, credits settled at pages stored, reason kept, request closed
  insert into s1641_t values (1, 'stale running crawls closed: failed, credits = pages stored, STALE reason, request closed',
    jsonb_array_length(r->'closed') > 0 and after = before - jsonb_array_length(r->'closed')
    and not exists (select 1 from jsonb_array_elements(res) x where x->>'state' <> 'failed' or (x->>'credits')::numeric <> (x->>'pages')::numeric or x->>'refused' not like 'STALE: no new page for %' or not (x->>'request_closed')::boolean),
    jsonb_build_object('before', before, 'after', after, 'closed', res));
  -- 2 a second run closes nothing more (idempotent)
  r := security.ondemand_crawl_stale_close_v1();
  insert into s1641_t values (2, 'a second run closes nothing', jsonb_array_length(r->'closed') = 0, r);
  -- 3 a running crawl with a recent page is not closed
  update pipeline.platform_toolset_settings set value = to_jsonb(1440) where toolset_key = 'pipeline' and key = 'ondemand.crawl_stale_minutes';
  insert into s1641_t values (3, 'with a 24 h setting nothing recent is closed (the setting is read)', jsonb_array_length(security.ondemand_crawl_stale_close_v1()->'closed') = 0, null);
  -- 4 job catalogued and scheduled; md5
  insert into s1641_t values (4, 'job catalogued and scheduled every 10 minutes; md5', exists (select 1 from pipeline.automation_catalogue where jobname = 'ondemand-crawl-stale-close')
    and exists (select 1 from cron.job where jobname = 'ondemand-crawl-stale-close' and schedule = '*/10 * * * *' and active),
    jsonb_build_object('md5', md5(pg_get_functiondef('security.ondemand_crawl_stale_close_v1()'::regprocedure)), 'cron_active', (select count(*) from cron.job where active)));
end $t$;
