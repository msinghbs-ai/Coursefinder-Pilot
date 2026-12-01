-- CF-247 s1516 (S1-Build; Platform Admin 1 Dec 2026 20:59 AEDT, "Event Recording & Observability Hardening": "No Silent Cron Success" and
-- "Resolve search_refresh_signals (29,749 queued, 0 completed)").
-- 1. Outcome codes. pipeline.mode_outcome_ledger gains gate_code, next_action and remediation_owner (new columns beside; the course description
--    admissions pattern of a coded reason, a next action and an owner). A BEFORE INSERT trigger fills them from the row the worker already
--    reports (status, outcome, failed, hold_reason, detail.error): statement time-out (57014), lock time-out (55P03), other SQL errors, worker
--    failures (5xx), partial failures, zero-work errors and budget holds. Rows of the last 7 days are classified once. Nothing else changes in
--    how workers report; no new table or job.
-- 2. Search refresh signals. Layer 4 and machine admissions write pipeline.search_refresh_signals, but nothing read them: 29,749 queued since
--    24 Sep 2026. security.search_signal_bridge_v1 hands the oldest queued signals to the existing scoped refresh queue
--    (search.course_refresh_request_v1: a course signal is that course, a provider signal is the provider's courses) and marks them completed.
--    It is bounded: batch.search_signal_bridge signals a run, and nothing is handed over while the open refresh queue holds
--    search.signal_bridge_max_open courses or more. It runs first in the existing per-minute job search-course-refresh (command extended; no new
--    job). Live-read sections (entry requirements) are already current in Website v3; the refresh keeps the projected fields current.
-- G1: no new job (search-course-refresh's command is extended). G2: both limits are settings. G3: not the consumer API; 75/48 checked.
-- Locks and Layer 4 checked. Nothing dropped or deleted.
-- Replaces: nothing (new columns, a trigger function and a bridge function; the job command gains the bridge call).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the column, trigger and job edits

create temp table s1516_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows, (select count(*) from cron.job where active) cron_active,
       (select count(*) from pipeline.layer4_review_items where status in ('approved', 'edited_approved', 'rejected')) decided,
       (select count(*) from pipeline.search_refresh_signals) signals;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if (select command from cron.job where jobname = 'search-course-refresh') <> 'select security.search_course_refresh_drain_v1(security.pipeline_num_v1(''batch.search_course_refresh'', 300)::int)'
     and position('search_signal_bridge_v1' in (select command from cron.job where jobname = 'search-course-refresh')) = 0 then
    raise exception 'pre-check: search-course-refresh command changed since it was read';
  end if;
end $pre$;

-- 1. outcome codes
alter table pipeline.mode_outcome_ledger add column if not exists gate_code text;
alter table pipeline.mode_outcome_ledger add column if not exists next_action text;
alter table pipeline.mode_outcome_ledger add column if not exists remediation_owner text;
comment on column pipeline.mode_outcome_ledger.gate_code is 'CF-247 s1516: why the run did not fully succeed (SQL_57014_TIMEOUT, SQL_55P03_LOCK_TIMEOUT, SQL_ERROR, WORKER_FAILED, PARTIAL_FAILURE, ZERO_WORK_ERROR, BUDGET_HELD); null for a clean or idle run.';
comment on column pipeline.mode_outcome_ledger.next_action is 'CF-247 s1516: what to do about gate_code.';
comment on column pipeline.mode_outcome_ledger.remediation_owner is 'CF-247 s1516: who acts on gate_code (S1-Build for code and data faults, Platform Admin for spend limits).';

create or replace function security.mode_outcome_code_v1(p_status integer, p_outcome text, p_failed integer, p_error text, p_hold text) returns text[]
language sql immutable set search_path to ''
as $f$
-- CF-247 s1516: {gate_code, next_action, remediation_owner} of one reported run; the SQL error words are read from the error text only
select case
  when (coalesce(p_status, 0) >= 500 or p_outcome = 'failed' or coalesce(p_failed, 0) > 0 or coalesce(p_error, '') <> '')
       and lower(coalesce(p_error, '') || ' ' || coalesce(p_hold, '')) ~ 'canceling statement due to statement timeout|57014' then  -- fixed: classification rule
    array['SQL_57014_TIMEOUT', 'Split or shrink the batch, or speed up the statement named in the error; the lane retries on its next run', 'S1-Build']
  when (coalesce(p_status, 0) >= 500 or p_outcome = 'failed' or coalesce(p_failed, 0) > 0 or coalesce(p_error, '') <> '')
       and lower(coalesce(p_error, '') || ' ' || coalesce(p_hold, '')) ~ 'canceling statement due to lock timeout|lock_not_available|55p03' then  -- fixed: classification rule
    array['SQL_55P03_LOCK_TIMEOUT', 'Find the competing writer; the lane retries on its next run', 'S1-Build']
  when lower(coalesce(p_error, '')) ~ 'ambiguous|does not exist|syntax error|violates|invalid input|division by zero|out of range|null value in column|permission denied' then  -- fixed: classification rule
    array['SQL_ERROR', 'Fix the database function or data named in the error, then confirm the next run records work', 'S1-Build']
  when coalesce(p_status, 0) >= 500 or p_outcome = 'failed' then
    array['WORKER_FAILED', 'Read the error in detail; fix and redeploy the worker or the function it calls', 'S1-Build']
  when lower(coalesce(p_hold, '')) ~ 'held:budget|budget gate|spend cap|credit floor' then  -- fixed: classification rule
    array['BUDGET_HELD', 'Wait for the next day, or raise the cap on Settings with a reason', 'Platform Admin']
  when coalesce(p_failed, 0) > 0 then
    array['PARTIAL_FAILURE', 'Read the failed items in detail and fix their cause', 'S1-Build']
  when p_outcome = 'zero_work_error' then
    array['ZERO_WORK_ERROR', 'Check why the lane leased nothing while work is due (claim rule or lease)', 'S1-Build']
end
$f$;
comment on function security.mode_outcome_code_v1(integer, text, integer, text, text) is 'CF-247 s1516: gate_code, next_action and remediation_owner of a reported worker run (statement and lock time-outs, SQL errors, worker failures, budget holds, partial failures, zero-work errors).';

create or replace function security.mode_outcome_classify_v1() returns trigger
language plpgsql set search_path to ''
as $f$
-- CF-247 s1516: BEFORE INSERT on pipeline.mode_outcome_ledger
declare c text[];
begin
  if new.gate_code is null then
    c := security.mode_outcome_code_v1(new.status, new.outcome, new.failed, new.detail->>'error', new.hold_reason);
    if c is not null then new.gate_code := c[1]; new.next_action := c[2]; new.remediation_owner := c[3]; end if;
  end if;
  return new;
end $f$;
comment on function security.mode_outcome_classify_v1() is 'CF-247 s1516: BEFORE INSERT trigger of pipeline.mode_outcome_ledger: fills gate_code, next_action and remediation_owner with security.mode_outcome_code_v1.';

create or replace trigger mode_outcome_classify before insert on pipeline.mode_outcome_ledger for each row execute function security.mode_outcome_classify_v1();

-- the last 7 days, once, so the screens show the current faults with their codes
update pipeline.mode_outcome_ledger l set gate_code = c.k[1], next_action = c.k[2], remediation_owner = c.k[3]
  from (select m.id, security.mode_outcome_code_v1(m.status, m.outcome, m.failed, m.detail->>'error', m.hold_reason) k
          from pipeline.mode_outcome_ledger m where m.run_at > now() - interval '7 days' and m.gate_code is null) c  -- fixed: one-off classification window
 where l.id = c.id and c.k is not null;

-- 2. search refresh signals
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'batch.search_signal_bridge', 'Search refresh signals: handed over a run',
   'How many queued search refresh signals (Layer 4 and machine admissions) the per-minute search refresh hands to the scoped refresh queue in one run.',
   'number', to_jsonb(200), 1, 2000, 'signals', 2310, 'Search', 'security.search_signal_bridge_v1 (job search-course-refresh)', 'CF-247 s1516 (Platform Admin 1 Dec 2026 20:59)'),
  ('pipeline', 'search.signal_bridge_max_open', 'Search refresh signals: open queue limit',
   'No signal is handed over while the scoped refresh queue already holds this many courses waiting, so the backlog drains without crowding new changes.',
   'number', to_jsonb(2000), 100, 20000, 'courses', 2311, 'Search', 'security.search_signal_bridge_v1 (job search-course-refresh)', 'CF-247 s1516 (Platform Admin 1 Dec 2026 20:59)')
on conflict do nothing;

create or replace function security.search_signal_bridge_v1(p_limit integer) returns jsonb
language plpgsql security definer set search_path to ''
as $f$
-- CF-247 s1516: queued search refresh signals go to the existing scoped refresh queue, oldest first, bounded, and are marked completed
declare v_ids uuid[]; v_courses uuid[]; v_open integer; v_q integer := 0; v_n integer := 0;
        v_max_open integer := security.pipeline_num_v1('search.signal_bridge_max_open', 2000)::int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  select count(distinct q.course_id) into v_open from search.course_refresh_requests q where q.processed_at is null;
  if v_open >= v_max_open then
    return jsonb_build_object('held', 'the scoped refresh queue is full', 'open_courses', v_open,
                              'queued_signals', (select count(*) from pipeline.search_refresh_signals s where s.status = 'queued'));
  end if;
  select array_agg(z.id order by z.created_at) into v_ids
    from (select s.id, s.created_at from pipeline.search_refresh_signals s where s.status = 'queued'
           order by s.created_at limit greatest(coalesce(p_limit, 0), 1) for update skip locked) z;
  if v_ids is null then return jsonb_build_object('signals', 0, 'queued_signals', 0); end if;
  select array_agg(distinct x.c) into v_courses from (
    select s.entity_id c from pipeline.search_refresh_signals s where s.id = any (v_ids) and s.entity_type = 'course'
    union
    select co.id from pipeline.search_refresh_signals s join catalogue.courses co on co.provider_id = s.entity_id where s.id = any (v_ids) and s.entity_type = 'provider') x;
  if v_courses is not null then v_q := search.course_refresh_request_v1(v_courses, 'search refresh signals (s1516 bridge)'); end if;
  update pipeline.search_refresh_signals set status = 'completed', completed_at = now() where id = any (v_ids) and status = 'queued';
  get diagnostics v_n = row_count;
  return jsonb_build_object('signals', v_n, 'courses_queued', v_q, 'open_courses_before', v_open,
                            'queued_signals', (select count(*) from pipeline.search_refresh_signals s where s.status = 'queued'));
end $f$;
comment on function security.search_signal_bridge_v1(integer) is 'CF-247 s1516: hands the oldest queued pipeline.search_refresh_signals to search.course_refresh_request_v1 (course, or the provider''s courses), at most batch.search_signal_bridge a run and only while the open refresh queue is under search.signal_bridge_max_open courses; marks them completed.';
revoke all on function security.search_signal_bridge_v1(integer) from public, anon, authenticated;

select cron.alter_job((select j.jobid from cron.job j where j.jobname = 'search-course-refresh'),
  command => 'select security.search_signal_bridge_v1(security.pipeline_num_v1(''batch.search_signal_bridge'', 200)::int); select security.search_course_refresh_drain_v1(security.pipeline_num_v1(''batch.search_course_refresh'', 300)::int)');

update pipeline.automation_catalogue
   set description = 'Every minute: first hands up to batch.search_signal_bridge queued search refresh signals (Layer 4 and machine admissions) to the queue below while it holds fewer than search.signal_bridge_max_open courses (s1516), then refreshes up to batch.search_course_refresh courses queued in search.course_refresh_requests with the scoped search refresh, when no full search refresh is running. No Firecrawl and no AI.'
 where jobname = 'search-course-refresh';

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1516_before;
  if (select count(*) from pg_trigger where tgrelid = 'pipeline.mode_outcome_ledger'::regclass and tgname = 'mode_outcome_classify') <> 1 then raise exception 'post-check: trigger missing'; end if;
  if position('search_signal_bridge_v1' in (select command from cron.job where jobname = 'search-course-refresh')) = 0 then raise exception 'post-check: job command not extended'; end if;
  if position('s1516' in (select description from pipeline.automation_catalogue where jobname = 'search-course-refresh')) = 0 then raise exception 'post-check: catalogue not updated'; end if;
  if (security.search_signal_bridge_v1(0))->>'signals' is null and (security.search_signal_bridge_v1(0))->>'held' is null then raise exception 'post-check: bridge did not answer'; end if;
  if (select count(*) from pipeline.search_refresh_signals) <> b.signals then raise exception 'post-check: signals added or removed'; end if;
  if (select count(*) from pipeline.mode_outcome_ledger where run_at > now() - interval '1 day' and status >= 500 and gate_code is null) > 0 then raise exception 'post-check: a failed run has no gate code'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
  if (select count(*) from pipeline.layer4_review_items where status in ('approved', 'edited_approved', 'rejected')) <> b.decided then raise exception 'post-check: Layer 4 decisions changed'; end if;
end $post$;
