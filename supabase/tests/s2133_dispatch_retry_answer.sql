-- CF-247 s2133 (COORD-S1 release 116 item 3; S3-Build QA HOLDs 1 and 2 on #2463), rolled back. Nothing is sent: the requests the dispatcher
-- queues for pg_net are rolled back with everything else. Every other live dispatch is set aside first so the free slots are this test's.
--   (1) retry_answer: send A answers 500; the resend B carries no http and no answer of its own (A's kept as previous_http); a tick while B has
--       not answered leaves B unanswered; B's own answer (400 and its text) is then kept, with answered_request = B;
--   (2) max_on: a dispatch at the send limit, reader on: failed MAX_ATTEMPTS, the tick reports failed 1 and requeued 0;
--   (3) max_off: the same with the kill switch off.
-- A missing prerequisite fails the test (s2133-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare j1 uuid := gen_random_uuid(); j2 uuid := gen_random_uuid(); j3 uuid := gen_random_uuid(); e uuid := gen_random_uuid();
        r jsonb; q pipeline.reader_dispatch_queue; ra bigint; rb bigint; v_max int := security.pipeline_num_v1('reader.dispatch_max_attempts', 30)::int;
begin
  if v_max is null or v_max < 1 then raise exception 's2133-setup: the send limit setting is missing'; end if;
  update pipeline.reader_dispatch_queue set state = 'opened' where state in ('queued', 'dispatched');
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'cloudflare_reader.on';

  -- (1) send A
  insert into pipeline.reader_dispatch_queue (job_id, body, state, attempts, queued_at)
  values (j1, jsonb_build_object('action', 'dispatch', 'job_id', j1, 'route', 'page_text_v1', 'evidence_ids', jsonb_build_array(e),
                                 'settings', '{}'::jsonb, 'reader_version', 'page-text-v1', 'requested_by', 's2133-test', 'reason', 's2133 rolled-back test'),
          'queued', 0, now() - interval '1 minute');
  r := security.reader_dispatch_tick_v1(16);
  select * into q from pipeline.reader_dispatch_queue where job_id = j1;
  if q.state is distinct from 'dispatched' or not pg_input_is_valid(q.last_answer ->> 'request_id', 'bigint') then
    raise exception 's2133-setup: the dispatcher did not send the test dispatch (no free slot?): % %', r, q.last_answer; end if;
  ra := (q.last_answer ->> 'request_id')::bigint;
  insert into net._http_response (id, status_code, content, created) values (ra, 500, '{"error":"A-ITEMS"}', now());
  update pipeline.reader_dispatch_queue set dispatched_at = now() where job_id = j1;  -- not yet due for a resend
  r := security.reader_dispatch_tick_v1(16);
  select * into q from pipeline.reader_dispatch_queue where job_id = j1;
  if (q.last_answer ->> 'http')::int is distinct from 500 or q.last_answer ->> 'answered_request' is distinct from ra::text then
    raise exception '(1) A''s answer was not kept with its own request: %', q.last_answer; end if;
  -- resend B (A due again: its open never arrived)
  update pipeline.reader_dispatch_queue set dispatched_at = now() - interval '1 day',
         last_answer = last_answer || jsonb_build_object('first_sent_at', now()) where job_id = j1;
  r := security.reader_dispatch_tick_v1(16);
  select * into q from pipeline.reader_dispatch_queue where job_id = j1;
  rb := (q.last_answer ->> 'request_id')::bigint;
  if q.state is distinct from 'dispatched' or rb is null or rb = ra then raise exception 's2133-setup: B was not sent: % %', r, q.last_answer; end if;
  if q.last_answer ? 'http' or q.last_answer ? 'answer' or (q.last_answer -> 'previous_http')::int is distinct from 500 then
    raise exception '(1) the resend B inherited A''s answer: %', q.last_answer; end if;
  -- a tick before B answers
  update pipeline.reader_dispatch_queue set dispatched_at = now() where job_id = j1;
  r := security.reader_dispatch_tick_v1(16);
  select * into q from pipeline.reader_dispatch_queue where job_id = j1;
  if q.last_answer ? 'http' or q.last_answer ->> 'answered_request' = rb::text then
    raise exception '(1) B was marked answered before it answered: %', q.last_answer; end if;
  -- B answers
  insert into net._http_response (id, status_code, content, created) values (rb, 400, '{"error":"B-OWN"}', now());
  r := security.reader_dispatch_tick_v1(16);
  select * into q from pipeline.reader_dispatch_queue where job_id = j1;
  if (q.last_answer ->> 'http')::int is distinct from 400 or position('B-OWN' in coalesce(q.last_answer ->> 'answer', '')) = 0
     or q.last_answer ->> 'answered_request' is distinct from rb::text then
    raise exception '(1) B''s own answer was not kept: %', q.last_answer; end if;
  update pipeline.reader_dispatch_queue set state = 'opened' where state in ('queued', 'dispatched');

  -- (2) the send limit, reader on
  insert into pipeline.reader_dispatch_queue (job_id, body, state, attempts, queued_at, dispatched_at, last_answer)
  values (j2, jsonb_build_object('action', 'dispatch', 'job_id', j2, 'route', 'page_text_v1', 'evidence_ids', jsonb_build_array(e)), 'dispatched',
          v_max, now() - interval '1 minute', now() - interval '1 day', jsonb_build_object('first_sent_at', now()));
  r := security.reader_dispatch_tick_v1(16);
  select * into q from pipeline.reader_dispatch_queue where job_id = j2;
  if q.state is distinct from 'failed' or q.last_answer ->> 'failed' is distinct from 'MAX_ATTEMPTS'
     or (r ->> 'failed')::int is distinct from 1 or (r ->> 'requeued')::int is distinct from 0 then
    raise exception '(2) the send limit was not counted failed with the reader on: % %', r, q.last_answer; end if;

  -- (3) the send limit, reader off
  update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'cloudflare_reader.on';
  insert into pipeline.reader_dispatch_queue (job_id, body, state, attempts, queued_at, dispatched_at, last_answer)
  values (j3, jsonb_build_object('action', 'dispatch', 'job_id', j3, 'route', 'page_text_v1', 'evidence_ids', jsonb_build_array(e)), 'dispatched',
          v_max, now() - interval '1 minute', now() - interval '1 day', jsonb_build_object('first_sent_at', now()));
  r := security.reader_dispatch_tick_v1(16);
  select * into q from pipeline.reader_dispatch_queue where job_id = j3;
  if q.state is distinct from 'failed' or (r ->> 'off')::boolean is distinct from true
     or (r ->> 'failed')::int is distinct from 1 or (r ->> 'requeued')::int is distinct from 0 then
    raise exception '(3) the send limit was not counted failed with the reader off: % %', r, q.last_answer; end if;

  raise exception 'CF-DBTEST-PASSED s2133 (send limit %, 3 cases)', v_max;
end $t$;
