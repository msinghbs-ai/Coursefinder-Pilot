-- CF-247 s1517 (S1-Build; Platform Admin 1 Dec 2026 21:27 AEDT, DW-33 queue items 1 and 6: scholarship stored-evidence drain, "inspect the 786
-- zero-work errors", "populate remediation_owner / next_action on active integration_issues (96/98 missing owner)").
-- 1. Scholarship candidates. While s1500's ambiguous alias failed every svc_scholarship_candidate_record call (1 Dec 2026 00:10 to 09:58 UTC),
--    each lease still counted an attempt and none was given back, so 516 unread candidates reached the 3-attempt limit and can no longer be
--    leased (all leased that day). Those whose last lease falls inside the outage get their attempts back (0) and are due again. Nothing else
--    about them changes; DR-15 parking and the free direct read first still apply (s1199, s1500).
-- 2. Zero-work codes. Of the 786 ZERO_WORK_ERROR runs in 24 h, 408 (scholarship_ai) and 79 (scholarship_discover) are "every item waited:
--    waiting_scraper" and 282 (entry_ai) "every item waited: credits_refused": spend holds, not stalled lanes. They get their own codes
--    (WAITING_SCRAPER, CREDITS_REFUSED, owner Platform Admin); a run that did nothing with an error in its answer stays ZERO_WORK_ERROR.
-- 3. Active integration issues. 96 of the 98 issues in needs_release or needs_decision have no remediation owner. needs_release gets owner
--    engineering (remediation_status engineering_open), needs_decision gets owner platform_admin; the next action is written in
--    remediation_evidence. A trigger keeps this for issues that move into either state later. The controller's own fields (ops_state,
--    next_action_at, diagnosis, remedy) are not touched.
-- G1: no job. G2: no operational value. G3: not the consumer API; 75/48 checked. Locks, Layer 4 and cron checked. Nothing dropped or deleted.
-- Replaces: security.mode_outcome_code_v1 (s1516; adds two spend-hold codes).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function and trigger edits

create temp table s1517_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows,
       (select count(*) from pipeline.layer4_review_items where status in ('approved', 'edited_approved', 'rejected')) decided,
       (select count(*) from pipeline.scholarship_page_candidates) cands,
       (select count(*) from pipeline.scholarship_page_candidates where read_status is null and attempts >= 3
           and leased_until >= '2026-12-01 00:10:00+00' and leased_until < '2026-12-01 10:00:00+00') to_restore;  -- fixed: the s1500 outage window

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if position('s1516' in pg_get_functiondef('security.mode_outcome_code_v1(integer,text,integer,text,text)'::regprocedure)) = 0 then
    raise exception 'pre-check: mode_outcome_code_v1 is not the s1516 definition';
  end if;
end $pre$;

-- 1. attempts given back to the candidates the outage used up
update pipeline.scholarship_page_candidates set attempts = 0, leased_until = null, next_read_at = now()
 where read_status is null and attempts >= 3
   and leased_until >= '2026-12-01 00:10:00+00' and leased_until < '2026-12-01 10:00:00+00';  -- fixed: the s1500 outage window
insert into pipeline.admin_control_events (area, action, target, detail, actor)
select 'scholarships', 'attempts_restored', 'pipeline.scholarship_page_candidates',
       jsonb_build_object('candidates', b.to_restore, 'window_utc', '2026-12-01 00:10 to 10:00', 'cause', 's1500 ambiguous alias (fixed by s1514)',
                          'change', 's1517', 'reason', 'Platform Admin 1 Dec 2026 21:27 AEDT: drain stored-evidence scholarship batches'), null
  from s1517_before b;

-- 2. spend holds get their own codes
create or replace function security.mode_outcome_code_v1(p_status integer, p_outcome text, p_failed integer, p_error text, p_hold text) returns text[]
language sql immutable set search_path to ''
as $f$
-- CF-247 s1516 (s1517: waiting_scraper and credits_refused): {gate_code, next_action, remediation_owner} of one reported run; the SQL error words are read from the error text only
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
  when lower(coalesce(p_hold, '')) ~ 'every item waited: waiting_scraper' then  -- fixed: classification rule (s1517)
    array['WAITING_SCRAPER', 'Paid page reads are held by the Firecrawl per-university cap or the scholarship spend rule (DR-15); free direct reads continue. Raise the Firecrawl share on Settings, or open an on-demand request', 'Platform Admin']
  when lower(coalesce(p_hold, '')) ~ 'every item waited: credits_refused' then  -- fixed: classification rule (s1517)
    array['CREDITS_REFUSED', 'The Firecrawl daily budget refused the paid reads; they resume the next day, or raise firecrawl.daily_budget_total on Settings with a reason', 'Platform Admin']
  when lower(coalesce(p_hold, '')) ~ 'held:budget|budget gate|spend cap|credit floor' then  -- fixed: classification rule
    array['BUDGET_HELD', 'Wait for the next day, or raise the cap on Settings with a reason', 'Platform Admin']
  when coalesce(p_failed, 0) > 0 then
    array['PARTIAL_FAILURE', 'Read the failed items in detail and fix their cause', 'S1-Build']
  when p_outcome = 'zero_work_error' then
    array['ZERO_WORK_ERROR', 'Check why the lane leased nothing while work is due (claim rule or lease)', 'S1-Build']
end
$f$;
comment on function security.mode_outcome_code_v1(integer, text, integer, text, text) is 'CF-247 s1516 and s1517: gate_code, next_action and remediation_owner of a reported worker run (statement and lock time-outs, SQL errors, worker failures, scraper and credit holds, budget holds, partial failures, zero-work errors).';

update pipeline.mode_outcome_ledger l set gate_code = c.k[1], next_action = c.k[2], remediation_owner = c.k[3]
  from (select m.id, security.mode_outcome_code_v1(m.status, m.outcome, m.failed, m.detail->>'error', m.hold_reason) k
          from pipeline.mode_outcome_ledger m where m.run_at > now() - interval '7 days' and m.gate_code = 'ZERO_WORK_ERROR') c  -- fixed: one-off reclassification window
 where l.id = c.id and c.k is not null and c.k[1] <> 'ZERO_WORK_ERROR';

-- 3. owners of active integration issues
create or replace function security.integration_issue_owner_v1() returns trigger
language plpgsql set search_path to ''
as $f$
-- CF-247 s1517: an issue in needs_release or needs_decision with no remediation owner gets one, with its next action in remediation_evidence
begin
  if new.remediation_owner is null and new.ops_state in ('needs_release', 'needs_decision') then
    if new.ops_state = 'needs_release' then
      new.remediation_owner := 'engineering';
      new.remediation_status := coalesce(new.remediation_status, 'engineering_open');
      new.remediation_evidence := coalesce(new.remediation_evidence, '{}'::jsonb) || jsonb_build_object('next_action', 'Release the fix this issue waits for, then let the controller verify it on a later run', 'owner_set_by', 's1517');
    else
      new.remediation_owner := 'platform_admin';
      new.remediation_evidence := coalesce(new.remediation_evidence, '{}'::jsonb) || jsonb_build_object('next_action', 'Decide the open question recorded in the issue (Platform Admin), then engineering acts on the decision', 'owner_set_by', 's1517');
    end if;
  end if;
  return new;
end $f$;
comment on function security.integration_issue_owner_v1() is 'CF-247 s1517: BEFORE INSERT OR UPDATE trigger of pipeline.integration_issues: needs_release gets owner engineering (engineering_open), needs_decision owner platform_admin, each with a next action in remediation_evidence, when no owner is recorded.';
create or replace trigger integration_issue_owner before insert or update on pipeline.integration_issues for each row execute function security.integration_issue_owner_v1();

-- the current ones, once (the trigger fills the owner on this update)
update pipeline.integration_issues set updated_at = now()
 where remediation_owner is null and ops_state in ('needs_release', 'needs_decision');

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1517_before;
  if exists (select 1 from pipeline.scholarship_page_candidates where read_status is null and attempts >= 3
              and leased_until >= '2026-12-01 00:10:00+00' and leased_until < '2026-12-01 10:00:00+00') then raise exception 'post-check: an outage candidate still has no attempts'; end if;  -- fixed: the s1500 outage window
  if (select count(*) from pipeline.scholarship_page_candidates) <> b.cands then raise exception 'post-check: candidates added or removed'; end if;
  if exists (select 1 from pipeline.integration_issues where remediation_owner is null and ops_state in ('needs_release', 'needs_decision')) then raise exception 'post-check: an active issue has no owner'; end if;
  if (security.mode_outcome_code_v1(200, 'zero_work_error', 0, null, 'every item waited: waiting_scraper'))[1] <> 'WAITING_SCRAPER' then raise exception 'post-check: waiting_scraper code'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
  if (select count(*) from pipeline.layer4_review_items where status in ('approved', 'edited_approved', 'rejected')) <> b.decided then raise exception 'post-check: Layer 4 decisions changed'; end if;
  raise notice 'CF-247 s1517: % scholarship candidate(s) given their attempts back', b.to_restore;
end $post$;
