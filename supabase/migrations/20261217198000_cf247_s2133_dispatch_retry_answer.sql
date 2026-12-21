-- CF-247 s2133 Engine-ReaderGateMaintenance: a resend never inherits the previous send's answer, and a dispatch failed at the send limit is
-- counted failed (COORD-S1 release 116 item 3; MARATHON-PLAN-22-23-DEC §4 item 5; S3-Build QA HOLDs on #2463, 21 Dec 2026 20:18:47, items 1 and 2).
--   * Faults (live definition read 21 Dec 2026 23:55 AEDT, security.reader_dispatch_tick_v1 from s2125):
--       - a resend B keeps send A's `http` and `answer` in last_answer; the next tick then marks B answered (`answered_request` = B) although B
--         has not answered, and B's own answer, when it arrives, is never kept (the answer update skips an answered request);
--       - the resend step counts every row it touches as requeued, so a dispatch failed MAX_ATTEMPTS at the send limit is reported requeued 1,
--         failed 0, with the reader on and off.
--   * Fix:
--       - each send clears the previous `http` and `answer` (kept as `previous_http`); `answered_request` is set only by the update that stores
--         that request's own answer, never by a separate step;
--       - the resend step counts by the state it leaves: queued rows are `requeued`, MAX_ATTEMPTS rows are added to `failed` (both answers, the
--         kill switch on or off).
--   QA item 3 (an expired enrichment lease with no dispatch must release its inputs) is not in this change; it follows with release 118 §5.
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the inherited answer on a resend; MAX_ATTEMPTS counted as requeued
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2133-dispatch-retry-answer-contract.spec.mjs; rolled-back database test supabase/tests/s2133_dispatch_retry_answer.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2133 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2133 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.reader_dispatch_tick_v1(integer)'::regprocedure, '8c3748056d75033635febd8327d94615',
  array[
$oa$        v_req bigint; v_body jsonb; v_nulls int;$oa$,
$ob$     set last_answer = coalesce(q.last_answer, '{}'::jsonb) || jsonb_build_object('http', h.status_code, 'answer', left(coalesce(h.content::text, h.error_msg, ''), 500))$ob$,
$oc$  update pipeline.reader_dispatch_queue q set last_answer = q.last_answer || jsonb_build_object('answered_request', q.last_answer ->> 'request_id')
   where q.state = 'dispatched' and q.last_answer ? 'http' and (q.last_answer ->> 'answered_request') is distinct from (q.last_answer ->> 'request_id');$oc$,
$od$  update pipeline.reader_dispatch_queue q set state = case when q.attempts >= v_max then 'failed' else 'queued' end,$od$,
$oe$   where q.state = 'dispatched' and q.dispatched_at < now() - make_interval(secs => v_wait);
  get diagnostics v_again = row_count;$oe$,
$of$           last_answer = coalesce(last_answer, '{}'::jsonb) || jsonb_build_object('request_id', v_req, 'sent_at', now(),$of$],
  array[
$na$        v_req bigint; v_body jsonb; v_nulls int; v_maxed int := 0;  -- CF-247 s2133$na$,
$nb$     -- CF-247 s2133 (QA HOLD 1 on #2463): the answer and the request it answers are stored together, by this update only
     set last_answer = coalesce(q.last_answer, '{}'::jsonb) || jsonb_build_object('http', h.status_code, 'answer', left(coalesce(h.content::text, h.error_msg, ''), 500),
                                                                                  'answered_request', q.last_answer ->> 'request_id')$nb$,
$nc$  -- CF-247 s2133: no separate step marks a request answered (a resend used to inherit the previous answer and be marked answered)$nc$,
$nd$  -- CF-247 s2133 (QA HOLD 2 on #2463): counted by the state each row is left in (requeued, or failed MAX_ATTEMPTS)
  with u as (
  update pipeline.reader_dispatch_queue q set state = case when q.attempts >= v_max then 'failed' else 'queued' end,$nd$,
$ne$   where q.state = 'dispatched' and q.dispatched_at < now() - make_interval(secs => v_wait)
  returning q.state)
  select count(*) filter (where u.state = 'queued'), count(*) filter (where u.state = 'failed') into v_again, v_maxed from u;
  v_failed := v_failed + v_maxed;$ne$,
$nf$           -- CF-247 s2133: a send starts with no answer; the previous send's answer is kept as previous_http
           last_answer = (coalesce(last_answer, '{}'::jsonb) - 'http' - 'answer')
                         || case when last_answer ? 'http' then jsonb_build_object('previous_http', last_answer -> 'http') else '{}'::jsonb end
                         || jsonb_build_object('request_id', v_req, 'sent_at', now(),$nf$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.reader_dispatch_tick_v1(integer)'::regprocedure);
begin
  if strpos(d, '''answered_request'', q.last_answer ->> ''request_id'')') = 0 or strpos(d, 'q.last_answer ? ''http'' and (q.last_answer ->> ''answered_request'')') > 0 then
    raise exception 's2133 read-back: a request can still be marked answered without its own answer'; end if;
  if strpos(d, '(coalesce(last_answer, ''{}''::jsonb) - ''http'' - ''answer'')') = 0 then
    raise exception 's2133 read-back: a send still inherits the previous answer'; end if;
  if strpos(d, 'v_failed := v_failed + v_maxed;') = 0 then raise exception 's2133 read-back: MAX_ATTEMPTS is not counted failed'; end if;
end $rb$;
