-- CF-247 s1628 executed cases. Runs only inside a rolled-back rehearsal after 20261213078600, with the paste file's constraint change applied in the same
-- rolled-back transaction. Nothing here is kept (the dispatch nonce is rolled back with the transaction).
create temp table s1628_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare e uuid[]; r jsonb; j uuid; m record; o jsonb; ok boolean;
begin
  select array_agg(id) into e from (select ev.id from pipeline.evidence_artifacts ev where ev.storage_path is not null and ev.content_hash ~ '^[0-9a-f]{64}$' and ev.entity_id is null order by ev.id limit 2) s;
  -- 1 submit accepts the route for stored evidence with no course, and records the text options
  r := public.svc_ondemand_submit_v1(null, 'page_text_v1', e, null, null, null, 's1628 rolled-back test', null, null);
  j := (r->'jobs'->>0)::uuid;
  select * into m from pipeline.reader_job_manifests where job_id = j;
  insert into s1628_t values (1, 'submit accepts page_text_v1 for evidence with no course; manifest written', (r->>'items')::int = 2 and m.job_id is not null and m.items_count = 2, r);
  -- 2 the job's settings carry page_text.max_chars (read from the queued dispatch request in this transaction)
  select (convert_from(q.body, 'UTF8')::jsonb->'settings'->'page_text'->>'max_chars')::int = 100000 into ok
    from net.http_request_queue q where convert_from(q.body, 'UTF8')::jsonb->>'job_id' = j::text order by q.id desc limit 1;
  insert into s1628_t values (2, 'the dispatch carries settings.page_text.max_chars from the setting', coalesce(ok, false), null);
  -- 3 an unknown route is still refused by submit
  begin perform public.svc_ondemand_submit_v1(null, 'no_such_route', e, null, null, null, 'x', null, null); insert into s1628_t values (3, 'unknown route refused by submit', false, null);
  exception when sqlstate '22023' then insert into s1628_t values (3, 'unknown route refused by submit', true, null); end;
  -- 4 open accepts the route once the paste file's constraint is in (applied above in this rolled-back transaction)
  o := security.reader_job_open_v2(gen_random_uuid(), 'page_text_v1', 2, 'page-text-v1', 's1628-test', 's1628-test', 's1628 rolled-back test');
  insert into s1628_t values (4, 'open accepts page_text_v1 (open, or refused only for capacity or the kill switch)', o->>'state' = 'open' or o->>'refused' in ('HELD:NO_SLOT', 'HELD:CONTAINER_OFF'), o);
end $t$;
