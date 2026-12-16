-- CF-247 s1977 ECB-1 (COORD-S1 #3354 §1): a slot-busy retry never keeps the old pinned build. A pinned job is pinned again to the newest build a
-- finished job of the same route reported (submission, manifest and dispatch alike); with none known the pin is dropped; an unpinned version is
-- unchanged; requested_fields stay (when the column exists); a lost answer does not duplicate. Triggers off; rolled back; every row ok = true.
begin;
set local session_replication_role = replica;
create temp table s1977_out(n int, label text, ok boolean, detail text) on commit drop;
do $t$
declare done_j uuid := gen_random_uuid(); j1 uuid := gen_random_uuid(); j2 uuid := gen_random_uuid(); j3 uuid := gen_random_uuid(); r jsonb; r2 jsonb; nj uuid; typed boolean;
begin
  typed := exists (select 1 from pg_attribute where attrelid = 'pipeline.reader_job_manifests'::regclass and attname = 'requested_fields' and not attisdropped);
  -- no build known for the reparse route (this transaction only), and the build current now for calendar_v1, as a finished job of the route reports it
  update pipeline.reader_jobs set reader_build = null where route = 'reparse';
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, items_done, items_reused, state, requested_by, reason, reader_build, created_at, finished_at)
  values (done_j, 'calendar_v1', 's1977-route@000000000000', 'reader-01', 1, 1, 0, 'done', 'ondemand-submit', 's1977 test', 'c769bd8e2940', now() + interval '1 day', now() + interval '1 day');
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason)
  values (j1, 'calendar_v1', 's1977-route@8932310b5ecc', 'reader-01', 1, 'failed', 'ondemand-submit', 's1977 test'),
         (j2, 'calendar_v1', 's1977-route', 'reader-01', 1, 'failed', 'ondemand-submit', 's1977 test'),
         (j3, 'reparse', 's1977-other@8932310b5ecc', 'reader-01', 1, 'failed', 'ondemand-submit', 's1977 test');
  insert into pipeline.reader_submissions (job_id, route, items, reader_version, requested_by, reason)
  values (j1, 'calendar_v1', 1, 's1977-route@8932310b5ecc', 'ondemand-submit', 's1977 test');
  insert into pipeline.reader_job_manifests (job_id, route, domains, reader_version, items, items_count, settings_json_sha256)
  values (j1, 'calendar_v1', '{}', 's1977-route@8932310b5ecc', '[{"evidence_id":"00000000-0000-4000-8000-0000000000f1","sha256":"a"}]', 1, 'x');
  if typed then
    execute format($u$update pipeline.reader_job_manifests set requested_fields = %L::jsonb where job_id = %L$u$,
      '[{"job_id":"' || j1 || '","evidence_id":"00000000-0000-4000-8000-0000000000f1","variant":null,"fields":["fees"],"target_year":2027}]', j1);
  end if;
  insert into pipeline.reader_dispatch_queue (job_id, body, state) values
    (j1, jsonb_build_object('action', 'dispatch', 'job_id', j1, 'route', 'calendar_v1', 'reader_version', 's1977-route@8932310b5ecc'), 'opened'),
    (j2, jsonb_build_object('action', 'dispatch', 'job_id', j2, 'route', 'calendar_v1', 'reader_version', 's1977-route'), 'opened'),
    (j3, jsonb_build_object('action', 'dispatch', 'job_id', j3, 'route', 'reparse', 'reader_version', 's1977-other@8932310b5ecc'), 'opened');
  r := security.reader_job_slot_busy_v1(j1); nj := (r->>'job')::uuid;
  insert into s1977_out values (1, 'a pinned retry is pinned to the current build, never the old one',
    r->>'reader_version' = 's1977-route@c769bd8e2940'
    and (select body->>'reader_version' from pipeline.reader_dispatch_queue where job_id = nj) = 's1977-route@c769bd8e2940'
    and (select reader_version from pipeline.reader_job_manifests where job_id = nj) = 's1977-route@c769bd8e2940'
    and (select reader_version from pipeline.reader_submissions where job_id = nj) = 's1977-route@c769bd8e2940', r::text);
  insert into s1977_out values (2, 'requested_fields stay with the retry (typed: ' || typed || ')',
    not typed or (select (to_jsonb(m)->'requested_fields'->0->>'job_id') = nj::text and to_jsonb(m)->'requested_fields'->0->'fields' = '["fees"]'::jsonb from pipeline.reader_job_manifests m where m.job_id = nj), null);
  r2 := security.reader_job_slot_busy_v1(j1);
  insert into s1977_out values (3, 'a lost answer does not duplicate', r2->>'already' = nj::text
    and (select count(*) from pipeline.reader_dispatch_queue where body->>'slot_busy_retry_of' = j1::text) = 1, r2::text);
  r := security.reader_job_slot_busy_v1(j2);
  insert into s1977_out values (4, 'an unpinned version is unchanged', r->>'reader_version' = 's1977-route'
    and (select body->>'reader_version' from pipeline.reader_dispatch_queue where job_id = (r->>'job')::uuid) = 's1977-route', r::text);
  r := security.reader_job_slot_busy_v1(j3);
  insert into s1977_out values (5, 'no current build known for the route: the pin is dropped, not kept', r->>'reader_version' = 's1977-other', r::text);
end $t$;
select n, label, ok, left(detail, 140) detail from s1977_out order by n;
select count(*) filter (where ok) passed, count(*) total from s1977_out;
rollback;
