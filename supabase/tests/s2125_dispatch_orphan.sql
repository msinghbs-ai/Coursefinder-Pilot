-- CF-247 s2125 a reader submission whose job never opens stops holding its pages (COORD-S1 release 113 §1), rolled back. Nothing is sent: the
-- requests the dispatcher queues for pg_net are rolled back with everything else. The shape is taken from the live store, none named: one stored
-- copy never read on the page_text_v1 route.
--   (1) the submit drops NULL and repeated ids: [e, NULL, e] is one item, and no job, input or dispatch carries a NULL;
--   (2) a dispatch body holding a NULL id is sent without it (null_ids_stripped 1, the queued request's body has no NULL), with its request id
--       and first send time kept;
--   (3) while it is dispatched and unopened, a new submit of the page answers already_queued 1;
--   (4) the answer of the last send is kept (http 500 and its text) when the dispatcher runs again;
--   (5) first sent more than reader.dispatch_open_deadline_minutes ago and not opened: failed NO_READER_JOB; a new submit of the page is no longer
--       already_queued;
--   (6) a dispatch waiting for its first send (kill switch off, attempts 0) is never failed by the deadline, however old;
--   (7) at the send limit the reason is MAX_ATTEMPTS.
-- A missing prerequisite fails the test (s2125-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare e uuid; r jsonb; j1 uuid := gen_random_uuid(); j2 uuid := gen_random_uuid(); j3 uuid := gen_random_uuid(); req bigint; q pipeline.reader_dispatch_queue;
        v_dead int := security.pipeline_num_v1('reader.dispatch_open_deadline_minutes', 20)::int; n int;
begin
  if v_dead is null or v_dead < 5 then raise exception 's2125-setup: the open deadline setting is missing'; end if;
  perform set_config('ondemand.skip_filled', 'off', true);  -- the submit reads every page asked (PR M's prove-caller switch)
  select x.id into e from pipeline.evidence_artifacts x
   where x.storage_path is not null and x.content_hash ~ '^[0-9a-f]{64}$' and x.entity_id is not null and x.captured_at > now() - interval '60 days'
     and not exists (select 1 from pipeline.reader_item_inputs i where i.evidence_id = x.id and i.route = 'page_text_v1')
   order by x.captured_at desc limit 1;
  if e is null then raise exception 's2125-setup: no stored copy never read on page_text_v1'; end if;
  -- the other live dispatches are set aside, so the dispatcher's free slots and order are this test's (rolled back)
  update pipeline.reader_dispatch_queue set state = 'opened' where state in ('queued', 'dispatched');
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'cloudflare_reader.on';

  -- (1) the submit
  r := public.svc_ondemand_submit_v1(null, 'page_text_v1', array[e, null, e]::uuid[], null, null, null, 's2125 rolled-back test', null, null);
  if (r ->> 'items')::int is distinct from 1 then raise exception '(1) [e, NULL, e] is not one item: %', r; end if;
  if exists (select 1 from jsonb_array_elements_text(r -> 'jobs') jb join pipeline.reader_dispatch_queue d on d.job_id = jb::uuid
              cross join lateral jsonb_array_elements(d.body -> 'evidence_ids') x where x = 'null'::jsonb) then
    raise exception '(1) a dispatch carries a NULL id: %', r; end if;
  if exists (select 1 from jsonb_array_elements_text(r -> 'jobs') jb join pipeline.reader_submissions s on s.job_id = jb::uuid where s.items <> 1) then
    raise exception '(1) a submission counts more than one item: %', r; end if;
  -- the submit's own work is set aside too
  update pipeline.reader_dispatch_queue set state = 'opened' where state in ('queued', 'dispatched');

  -- (2) a queued dispatch whose body holds a NULL id
  insert into pipeline.reader_dispatch_queue (job_id, body, state, attempts, queued_at)
  values (j1, jsonb_build_object('action', 'dispatch', 'job_id', j1, 'route', 'page_text_v1', 'evidence_ids', jsonb_build_array(e, null),
                                 'settings', '{}'::jsonb, 'reader_version', 'page-text-v1', 'requested_by', 's2125-test', 'reason', 's2125 rolled-back test'),
          'queued', 0, now() - interval '2 days');
  insert into pipeline.reader_job_manifests (job_id, route, domains, reader_version, mappings, items, items_count, settings_json_sha256)
  values (j1, 'page_text_v1', '{}'::text[], 'page-text-v1', '[]'::jsonb, jsonb_build_array(jsonb_build_object('evidence_id', e)), 1, 's2125');
  r := security.reader_dispatch_tick_v1(16);
  select * into q from pipeline.reader_dispatch_queue where job_id = j1;
  if q.state is distinct from 'dispatched' then raise exception 's2125-setup: the dispatcher did not send the test dispatch (no free slot?): %', r; end if;
  if q.attempts <> 1 or (q.last_answer ->> 'null_ids_stripped')::int is distinct from 1 or not pg_input_is_valid(q.last_answer ->> 'request_id', 'bigint')
     or not pg_input_is_valid(q.last_answer ->> 'first_sent_at', 'timestamptz') then
    raise exception '(2) the send was not recorded: %', q.last_answer; end if;
  req := (q.last_answer ->> 'request_id')::bigint;
  select count(*) into n from net.http_request_queue h, jsonb_array_elements(convert_from(h.body, 'UTF8')::jsonb -> 'evidence_ids') x
   where h.id = req and x = 'null'::jsonb;
  if n <> 0 or not exists (select 1 from net.http_request_queue h where h.id = req
                              and convert_from(h.body, 'UTF8')::jsonb -> 'evidence_ids' = jsonb_build_array(e)) then
    raise exception '(2) the sent body still carries a NULL id'; end if;

  -- (3) dispatched and unopened: the page is held as queued
  r := public.svc_ondemand_submit_v1(null, 'page_text_v1', array[e]::uuid[], null, null, null, 's2125 rolled-back test', null, null);
  if (r ->> 'already_queued')::int is distinct from 1 then raise exception '(3) the dispatched page is not held as queued: %', r; end if;
  update pipeline.reader_dispatch_queue set state = 'opened' where state in ('queued', 'dispatched') and job_id <> j1;

  -- (4) the answer of the last send is kept
  insert into net._http_response (id, status_code, content, created) values (req, 500, '{"error":"ITEMS"}', now());
  update pipeline.reader_dispatch_queue set dispatched_at = now() where job_id = j1;  -- not yet due for a resend
  r := security.reader_dispatch_tick_v1(16);
  select * into q from pipeline.reader_dispatch_queue where job_id = j1;
  if (q.last_answer ->> 'http')::int is distinct from 500 or position('ITEMS' in coalesce(q.last_answer ->> 'answer', '')) = 0 or q.state <> 'dispatched' then
    raise exception '(4) the last answer was not kept: % %', q.state, q.last_answer; end if;

  -- (5) first sent more than the deadline ago, not opened: failed with its reason, and the page is free again
  update pipeline.reader_dispatch_queue set last_answer = last_answer || jsonb_build_object('first_sent_at', now() - make_interval(mins => v_dead + 1)),
         dispatched_at = now() where job_id = j1;
  r := security.reader_dispatch_tick_v1(16);
  select * into q from pipeline.reader_dispatch_queue where job_id = j1;
  if q.state is distinct from 'failed' or q.last_answer ->> 'failed' is distinct from 'NO_READER_JOB' or (r ->> 'failed')::int < 1 then
    raise exception '(5) the unopened dispatch was not failed NO_READER_JOB: % % %', q.state, q.last_answer, r; end if;
  r := public.svc_ondemand_submit_v1(null, 'page_text_v1', array[e]::uuid[], null, null, null, 's2125 rolled-back test', null, null);
  if (r ->> 'already_queued')::int is distinct from 0 or (r ->> 'read')::int + (r ->> 'reused')::int <> 1 then
    raise exception '(5) the page is still held after the failure: %', r; end if;
  update pipeline.reader_dispatch_queue set state = 'opened' where state in ('queued', 'dispatched');

  -- (6) waiting for its first send is never failed by the deadline
  update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'cloudflare_reader.on';
  insert into pipeline.reader_dispatch_queue (job_id, body, state, attempts, queued_at)
  values (j2, jsonb_build_object('action', 'dispatch', 'job_id', j2, 'route', 'page_text_v1', 'evidence_ids', jsonb_build_array(e)), 'queued', 0, now() - interval '3 days');
  r := security.reader_dispatch_tick_v1(16);
  if (select state from pipeline.reader_dispatch_queue where job_id = j2) is distinct from 'queued' then raise exception '(6) a dispatch waiting for its first send was failed'; end if;

  -- (7) the send limit
  insert into pipeline.reader_dispatch_queue (job_id, body, state, attempts, queued_at, dispatched_at, last_answer)
  values (j3, jsonb_build_object('action', 'dispatch', 'job_id', j3, 'route', 'page_text_v1', 'evidence_ids', jsonb_build_array(e)), 'dispatched',
          security.pipeline_num_v1('reader.dispatch_max_attempts', 30)::int, now() - interval '1 minute', now() - interval '1 day',
          jsonb_build_object('first_sent_at', now()));
  r := security.reader_dispatch_tick_v1(16);
  select * into q from pipeline.reader_dispatch_queue where job_id = j3;
  if q.state is distinct from 'failed' or q.last_answer ->> 'failed' is distinct from 'MAX_ATTEMPTS' then
    raise exception '(7) the send limit gave no reason: % %', q.state, q.last_answer; end if;

  raise exception 'CF-DBTEST-PASSED s2125 (copy %, deadline % minutes)', e, v_dead;
end $t$;
