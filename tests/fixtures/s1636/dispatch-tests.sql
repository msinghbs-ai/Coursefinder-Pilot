-- CF-247 s1636 executed cases. Runs only inside a rolled-back rehearsal after 20261213084000. Nothing here is kept: the submissions, queue rows, jobs,
-- claims, settings changes and queued dispatch requests (sent only once committed) all roll back with the transaction.
create temp table s1636_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare e uuid[]; r jsonb; j uuid; q record; a jsonb; b jsonb; ja uuid := gen_random_uuid(); jb uuid := gen_random_uuid(); t jsonb; h jsonb; ok boolean; n int;
begin
  select array_agg(id) into e from (select ev.id from pipeline.evidence_artifacts ev where ev.storage_path is not null and ev.content_hash ~ '^[0-9a-f]{64}$' and ev.entity_id is null order by ev.id limit 2) s;
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'cloudflare_reader.on';
  -- 1 submit keeps the dispatch in the queue and runs the dispatcher (sent at once when a slot is free, else queued)
  r := public.svc_ondemand_submit_v1(null, 'page_meta_v1', e, null, null, null, 's1636 rolled-back test', null, null);
  j := (r->'jobs'->>0)::uuid;
  select * into q from pipeline.reader_dispatch_queue where job_id = j;
  select count(*) into n from net.http_request_queue x where convert_from(x.body, 'UTF8')::jsonb->>'job_id' = j::text and convert_from(x.body, 'UTF8')::jsonb->>'action' = 'dispatch';
  insert into s1636_t values (1, 'submit queues the dispatch body and the dispatcher sends it when a slot is free (dispatched with one request) or keeps it queued',
    q.job_id is not null and q.body->>'action' = 'dispatch' and q.body->>'job_id' = j::text and jsonb_array_length(q.body->'evidence_ids') = 2
    and ((q.state = 'dispatched' and q.attempts = 1 and n = 1) or (q.state = 'queued' and n = 0)), jsonb_build_object('state', q.state, 'attempts', q.attempts, 'requests', n));
  -- 2 no free slot: open writes nothing, answers queued, and the queued dispatch is marked queued again
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'cloudflare_reader.slots';
  insert into pipeline.reader_dispatch_queue (job_id, body, state, attempts, dispatched_at) values (jb, '{"action":"dispatch"}'::jsonb, 'dispatched', 1, now());
  a := security.reader_job_open_v2(ja, 'page_meta_v1', 1, 'page-meta-v1', 's1636', 's1636-test', 's1636 rolled-back test');
  b := security.reader_job_open_v2(jb, 'page_meta_v1', 1, 'page-meta-v1', 's1636', 's1636-test', 's1636 rolled-back test');
  insert into s1636_t values (2, 'with one slot taken, the next open answers queued (HELD:NO_SLOT), writes no job row, and its dispatch is queued again',
    b->>'state' = 'queued' and b->>'refused' = 'HELD:NO_SLOT' and not exists (select 1 from pipeline.reader_jobs x where x.id = jb)
    and (select state from pipeline.reader_dispatch_queue where job_id = jb) = 'queued', jsonb_build_object('first', a->>'state', 'second', b));
  -- 3 with no free slot the dispatcher sends nothing; with the kill switch off it sends nothing and says so
  t := security.reader_dispatch_tick_v1(16);
  ok := (t->>'sent')::int = 0 and (t->>'free')::int = 0;
  update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'cloudflare_reader.on';
  ok := ok and coalesce((security.reader_dispatch_tick_v1(16)->>'off')::boolean, false);
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'cloudflare_reader.on';
  insert into s1636_t values (3, 'no free slot: nothing sent; kill switch off: nothing sent, answered off (the work waits)', ok, t);
  -- 4 a dispatch whose job exists is settled opened (an existing closed job stands in); one without a job stays waiting
  select x.id into j from pipeline.reader_jobs x where x.state = 'done' order by x.created_at desc limit 1;
  update pipeline.reader_dispatch_queue set state = 'dispatched' where job_id = jb;
  insert into pipeline.reader_dispatch_queue (job_id, body, state, attempts, dispatched_at) values (j, '{"action":"dispatch"}'::jsonb, 'dispatched', 1, now()) on conflict (job_id) do update set state = 'dispatched';
  perform security.reader_dispatch_tick_v1(16);
  insert into s1636_t values (4, 'a dispatch whose reader job exists is settled opened; one without a job stays waiting',
    (select state from pipeline.reader_dispatch_queue where job_id = j) = 'opened' and (select state from pipeline.reader_dispatch_queue where job_id = jb) in ('dispatched', 'queued'),
    jsonb_build_object('with_job', (select state from pipeline.reader_dispatch_queue where job_id = j), 'without', (select state from pipeline.reader_dispatch_queue where job_id = jb)));
  -- 5 a dispatch not opened after the wait is queued again; at the send limit it is left for a person
  update pipeline.reader_dispatch_queue set state = 'dispatched', dispatched_at = now() - interval '1 hour', attempts = 1 where job_id = jb;
  perform security.reader_dispatch_tick_v1(0);
  ok := (select state from pipeline.reader_dispatch_queue where job_id = jb) = 'queued';
  update pipeline.reader_dispatch_queue set state = 'dispatched', dispatched_at = now() - interval '1 hour', attempts = security.pipeline_num_v1('reader.dispatch_max_attempts', 30)::int where job_id = jb;
  perform security.reader_dispatch_tick_v1(0);
  insert into s1636_t values (5, 'not opened after reader.dispatch_wait_seconds: queued again; at reader.dispatch_max_attempts: failed', ok and (select state from pipeline.reader_dispatch_queue where job_id = jb) = 'failed', null);
  -- 6 the heartbeat records why it stops a job (a live job, or the one just opened; rolled back, so nothing is stopped)
  select x.id into j from pipeline.reader_jobs x where x.state in ('open', 'running') order by x.created_at desc limit 1;
  if j is not null then
    update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'cloudflare_reader.on';
    h := public.svc_reader_job_heartbeat_v1(j);
    insert into s1636_t values (6, 'heartbeat stop records stopped_reason (kill switch)', (h->>'stop')::boolean and (select stopped_reason from pipeline.reader_jobs where id = j) = 'heartbeat: the platform kill switch is off',
      jsonb_build_object('reason', (select stopped_reason from pipeline.reader_jobs where id = j)));
    update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'cloudflare_reader.on';
  else
    insert into s1636_t values (6, 'heartbeat stop records stopped_reason: no live job to test', false, null);
  end if;
  -- 7 the job is catalogued and scheduled with no number in its command but the setting default; definitions after
  insert into s1636_t values (7, 'reader-dispatch catalogued and scheduled every minute; md5 after', exists (select 1 from pipeline.automation_catalogue c where c.jobname = 'reader-dispatch')
    and exists (select 1 from cron.job c where c.jobname = 'reader-dispatch' and c.schedule = '* * * * *' and c.active), jsonb_build_object(
    'submit', md5(pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)),
    'open_v2', md5(pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure)),
    'heartbeat', md5(pg_get_functiondef('public.svc_reader_job_heartbeat_v1(uuid)'::regprocedure)),
    'tick', md5(pg_get_functiondef('security.reader_dispatch_tick_v1(integer)'::regprocedure)),
    'cron_active', (select count(*) from cron.job where active)));
end $t$;
