-- CF-247 s1625 executed cases. Runs only inside a rolled-back rehearsal after 20261213076700: it queues changes the three ways, drains them for the
-- website then Zoho, and reads the stored items back. Nothing here is kept: the rehearsal rolls back.
create temp table s1625_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare v_c uuid; v_c2 uuid; v_key text; r jsonb; rz jsonb; v_n0 bigint; v_n1 bigint; rb record; v_before jsonb; v_after jsonb; v_sample uuid[];
begin
  select d.course_id, d.course_stable_key into v_c, v_key from search.course_documents d where d.course_code = '120535D' limit 1;
  select d.course_id into v_c2 from search.course_documents d join catalogue.courses c on c.id = d.course_id
   where d.course_id <> v_c and d.country_code = 'AU' order by d.course_id limit 1;
  -- a sample of courses pilots changed in the last day (receipts), read back before anything is drained
  select array_agg(distinct (e.detail->>'course_id')::uuid) into v_sample from (select detail from pipeline.admin_control_events
    where detail->>'contract' = 'pilot_write_v1' and detail->>'course_id' ~ '^[0-9a-f-]{36}$' and created_at > now() - interval '1 day' order by id desc limit 40) e;
  select jsonb_build_object('website', jsonb_object_agg(k, n)) into v_before from (select website k, count(*) n from security.sync_item_readback_v1(v_sample) group by 1) s;
  select v_before || jsonb_build_object('zoho', jsonb_object_agg(k, n)) into v_before from (select zoho k, count(*) n from security.sync_item_readback_v1(v_sample) group by 1) s;
  insert into s1625_t values (1, 'read-back before (40 recently changed courses)', true, v_before);

  -- 2 a receipt queues its course in lane 0
  select coalesce(max(id), 0) into v_n0 from pipeline.sync_priority_events;
  insert into pipeline.admin_control_events (area, action, target, detail) values ('s1625-test', 'course_link_update', 's1625', jsonb_build_object('contract', 'pilot_write_v1', 'course_id', v_c));
  insert into s1625_t values (2, 'receipt queues its course (lane 0)', exists (select 1 from pipeline.sync_priority_events where id > v_n0 and course_id = v_c and lane = 0), null);

  -- 3 a timestamp-only catalogue update queues nothing; a real change queues lane 1
  select coalesce(max(id), 0) into v_n1 from pipeline.sync_priority_events;
  update catalogue.courses set updated_at = now(), last_verified_at = now() where id = v_c2;
  insert into s1625_t values (3, 'timestamp-only catalogue update queues nothing', not exists (select 1 from pipeline.sync_priority_events where id > v_n1 and course_id = v_c2), null);
  update catalogue.courses set description = coalesce(description, '') || ' ' where id = v_c2;
  insert into s1625_t values (4, 'catalogue change queues lane 1', exists (select 1 from pipeline.sync_priority_events where id > v_n1 and course_id = v_c2 and lane = 1), null);

  -- 5 a projection change queues lane 1
  select coalesce(max(id), 0) into v_n1 from pipeline.sync_priority_events;
  update search.course_documents set updated_at = now() where course_id = v_c2;
  update search.course_documents set official_course_url = official_course_url where course_id = v_c2;
  insert into s1625_t values (5, 'projection timestamp or identical value queues nothing', not exists (select 1 from pipeline.sync_priority_events where id > v_n1 and course_id = v_c2), null);

  -- 6 Zoho waits for the website: draining Zoho first serves nothing from lane 0
  rz := security.sync_priority_drain_v1('zoho', 50);
  insert into s1625_t values (6, 'Zoho serves nothing the website has not rebuilt', coalesce((rz->>'courses')::int, 0) = 0
    and (select last_id from pipeline.sync_priority_cursors where consumer = 'zoho' and lane = 0) <= (select last_id from pipeline.sync_priority_cursors where consumer = 'website' and lane = 0), rz);

  -- 7 website drain rebuilds the queued courses first and logs the run
  r := security.sync_priority_drain_v1('website', 50);
  insert into s1625_t values (7, 'website drain rebuilds queued courses and logs lag', (r->>'courses')::int >= 2 and exists (select 1 from pipeline.sync_priority_runs where consumer = 'website'), r);

  -- 8 then Zoho
  rz := security.sync_priority_drain_v1('zoho', 50);
  insert into s1625_t values (8, 'Zoho drain follows the website', (rz->>'courses')::int >= 2, rz);

  -- 9 read-back: the changed courses are showing on both
  select * into rb from security.sync_item_readback_v1(array[v_c]);
  insert into s1625_t values (9, '120535D stored items equal the live build (website and Zoho)', rb.website = 'showing' and rb.zoho in ('showing', 'not_in_scope') and not rb.queued, to_jsonb(rb));

  -- 10 the check functions drain first inside their own run (budget 1: the priority step takes it)
  insert into pipeline.admin_control_events (area, action, target, detail) values ('s1625-test', 'course_link_update', 's1625', jsonb_build_object('contract', 'pilot_write_v1', 'course_id', v_c2));
  r := security.website_sync_check_v1(1);
  insert into s1625_t values (10, 'website-sync-check drains first', (r->'priority'->>'courses')::int = 1, r->'priority');
  rz := security.zoho_sync_check_v1(1);
  insert into s1625_t values (11, 'zoho-sync-check drains first', (rz->'priority'->>'courses')::int = 1, rz->'priority');

  -- 12 a repeated drain with nothing queued does nothing
  r := security.sync_priority_drain_v1('website', 50);
  insert into s1625_t values (12, 'empty queue: nothing rebuilt', (r->>'courses')::int = 0, r);

  -- 13 read-back after: the 40 sample courses, queued and drained
  insert into pipeline.sync_priority_events (course_id, lane, reason) select x, 0, 'test' from unnest(v_sample) x;
  r := security.sync_priority_drain_v1('website', 100); rz := security.sync_priority_drain_v1('zoho', 100);
  select jsonb_build_object('website', jsonb_object_agg(k, n)) into v_after from (select website k, count(*) n from security.sync_item_readback_v1(v_sample) group by 1) s;
  select v_after || jsonb_build_object('zoho', jsonb_object_agg(k, n)) into v_after from (select zoho k, count(*) n from security.sync_item_readback_v1(v_sample) group by 1) s;
  insert into s1625_t values (13, 'read-back after draining the 40', not (v_after->'website' ? 'stale') and not (v_after->'zoho' ? 'stale') and not (v_after->'website' ? 'missing'),
    v_after || jsonb_build_object('drain_website', r, 'drain_zoho', rz));
end $t$;
