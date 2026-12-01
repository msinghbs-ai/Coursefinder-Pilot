-- CF-247 s1519 (S1-Build; SS-Programme-Control PC-20261201-2150-RECONCILE-EVIDENCE and PC-20261201-2200-FOLLOWUP, DW-33.2): outcome codes are
-- written from the run's final state.
-- Cause (proved by SS-Programme-Control, 1 Dec 2026 21:50 AEDT): public.svc_worker_report_v1 inserts a ledger row without outcome, lane outcome or
-- hold reason, the s1516 BEFORE INSERT trigger classifies that partial row, and the reporter then UPDATEs outcome, lane_outcome and hold_reason;
-- the trigger never saw the final state. Rows 500476 and 500477 (scholarship_ai, waiting_scraper) and 500478 (entry_ai, credits_refused) kept a
-- NULL gate_code although the rule gives WAITING_SCRAPER, WAITING_SCRAPER and CREDITS_REFUSED.
-- Fix at the final-state boundary: the trigger also runs on UPDATE of status, outcome, failed, detail and hold_reason, and always recomputes the
-- three fields from the row as it stands (security.mode_outcome_code_v1, unchanged), so the reporter's own last update sets them. Rows since s1516
-- went live (1 Dec 2026 10:15 UTC) are recomputed once.
-- Also: an active integration issue that already had an owner but no next action (IQ-00029, IQ-00241) gets its next action; the s1517 trigger
-- now fills a missing next action as well as a missing owner, never replacing an owner or a next action already recorded.
-- G1: no job. G2: no value. G3: not the consumer API; 75/48 checked. Locks and cron checked. Nothing dropped or deleted.
-- Replaces: security.mode_outcome_classify_v1 (s1516, md5 c0ff92eb36e2a08ac3142e0b21c550de) and trigger mode_outcome_classify (insert only);
--           security.integration_issue_owner_v1 (s1517).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the trigger and function edits

create temp table s1519_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows,
       (select count(*) from pipeline.layer4_review_items where status in ('approved', 'edited_approved', 'rejected')) decided;

do $pre$
declare v jsonb := security.consumer_api_check_v1(); d text := pg_get_functiondef('security.mode_outcome_classify_v1()'::regprocedure);
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if position('s1519' in d) = 0 and md5(d) <> 'c0ff92eb36e2a08ac3142e0b21c550de' then
    raise exception 'pre-check: mode_outcome_classify_v1 changed since it was read (live md5 %)', md5(d);
  end if;
  if position('s1517' in pg_get_functiondef('security.mode_outcome_code_v1(integer,text,integer,text,text)'::regprocedure)) = 0 then
    raise exception 'pre-check: mode_outcome_code_v1 is not the s1517 rule';
  end if;
end $pre$;

create or replace function security.mode_outcome_classify_v1() returns trigger
language plpgsql set search_path to ''
as $f$
-- CF-247 s1516, s1519: BEFORE INSERT OR UPDATE on pipeline.mode_outcome_ledger; the codes always follow the row as it stands, so the reporter's
-- final update of outcome and hold reason decides them
declare c text[];
begin
  c := security.mode_outcome_code_v1(new.status, new.outcome, new.failed, new.detail->>'error', new.hold_reason);
  new.gate_code := c[1]; new.next_action := c[2]; new.remediation_owner := c[3];
  return new;
end $f$;
comment on function security.mode_outcome_classify_v1() is 'CF-247 s1516 and s1519: BEFORE INSERT OR UPDATE trigger of pipeline.mode_outcome_ledger: gate_code, next_action and remediation_owner from security.mode_outcome_code_v1 on the row''s current status, outcome, failures, error and hold reason.';

create or replace trigger mode_outcome_classify before insert or update of status, outcome, failed, detail, hold_reason on pipeline.mode_outcome_ledger
  for each row execute function security.mode_outcome_classify_v1();

-- rows since s1516 went live, once
update pipeline.mode_outcome_ledger l set gate_code = c.k[1], next_action = c.k[2], remediation_owner = c.k[3]
  from (select m.id, security.mode_outcome_code_v1(m.status, m.outcome, m.failed, m.detail->>'error', m.hold_reason) k
          from pipeline.mode_outcome_ledger m where m.run_at >= '2026-12-01 10:15:00+00') c  -- fixed: s1516 live time, one-off recompute window
 where l.id = c.id and (l.gate_code is distinct from c.k[1] or l.next_action is distinct from c.k[2] or l.remediation_owner is distinct from c.k[3]);

create or replace function security.integration_issue_owner_v1() returns trigger
language plpgsql set search_path to ''
as $f$
-- CF-247 s1517, s1519: an issue in needs_release or needs_decision gets an owner when none is recorded and a next action when none is recorded;
-- an owner or next action already recorded is never replaced
begin
  if new.ops_state in ('needs_release', 'needs_decision') then
    if new.remediation_owner is null then
      new.remediation_owner := case when new.ops_state = 'needs_release' then 'engineering' else 'platform_admin' end;
      if new.ops_state = 'needs_release' then new.remediation_status := coalesce(new.remediation_status, 'engineering_open'); end if;
      new.remediation_evidence := coalesce(new.remediation_evidence, '{}'::jsonb) || jsonb_build_object('owner_set_by', 's1517');
    end if;
    if coalesce(new.remediation_evidence->>'next_action', '') = '' then
      new.remediation_evidence := coalesce(new.remediation_evidence, '{}'::jsonb) || jsonb_build_object('next_action',
        case when new.ops_state = 'needs_release' then 'Release the fix this issue waits for, then let the controller verify it on a later run'
             else 'Decide the open question recorded in the issue (Platform Admin), then engineering acts on the decision' end,
        'next_action_set_by', 's1519');
    end if;
  end if;
  return new;
end $f$;
comment on function security.integration_issue_owner_v1() is 'CF-247 s1517 and s1519: BEFORE INSERT OR UPDATE trigger of pipeline.integration_issues: needs_release gets owner engineering (engineering_open), needs_decision owner platform_admin, when none is recorded, and either gets a next action in remediation_evidence when none is recorded.';

update pipeline.integration_issues set updated_at = now()
 where ops_state in ('needs_release', 'needs_decision') and coalesce(remediation_evidence->>'next_action', '') = '';

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1519_before;
  if (select count(*) from pg_trigger t where t.tgrelid = 'pipeline.mode_outcome_ledger'::regclass and t.tgname = 'mode_outcome_classify' and (t.tgtype & 16) = 16) <> 1 then
    raise exception 'post-check: the trigger does not run on update';
  end if;
  if exists (select 1 from pipeline.mode_outcome_ledger m where m.run_at >= '2026-12-01 10:15:00+00'
              and m.gate_code is distinct from (security.mode_outcome_code_v1(m.status, m.outcome, m.failed, m.detail->>'error', m.hold_reason))[1]) then  -- fixed: s1516 live time
    raise exception 'post-check: a row since s1516 still disagrees with the rule';
  end if;
  if exists (select 1 from pipeline.integration_issues where ops_state in ('needs_release', 'needs_decision')
              and (remediation_owner is null or coalesce(remediation_evidence->>'next_action', '') = '')) then raise exception 'post-check: an active issue lacks an owner or next action'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
  if (select count(*) from pipeline.layer4_review_items where status in ('approved', 'edited_approved', 'rejected')) <> b.decided then raise exception 'post-check: Layer 4 decisions changed'; end if;
end $post$;
