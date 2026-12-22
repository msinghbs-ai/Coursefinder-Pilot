-- CF-247 s2125 Engine-ReaderGateMaintenance: a reader submission whose job never opens stops holding its pages (COORD-S1 release 113 §1, P0, found
-- running Western Sydney: submission e8b365df, 21 Dec 2026 18:14 AEDT).
--   * Defect (generic, admission-blocking):
--       - public.svc_ondemand_submit_v1 takes the evidence ids it is given as they are; one NULL among them went into the dispatch body, the
--         dispatcher's item lookup (svc_reader_job_items_v1 through the API) refused the whole list ("invalid input syntax for type uuid"), the
--         callback answered 500 ITEMS on every send, and no reader job was ever opened;
--       - security.reader_dispatch_tick_v1 sent the same body again every reader.dispatch_wait_seconds until reader.dispatch_max_attempts (30), about
--         70 minutes, keeping no answer; all that time the dispatch counted as in flight, so every later submission of those pages came back
--         already_queued and nothing could read them.
--   * Fix:
--       - svc_ondemand_submit_v1 drops NULL and repeated evidence ids from the list it is given (first order kept) before anything else;
--       - the dispatcher strips any NULL id from a body it sends (records how many), keeps each send's request id and first send time, and records
--         the HTTP answer of the last send when it sends again (last_answer: http, answer);
--       - a dispatch first sent more than reader.dispatch_open_deadline_minutes ago (a new setting, G2) whose reader job has not opened is failed
--         with the reason NO_READER_JOB and its last answer; at the send limit the reason is MAX_ATTEMPTS. A failed dispatch is no longer in flight,
--         so its pages can be submitted again at once (svc_ondemand_submit_v1's in-flight check reads only queued and dispatched). Waiting for a
--         free slot before the first send never counts towards the deadline.
--   * No value is written. G3 untouched. Nothing dropped or deleted. No catalogue value in code. No job or schedule. One setting.
-- Replaces: the dispatcher's silent re-send until the send limit (a dispatch is failed with a reason after the open deadline); the submit's unchecked evidence list
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2125-dispatch-orphan-contract.spec.mjs; rolled-back database test supabase/tests/s2125_dispatch_orphan.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'reader.dispatch_open_deadline_minutes', 'Reads: fail a sent read whose job has not opened after',
        'A read sent to the reader whose job has not opened this long after its first send is failed with the reason NO_READER_JOB and its last answer, so its pages are no longer held as queued and can be submitted again.',
        'number', to_jsonb(20), 5, 720, 'minutes', 3815, 'CF-247 s2125 (release 113 §1)', 'Job sizes', 'security.reader_dispatch_tick_v1 (s2125)')
on conflict (toolset_key, key) do nothing;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2125 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2125 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- the submit: no NULL and no repeated evidence id
select pg_temp.cf_edit_def('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure, '3b1e8bc2db97743f277d15e994dbf7e9',
  array[
$o1$  if p_evidence is not null then
    v_ids := p_evidence;
$o1$],
  array[
$n1$  if p_evidence is not null then
    -- CF-247 s2125 (release 113 §1): NULL and repeated ids are dropped, first order kept; one NULL in a dispatch body refused the whole job
    v_ids := array(select u.x from unnest(p_evidence) with ordinality u(x, o) where u.x is not null group by u.x order by min(u.o));
$n1$]);

-- the dispatcher
do $pre$
begin
  if md5(replace(pg_get_functiondef('security.reader_dispatch_tick_v1(integer)'::regprocedure), chr(13), '')) <> '9b99d85765125c22ac4244582a1e9d0c' then
    raise exception 's2125 pre-check: security.reader_dispatch_tick_v1 changed since it was read'; end if;
end $pre$;

create or replace function security.reader_dispatch_tick_v1(p_batch integer)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
-- CF-247 s1636 dispatch queue; s2125 (release 113 §1): answers kept, NULL ids stripped, a dispatch whose job has not opened within the open deadline
-- after its first send is failed with a reason (NO_READER_JOB, MAX_ATTEMPTS) and stops holding its pages
declare v_wait int := security.pipeline_num_v1('reader.dispatch_wait_seconds', 120)::int; v_max int := security.pipeline_num_v1('reader.dispatch_max_attempts', 30)::int;
        v_deadline int := security.pipeline_num_v1('reader.dispatch_open_deadline_minutes', 20)::int;
        v_slots int; v_busy int; v_flight int; v_free int; v_sent int := 0; v_settled int := 0; v_again int := 0; v_failed int := 0; r record;
        v_req bigint; v_body jsonb; v_nulls int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(hashtext('cf247 reader dispatch tick'));  -- one dispatcher run at a time
  -- a dispatch whose reader job exists is settled: opened (or refused, with the job's own C47 receipt)
  update pipeline.reader_dispatch_queue q set state = case when j.state = 'refused' then 'refused' else 'opened' end, opened_at = coalesce(q.opened_at, now()),
         last_answer = coalesce(q.last_answer, '{}'::jsonb) || jsonb_build_object('job_state', j.state, 'refused', j.refused)
    from pipeline.reader_jobs j where j.id = q.job_id and q.state in ('queued', 'dispatched');
  get diagnostics v_settled = row_count;
  -- s2125: the answer of the last send of a dispatch whose open has not arrived is kept
  update pipeline.reader_dispatch_queue q
     set last_answer = coalesce(q.last_answer, '{}'::jsonb) || jsonb_build_object('http', h.status_code, 'answer', left(coalesce(h.content::text, h.error_msg, ''), 500))
    from net._http_response h
   where q.state = 'dispatched' and pg_input_is_valid(q.last_answer ->> 'request_id', 'bigint') and h.id = (q.last_answer ->> 'request_id')::bigint
     and (q.last_answer ->> 'answered_request') is distinct from (q.last_answer ->> 'request_id');
  update pipeline.reader_dispatch_queue q set last_answer = q.last_answer || jsonb_build_object('answered_request', q.last_answer ->> 'request_id')
   where q.state = 'dispatched' and q.last_answer ? 'http' and (q.last_answer ->> 'answered_request') is distinct from (q.last_answer ->> 'request_id');
  -- s2125: a dispatch first sent more than the open deadline ago whose job has not opened is failed with its reason; it no longer holds its pages
  update pipeline.reader_dispatch_queue q set state = 'failed',
         last_answer = coalesce(q.last_answer, '{}'::jsonb) || jsonb_build_object('failed', 'NO_READER_JOB', 'failed_at', now(), 'deadline_minutes', v_deadline, 'attempts', q.attempts)
   where q.state in ('queued', 'dispatched') and q.attempts >= 1
     and coalesce(case when pg_input_is_valid(q.last_answer ->> 'first_sent_at', 'timestamptz') then (q.last_answer ->> 'first_sent_at')::timestamptz end, q.dispatched_at)
         < now() - make_interval(mins => v_deadline)
     and not exists (select 1 from pipeline.reader_jobs j where j.id = q.job_id);
  get diagnostics v_failed = row_count;
  -- a sent dispatch whose open has not arrived is sent again (its open failed or its answer was lost), until the send limit
  update pipeline.reader_dispatch_queue q set state = case when q.attempts >= v_max then 'failed' else 'queued' end,
         last_answer = case when q.attempts >= v_max
                            then coalesce(q.last_answer, '{}'::jsonb) || jsonb_build_object('failed', 'MAX_ATTEMPTS', 'failed_at', now(), 'attempts', q.attempts)
                            else q.last_answer end
   where q.state = 'dispatched' and q.dispatched_at < now() - make_interval(secs => v_wait);
  get diagnostics v_again = row_count;
  if security.pipeline_num_v1('cloudflare_reader.on', 0) < 1 then  -- the kill switch: the work waits, it is not refused
    return jsonb_build_object('ok', true, 'off', true, 'settled', v_settled, 'requeued', v_again, 'failed', v_failed, 'sent', 0);
  end if;
  v_slots := greatest(1, least(security.pipeline_num_v1('cloudflare_reader.slots', 16)::int, 16));  -- fixed: the gateway lists 16 slots
  select count(distinct b.slot) into v_busy from security.reader_slot_busy_v1() b
   where b.slot in (select 'reader-' || lpad(s::text, 2, '0') from generate_series(1, v_slots) s);
  select count(*) into v_flight from pipeline.reader_dispatch_queue q where q.state = 'dispatched';
  v_free := greatest(v_slots - v_busy - v_flight, 0);
  for r in select q.job_id, q.body from pipeline.reader_dispatch_queue q where q.state = 'queued'
            order by q.queued_at, q.job_id limit least(v_free, greatest(coalesce(p_batch, 0), 0)) for update skip locked loop
    -- s2125: a NULL id is never sent (one refused the whole list)
    v_body := r.body; v_nulls := 0;
    if jsonb_typeof(r.body -> 'evidence_ids') = 'array' then
      select count(*) filter (where x = 'null'::jsonb) into v_nulls from jsonb_array_elements(r.body -> 'evidence_ids') x;
      if v_nulls > 0 then
        v_body := jsonb_set(r.body, '{evidence_ids}', coalesce((select jsonb_agg(x) from jsonb_array_elements(r.body -> 'evidence_ids') x where x <> 'null'::jsonb), '[]'::jsonb));
      end if;
    end if;
    v_req := pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', v_body);
    update pipeline.reader_dispatch_queue set state = 'dispatched', attempts = attempts + 1, dispatched_at = now(),
           last_answer = coalesce(last_answer, '{}'::jsonb) || jsonb_build_object('request_id', v_req, 'sent_at', now(),
                           'first_sent_at', coalesce(last_answer ->> 'first_sent_at', now()::text))
                         || case when v_nulls > 0 then jsonb_build_object('null_ids_stripped', v_nulls) else '{}'::jsonb end
     where job_id = r.job_id;
    v_sent := v_sent + 1;
  end loop;
  return jsonb_build_object('ok', true, 'slots', v_slots, 'busy', v_busy, 'in_flight', v_flight, 'free', v_free, 'sent', v_sent, 'settled', v_settled, 'requeued', v_again,
                            'failed', v_failed, 'waiting', (select count(*) from pipeline.reader_dispatch_queue q where q.state = 'queued'));
end $function$;  -- create or replace keeps the function's grants

-- read-back
do $rb$
begin
  if position('where u.x is not null group by u.x order by min(u.o)' in pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) = 0 then
    raise exception 's2125 read-back: the submit keeps NULL ids'; end if;
  if position('''failed'', ''NO_READER_JOB''' in pg_get_functiondef('security.reader_dispatch_tick_v1(integer)'::regprocedure)) = 0 then
    raise exception 's2125 read-back: the dispatcher has no open deadline'; end if;
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'reader.dispatch_open_deadline_minutes') then
    raise exception 's2125 read-back: the setting is missing'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2125 read-back: build drift is not empty'; end if;
end $rb$;
