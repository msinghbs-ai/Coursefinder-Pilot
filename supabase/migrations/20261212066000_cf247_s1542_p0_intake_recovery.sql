-- CF-247 s1542 (S1-Build, 3 Dec 2026): P0 intake recovery and measurable coverage (assignment issued 2 Dec 2026 23:20 AEDT; evidence admin
-- docs/platform/intakes-absence-ladder/: the S3-Data-Gaps audit v1.0, the SS-Pilot review, the assignment; design decisions
-- docs/platform/intakes-absence-ladder/2026-12-03-p0-intake-recovery-design-decisions.md).
-- Replaces: public.svc_intake_evidence_next_v1, public.svc_intake_evidence_record_v1 and security.intake_evidence_tick_v1 (in-place edits, each guarded by its live md5).
-- Retires: nothing (the retiring cron row calendar-reread keeps its s1538 paste; its work now runs as lane calendar-reread).
--
-- WP0 (read-only, 2 Dec 2026 23:20 to 3 Dec 00:50 AEDT, rolled-back probes) found:
--   * The date planner security.intake_dates_plan_v3 is driven by each intake's inputs fingerprint (approved calendar set, evidence, course address,
--     settings, wording). Run over its next 2,000 candidates it returns 0 rows: no input has changed since the last filled date (11:26 AEDT, 2 Dec).
--     A newly approved calendar changes the fingerprint, so intake-dates-apply (admission-rule-runner, hourly) plans it: the calendar handoff already
--     reaches the planner. The tick's text named security.semester_intake_plan_v1 (an October Layer 4 planner), which was wrong; it is corrected.
--   * The stored calendar re-read (worker mode calendar_reread, svc_calendar_reread_next_v2) had no recurring route (cron row off since before 26 Nov).
--     svc_calendar_reread_next_v2 is the change gate: a document is read again only when its stored content hash or the reader version changes, or
--     its university needs dates again. 40 re-reads sat at sent_to_ai since 13 Nov with every central AI queue row done or failed.
--   * 588 providers blocked HELD:BUDGET_GATE: 579 are tier 2 or 3 with no stored source (tier policy, not budget); 8 hold a stored calendar.
--   * The evidence selector read english_policy documents as intake evidence. Only intake_calendar, english_policy and fee_schedule kinds exist;
--     no verified intake-bearing English section is recorded anywhere, so English documents take no intake work slot.
--   * central.calendar_qualify_main_teaching is 1 (on). 135 intake calendar proposals (93 providers) are held with a recorded reason and next check
--     (pipeline.calendar_qualify_decisions); approving them is the Platform Admin's decision (returned as DECISION REQUIRED, not made here).
--
-- This migration:
--   WP1  lane calendar-reread on coverage-lane-dispatch: the retiring cron command byte for byte, hourly; the re-read happens only through the change gate
--        above, the same handler and claim the on-demand Re-queue reason group uses (one route, no new cron). Stuck sent_to_ai re-reads whose AI queue
--        rows are all finished are read again from the stored copy (tick step, setting intake_evidence.sent_to_ai_stale_days).
--   WP2  selector: intake_calendar documents only; approved edition first, then proposed, then the current and next edition year, then rank; a document
--        whose hash was already read by the same worker with no proposal is skipped (a new worker version reads it again). One shared function
--        (security.intake_evidence_docs_v1) is used by the selector and by the hold release gate.
--   WP3  typed holds: the worker's HELD:BUDGET_GATE is typed by the record function: tier 0/1 becomes resource_blocked (credits_refused, next Melbourne
--        day, s1535); tier 2/3 becomes HELD:TIER_POLICY with the exact predicate, claim, stored sources, budget snapshot, owner and release condition
--        (column hold). Existing blocked rows are reclassified (outcome and hold only; state unchanged, nothing released). The tick releases a
--        tier-policy hold only when a stored intake calendar the selector would read appears (input change), never on a budget reset.
--   WP4  no planner change: the planner already takes page-date-ready rows first and has no due work (see above). Rule B stays provider-specific.
--   WP5  coverage read model security.intake_coverage_v1 (public.admin_intake_coverage_v1 for Data Delivery > Intakes after the mock-up is accepted):
--        distinct active course ids, AU/NZ/CA, all and international-open; any / dated / future covered and left with counts and %, N/A when N = 0;
--        intake-row completeness; current and next year; gains, removals and corrections against a fixed checkpoint cohort
--        (pipeline.intake_coverage_checkpoints, taken here: course membership cannot be rebuilt from canonical tables afterwards); publication states.
-- Self-tests INT-P0-03, 04, 06, 07, 08 and 10 run in the post-check inside rolled-back sub-blocks. No allowance, ceiling, tier or source-policy change;
-- intake_evidence.fc_credits_day stays 60; locks, cron and G3 are checked before and after. Nothing is dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edits

create temp table s1542_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron_active,
       (select count(*) from pipeline.layer4_review_items r where r.status = 'pending') l4_pending,
       (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) plan_md5,
       (select count(*) from pipeline.provider_intake_evidence_queue where state = 'blocked') blocked;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then
    raise exception 's1542 pre-check: consumer API baseline is not 75/48 without drift: %', v;
  end if;
  if md5(pg_get_functiondef('public.svc_intake_evidence_next_v1(text)'::regprocedure)) <> 'e4edef8c2e7f1c5eda45eb47cd7e92d0' then
    raise exception 's1542 pre-check: svc_intake_evidence_next_v1 is not the s1534 definition';
  end if;
  if md5(pg_get_functiondef('public.svc_intake_evidence_record_v1(jsonb)'::regprocedure)) <> 'b260c2356995e0b27b94d2fdd5f25a6a' then
    raise exception 's1542 pre-check: svc_intake_evidence_record_v1 is not the s1535 definition';
  end if;
  if md5(pg_get_functiondef('security.intake_evidence_tick_v1()'::regprocedure)) <> 'a80726604faaa697e9bfc90fb123812e' then
    raise exception 's1542 pre-check: intake_evidence_tick_v1 is not the s1534 definition';
  end if;
  if (select command from cron.job where jobname = 'calendar-reread') is distinct from
     'select pipeline.svc_pilot_submit_nonce(''coverage-sweep'', jsonb_build_object(''mode'', ''calendar_reread'', ''limit'', security.pipeline_num_v1(''batch.calendar_reread'', 20)::int))' then
    raise exception 's1542 pre-check: the calendar-reread cron command is not the expected one';
  end if;
  if exists (select 1 from cron.job where jobname = 'calendar-reread' and active) then raise exception 's1542 pre-check: cron row calendar-reread is active'; end if;
end $pre$;

create function pg_temp.s1542_edit(p_def text, p_old text[], p_new text[]) returns text language plpgsql as $f$
declare i int; v text := p_def;
begin
  for i in 1 .. cardinality(p_old) loop
    if (length(v) - length(replace(v, p_old[i], ''))) / length(p_old[i]) <> 1 then
      raise exception 's1542: fragment % does not occur exactly once', i;
    end if;
    v := replace(v, p_old[i], p_new[i]);
  end loop;
  return v;
end $f$;

-- 0. settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'intake_evidence.sent_to_ai_stale_days', 'Calendar re-read: days before a finished AI read is read again',
   'A calendar re-read that has waited this long at "sent to AI" while every central AI queue row of its document is finished is read again from the stored copy (no fetch).',
   'number', to_jsonb(7), 1, 60, 'days', 3420, 'Job sizes', 'security.intake_evidence_tick_v1 (s1542)', 'CF-247 s1542 (P0 intake recovery WP1)')
on conflict do nothing;

-- 1. WP3: the typed hold beside the queue row
alter table pipeline.provider_intake_evidence_queue add column if not exists hold jsonb;
comment on column pipeline.provider_intake_evidence_queue.hold is 'CF-247 s1542 (P0-C): why the provider is held: code (HELD:TIER_POLICY, HELD:DAY_BUDGET), the exact predicate, tier, claim, stored sources, budget snapshot, owner, release condition, and when the change gate released it. Null when not held.';

-- 2. WP2: one document list for the selector and the release gate
create or replace function security.intake_evidence_docs_v1(p_provider_id uuid, p_worker text)
returns jsonb language sql stable security definer set search_path = '' as $function$
  -- s1542 (P0-B): intake calendars only (no verified intake-bearing English section is recorded, so English documents take no intake slot);
  -- approved edition first, then proposed, then the current and the next edition year (Melbourne), then rank; a document whose content hash the
  -- same worker already read with no proposal is skipped, so an unchanged input is not read again (a new worker version reads it again)
  select coalesce(jsonb_agg(z.d order by z.ord), '[]'::jsonb) from (
    select jsonb_build_object('url', s.url, 'storage_path', a.storage_path, 'sha256', a.content_hash, 'kind', s.kind, 'evidence_id', a.id, 'rank', s.rank::text,
                              'edition_status', coalesce(pp.status, 'none'), 'edition_year', qd.edition_year) d,
           row_number() over (order by case pp.status when 'approved' then 0 when 'proposed' then 1 else 2 end,
                                       case qd.edition_year when extract(year from (now() at time zone 'Australia/Melbourne'))::int then 0
                                                            when extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1 then 1 else 2 end,
                                       s.rank, s.url) ord
      from pipeline.provider_fact_sources s
      join pipeline.evidence_artifacts a on a.id = s.evidence_id
      left join lateral (select p.status, p.id from pipeline.provider_policy_proposals p
                          where p.fact_source_id = s.id and p.kind = 'intake_calendar' and p.status in ('approved', 'proposed')
                          order by case p.status when 'approved' then 0 else 1 end, p.updated_at desc limit 1) pp on true
      left join lateral (select q.edition_year from pipeline.calendar_qualify_decisions q where q.proposal_id = pp.id order by q.decided_at desc nulls last limit 1) qd on true
     where s.provider_id = p_provider_id and s.kind = 'intake_calendar' and a.storage_path is not null
       and s.status in ('read', 'parsed', 'no_values')
       and not (p_worker is not null and exists (
             select 1 from pipeline.intake_evidence_runs r cross join lateral jsonb_array_elements(coalesce(r.detail->'pages', '[]'::jsonb)) pg
              where r.provider_id = p_provider_id and r.worker = left(p_worker, 80) and r.outcome not in ('proposed', 'discarded')
                and pg->>'url' = s.url and pg->>'sha256' = a.content_hash))
     order by 2 limit security.pipeline_num_v1('intake_evidence.stage_a_docs', 6)::int) z;
$function$;
revoke all on function security.intake_evidence_docs_v1(uuid, text) from public, anon, authenticated;

do $wp2$
declare d text := pg_get_functiondef('public.svc_intake_evidence_next_v1(text)'::regprocedure);
begin
  execute pg_temp.s1542_edit(d, array[
$o1$    select coalesce(jsonb_agg(d order by d->>'rank'), '[]'::jsonb) into v_docs from (
      select jsonb_build_object('url', s.url, 'storage_path', a.storage_path, 'sha256', a.content_hash, 'kind', s.kind, 'evidence_id', a.id, 'rank', s.rank::text) d
        from pipeline.provider_fact_sources s join pipeline.evidence_artifacts a on a.id = s.evidence_id
       where s.provider_id = c.o_provider_id and s.kind in ('intake_calendar', 'english_policy') and a.storage_path is not null
         and s.status in ('read', 'parsed', 'no_values')
       order by case s.kind when 'intake_calendar' then 0 else 1 end, s.rank
       limit security.pipeline_num_v1('intake_evidence.stage_a_docs', 6)::int) z;$o1$,
$o2$'paid_allowed', c.o_paid_allowed and v_left >= 3, 'fc_credits_left', greatest(v_left, 0),$o2$],
  array[
$n1$    v_docs := security.intake_evidence_docs_v1(c.o_provider_id, p_worker);  -- s1542 (P0-B): intake calendars only, verified edition first, unchanged input skipped$n1$,
$n2$'paid_allowed', c.o_paid_allowed and v_left >= 3, 'fc_credits_left', greatest(v_left, 0),
      'paid_reason', case when not c.o_paid_allowed then 'tier_policy' when v_left < 3 then 'day_budget' end,$n2$]);
end $wp2$;

-- 3. WP3: the record function types the hold and keeps each page's hash
do $wp3$
declare d text := pg_get_functiondef('public.svc_intake_evidence_record_v1(jsonb)'::regprocedure);
begin
  execute pg_temp.s1542_edit(d, array[
$o1$v_hash text; v_ev_map jsonb := '{}'::jsonb;$o1$,
$o2$  select k.iso_alpha2 into v_cc from catalogue.providers p join ref.countries k on k.id = p.country_id where p.id = v_prov;$o2$,
$o3$set state = case when v_outcome = 'HELD:BUDGET_GATE' then 'blocked'$o3$,
$o4$leased_until = null, updated_at = now()
   where q.provider_id = v_prov and q.fencing_generation = v_fence;$o4$,
$o5$jsonb_build_object('url', x->>'url', 'via', x->>'via', 'http', x->'http')$o5$],
  array[
$n1$v_hash text; v_ev_map jsonb := '{}'::jsonb; v_tier int; v_hold jsonb;$n1$,
$n2$  select k.iso_alpha2 into v_cc from catalogue.providers p join ref.countries k on k.id = p.country_id where p.id = v_prov;
  -- s1542 (P0-C): the worker's HELD:BUDGET_GATE (no paid allowance and no stored document read) is typed here. A tier 0 or 1 provider has a paid
  -- allowance, so it was the day's credits: resource_blocked, tried again from the next Melbourne day (s1535). A tier 2 or 3 provider has none by
  -- policy: HELD:TIER_POLICY, released only when a stored intake calendar appears (security.intake_evidence_tick_v1), never by a budget reset.
  if v_outcome = 'HELD:BUDGET_GATE' then
    v_tier := security.fc_provider_tier_v1(v_prov);
    v_hold := jsonb_build_object('code', case when v_tier in (0, 1) then 'HELD:DAY_BUDGET' else 'HELD:TIER_POLICY' end,
      'predicate', 'paid_allowed = false and no stored intake document read (worker intake_evidence_probe)', 'tier', v_tier,
      'claim', jsonb_build_object('fencing', v_fence, 'worker', left(p_payload->>'worker', 80)),
      'stored_sources', (select jsonb_object_agg(x.k, x.n) from (select s.kind || ':' || s.status k, count(*) n from pipeline.provider_fact_sources s where s.provider_id = v_prov group by 1) x),
      'budget', jsonb_build_object('fc_credits_day', security.pipeline_num_v1('intake_evidence.fc_credits_day', 60), 'fc_credits_left', p_payload->'fc_credits_left'),
      'owner', case when v_tier in (0, 1) then 'intake evidence queue (next Melbourne day)' else 'discovery, or the Platform Admin (tier policy)' end,
      'release', case when v_tier in (0, 1) then 'the next Melbourne day (s1535)'
                      else 'a stored intake calendar the selector reads appears for the provider (change gate); never a budget reset' end,
      'at', now());
    if v_tier in (0, 1) then v_outcome := 'resource_blocked'; v_reason := 'credits_refused';
    else v_outcome := 'HELD:TIER_POLICY'; v_reason := 'no_stored_source'; end if;
  end if;$n2$,
$n3$set state = case when v_outcome = 'HELD:TIER_POLICY' then 'blocked'$n3$,
$n4$leased_until = null, updated_at = now(), hold = v_hold
   where q.provider_id = v_prov and q.fencing_generation = v_fence;$n4$,
$n5$jsonb_build_object('url', x->>'url', 'via', x->>'via', 'http', x->'http', 'sha256', x->>'sha256')$n5$]);
end $wp3$;

-- existing holds: reason metadata only (state unchanged, nothing released here)
update pipeline.provider_intake_evidence_queue q
   set outcome = case when t.tier in (0, 1) then q.outcome else 'HELD:TIER_POLICY' end,
       hold = jsonb_build_object('code', case when t.tier in (0, 1) then 'HELD:DAY_BUDGET' else 'HELD:TIER_POLICY' end,
         'predicate', 'paid_allowed = false and no stored intake document read (worker intake_evidence_probe)', 'tier', t.tier,
         'claim', jsonb_build_object('fencing', q.fencing_generation),
         'stored_sources', (select jsonb_object_agg(x.k, x.n) from (select s.kind || ':' || s.status k, count(*) n from pipeline.provider_fact_sources s where s.provider_id = q.provider_id group by 1) x),
         'budget', jsonb_build_object('fc_credits_day', security.pipeline_num_v1('intake_evidence.fc_credits_day', 60)),
         'owner', case when t.tier in (0, 1) then 'intake evidence queue (next Melbourne day)' else 'discovery, or the Platform Admin (tier policy)' end,
         'release', case when t.tier in (0, 1) then 'the next Melbourne day (s1535)'
                         else 'a stored intake calendar the selector reads appears for the provider (change gate); never a budget reset' end,
         'reclassified_from', 'HELD:BUDGET_GATE', 'at', now()),
       updated_at = now()
  from (select q2.provider_id, security.fc_provider_tier_v1(q2.provider_id) tier from pipeline.provider_intake_evidence_queue q2
         where q2.state = 'blocked' and q2.outcome = 'HELD:BUDGET_GATE') t
 where q.provider_id = t.provider_id;

-- 4. WP1 and WP3: the tick names the real planner route, releases tier-policy holds on an input change, and reads finished AI re-reads again
do $tick$
declare d text := pg_get_functiondef('security.intake_evidence_tick_v1()'::regprocedure);
begin
  execute pg_temp.s1542_edit(d, array[
$o1$declare v_prio int := 0; v_done int := 0; v_reaped int := 0; v_released int := 0; ev record; v_res jsonb;$o1$,
$o2$v_res := jsonb_build_object('handed_to', 'calendar planner (security.semester_intake_plan_v1)');$o2$,
$o3$  return jsonb_build_object('priority_refreshed', v_prio, 'reaped', v_reaped, 'released', v_released);$o3$],
  array[
$n1$declare v_prio int := 0; v_done int := 0; v_reaped int := 0; v_released int := 0; ev record; v_res jsonb; v_holds int := 0; v_ai int := 0;$n1$,
$n2$v_res := jsonb_build_object('handed_to', 'date planner security.intake_dates_plan_v3: an approved calendar changes each intake''s inputs fingerprint, so intake-dates-apply plans it at its next run (s1542)');$n2$,
$n3$  -- s1542 (P0-C): a tier-policy hold is released only when its input changes: a stored intake calendar the selector would read (the same
  -- function and the worker of the provider's last run, so an unchanged document never releases it again)
  update pipeline.provider_intake_evidence_queue q
     set state = 'queued', next_eligible_at = null, outcome = 'released_stored_source', updated_at = now(),
         hold = coalesce(q.hold, '{}'::jsonb) || jsonb_build_object('released_at', now(), 'released_by', 'change gate: a stored intake calendar the selector reads is present')
   where q.state = 'blocked' and q.outcome = 'HELD:TIER_POLICY'
     and jsonb_array_length(security.intake_evidence_docs_v1(q.provider_id,
           (select r.worker from pipeline.intake_evidence_runs r where r.provider_id = q.provider_id order by r.created_at desc limit 1))) > 0;
  get diagnostics v_holds = row_count;
  -- s1542 (P0-A): a calendar re-read left at sent_to_ai after every central AI queue row of its document finished is read again from the stored copy
  update pipeline.calendar_reread_state s
     set state = 'waiting', attempts = 0, reason = 'the AI read finished without a recorded result (s1542): read again from the stored copy'
   where s.state = 'sent_to_ai' and s.last_at < now() - make_interval(days => security.pipeline_num_v1('intake_evidence.sent_to_ai_stale_days', 7)::int)
     and not exists (select 1 from pipeline.central_ai_queue q where q.fact_source_id = s.fact_source_id and q.state in ('queued', 'leased'));
  get diagnostics v_ai = row_count;
  return jsonb_build_object('priority_refreshed', v_prio, 'reaped', v_reaped, 'released', v_released, 'holds_released', v_holds, 'ai_rereads_woken', v_ai);$n3$]);
end $tick$;

-- 5. WP1: the stored calendar re-read as a lane on the existing dispatcher (the retiring cron command, byte for byte; no new cron)
insert into pipeline.field_execution_registry (lane_code, kind, legacy_job, call_sql, call_md5, schedule, priority, enabled, mode, budget_ms, expected_ms, uses_ai, owner, note)
select 'calendar-reread', 'worker_lane', 'calendar-reread', j.command, md5(j.command), '41 * * * *', 60, true, 'live', 2000, 300, false, 'S1-Build',
       'CF-247 s1542 (P0-A): the stored calendar re-read; the work is chosen by svc_calendar_reread_next_v2 (changed content hash, new reader version, or the university needs dates again), the same handler the on-demand Re-queue reason group uses; no pg_cron job'
  from cron.job j where j.jobname = 'calendar-reread'
on conflict (lane_code) do nothing;
update pipeline.component_register set replaced_by = 'lane calendar-reread (coverage-lane-dispatch, s1542)',
       note = left(coalesce(note || ' ', '') || 'CF-247 s1542 (3 Dec 2026): its work runs as lane calendar-reread (change-gated by svc_calendar_reread_next_v2).', 2000)
 where kind = 'job' and name = 'calendar-reread';

-- 6. WP5: the fixed checkpoint cohort and the coverage read model
create table if not exists pipeline.intake_coverage_checkpoints (
  checkpoint text not null, taken_at timestamptz not null default now(), course_id uuid not null, country text, intl_open boolean not null,
  any_intake boolean not null, dated boolean not null, future_dated boolean not null, primary key (checkpoint, course_id));
alter table pipeline.intake_coverage_checkpoints enable row level security;
revoke all on table pipeline.intake_coverage_checkpoints from public, anon, authenticated;
comment on table pipeline.intake_coverage_checkpoints is 'CF-247 s1542 (P0 intake recovery WP5): the coverage state of each active course at a named checkpoint (one row per course), so gains, removals and corrections are counted against a fixed cohort. Course membership at a past time cannot be rebuilt from the canonical tables, so this is the one table the read model keeps. Read by security.intake_coverage_v1.';

insert into pipeline.intake_coverage_checkpoints (checkpoint, course_id, country, intl_open, any_intake, dated, future_dated)
select 'p0-2026-12-02', c.id, k.iso_alpha2, coalesce(c.open_to_international, false),
       exists (select 1 from catalogue.course_intakes i where i.course_id = c.id and i.status = 'active'),
       exists (select 1 from catalogue.course_intakes i where i.course_id = c.id and i.status = 'active' and i.start_date is not null),
       exists (select 1 from catalogue.course_intakes i where i.course_id = c.id and i.status = 'active' and i.start_date >= (now() at time zone 'Australia/Melbourne')::date)
  from catalogue.courses c left join catalogue.providers p on p.id = c.provider_id left join ref.countries k on k.id = p.country_id
 where c.lifecycle_status = 'active'
on conflict do nothing;

create or replace function security.intake_coverage_v1(p_checkpoint text default 'p0-2026-12-02')
returns jsonb language sql stable security definer set search_path = '' as $function$
  -- s1542 (P0 WP5, S3 audit section 5.2): distinct active course ids; a replay, a duplicate, a worker success or a proposal never counts;
  -- withdrawal and expiry reduce coverage; N = 0 gives N/A (null), never 100%
  with today as (select (now() at time zone 'Australia/Melbourne')::date d),  -- fixed: the Australian calendar day
  cur as (
    select c.id, coalesce(k.iso_alpha2, '??') cc, coalesce(c.open_to_international, false) intl,
           exists (select 1 from catalogue.course_intakes i where i.course_id = c.id and i.status = 'active') any_i,
           exists (select 1 from catalogue.course_intakes i where i.course_id = c.id and i.status = 'active' and i.start_date is not null) dated,
           exists (select 1 from catalogue.course_intakes i, today t where i.course_id = c.id and i.status = 'active' and i.start_date >= t.d) fut,
           exists (select 1 from catalogue.course_intakes i, today t where i.course_id = c.id and i.status = 'active' and extract(year from i.start_date) = extract(year from t.d)) y0,
           exists (select 1 from catalogue.course_intakes i, today t where i.course_id = c.id and i.status = 'active' and extract(year from i.start_date) = extract(year from t.d) + 1) y1
      from catalogue.courses c left join catalogue.providers p on p.id = c.provider_id left join ref.countries k on k.id = p.country_id
     where c.lifecycle_status = 'active'),
  sc as (select * from cur where cc in ('AU', 'NZ', 'CA')),
  grp as (
    select g.scope, g.cc, count(*) n,
           count(*) filter (where s.any_i) any_c, count(*) filter (where s.dated) dated_c, count(*) filter (where s.fut) fut_c,
           count(*) filter (where s.y0) y0_c, count(*) filter (where s.y1) y1_c
      from sc s cross join lateral (values ('all', s.cc), ('all', 'ALL'), ('international_open', s.cc), ('international_open', 'ALL')) g(scope, cc)
     where g.scope = 'all' or s.intl
     group by 1, 2),
  m as (
    select g.scope, g.cc, jsonb_build_object('n', g.n,
      'any', jsonb_build_object('covered', g.any_c, 'left', g.n - g.any_c, 'covered_pct', case when g.n > 0 then round(100.0 * g.any_c / g.n, 2) end, 'left_pct', case when g.n > 0 then round(100.0 * (g.n - g.any_c) / g.n, 2) end),
      'dated', jsonb_build_object('covered', g.dated_c, 'left', g.n - g.dated_c, 'covered_pct', case when g.n > 0 then round(100.0 * g.dated_c / g.n, 2) end, 'left_pct', case when g.n > 0 then round(100.0 * (g.n - g.dated_c) / g.n, 2) end),
      'future', jsonb_build_object('covered', g.fut_c, 'left', g.n - g.fut_c, 'covered_pct', case when g.n > 0 then round(100.0 * g.fut_c / g.n, 2) end, 'left_pct', case when g.n > 0 then round(100.0 * (g.n - g.fut_c) / g.n, 2) end),
      'year_current', g.y0_c, 'year_next', g.y1_c) v
      from grp g),
  rows_ as (
    select count(*) total, count(*) filter (where i.start_date is null) undated
      from catalogue.course_intakes i join sc on sc.id = i.course_id where i.status = 'active'),
  cp as (select * from pipeline.intake_coverage_checkpoints where checkpoint = p_checkpoint),
  delta as (
    select count(*) filter (where not cp.dated and s.dated) new_dated, count(*) filter (where cp.dated and not coalesce(s.dated, false)) removed_dated,
           count(*) filter (where not cp.any_intake and s.any_i) new_any, count(*) filter (where cp.any_intake and not coalesce(s.any_i, false)) removed_any,
           count(*) filter (where not cp.future_dated and s.fut) new_future, count(*) filter (where cp.future_dated and not coalesce(s.fut, false)) removed_future,
           min(cp.taken_at) taken_at, count(*) cohort
      from cp left join cur s on s.id = cp.course_id),
  corr as (
    select count(distinct e.course_id) n from pipeline.course_intake_date_events e join cp on cp.course_id = e.course_id and cp.dated
     where e.outcome = 'filled' and e.run_at > cp.taken_at),
  pub as (
    select jsonb_object_agg(coalesce(x.publication_state, 'not_checked'), x.n) v from (
      select e.publication_state, count(distinct e.course_id) n from pipeline.course_intake_date_events e
       where e.outcome = 'filled' and e.run_at > (select min(taken_at) from cp) group by 1) x)
  select jsonb_build_object(
    'snapshot_at', now(), 'stale', false, 'grain', 'distinct active course ids',
    'denominator', (select jsonb_object_agg(m.scope || ':' || m.cc, m.v) from m),
    'exclusions', jsonb_build_object('outside_au_nz_ca', (select count(*) from cur where cc not in ('AU', 'NZ', 'CA', '??')), 'no_country', (select count(*) from cur where cc = '??')),
    'intake_rows', (select jsonb_build_object('active', r.total, 'missing_date', r.undated, 'complete_pct', case when r.total > 0 then round(100.0 * (r.total - r.undated) / r.total, 2) end) from rows_ r),
    'checkpoint', (select jsonb_build_object('name', p_checkpoint, 'taken_at', d.taken_at, 'cohort', d.cohort,
                     'new_retained_dated', d.new_dated, 'removed_dated', d.removed_dated, 'net_dated', d.new_dated - d.removed_dated,
                     'new_retained_any', d.new_any, 'removed_any', d.removed_any, 'new_retained_future', d.new_future, 'removed_future', d.removed_future,
                     'corrected_courses', (select n from corr)) from delta d),
    'publication', jsonb_build_object('filled_since_checkpoint_by_state', (select v from pub),
                     'note', 'per-surface Website, Zoho and Portal read-back is recorded by intake_publication_check_v1 as publication_state; a course counts once per state'));
$function$;
revoke all on function security.intake_coverage_v1(text) from public, anon, authenticated;

create or replace function public.admin_intake_coverage_v1(p_checkpoint text default 'p0-2026-12-02')
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
begin
  if auth.uid() is null or security.current_role_rank() < 4 then raise exception 'Pipeline Operator role required' using errcode = '42501'; end if;
  return security.intake_coverage_v1(p_checkpoint);
end $function$;
revoke all on function public.admin_intake_coverage_v1(text) from public, anon;
grant execute on function public.admin_intake_coverage_v1(text) to authenticated;

-- 7. post-check and self-tests (INT-P0-03, 04, 06, 07, 08, 10); every fixture is rolled back by its own sub-block
do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); r jsonb; t record; k text; x jsonb; n int;
begin
  select * into b from s1542_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 's1542 post-check: consumer API changed'; end if;
  if (select count(*) from pipeline.manual_locks) < b.locks then raise exception 's1542 post-check: a manual lock was lost'; end if;
  if (select count(*) from cron.job where active) <> b.cron_active then raise exception 's1542 post-check: the active cron count changed'; end if;
  if (select count(*) from pipeline.layer4_review_items where status = 'pending') <> b.l4_pending then raise exception 's1542 post-check: Layer 4 pending changed'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) <> b.plan_md5 then raise exception 's1542 post-check: the date planner changed'; end if;
  if (select count(*) from pipeline.provider_intake_evidence_queue where state = 'blocked') <> b.blocked then raise exception 's1542 post-check: a blocked row changed state'; end if;
  if exists (select 1 from pipeline.provider_intake_evidence_queue where outcome = 'HELD:BUDGET_GATE' and security.fc_provider_tier_v1(provider_id) not in (0, 1)) then
    raise exception 's1542 post-check: a tier 2 or 3 hold is still HELD:BUDGET_GATE';
  end if;
  -- INT-P0-06: Rule B stays provider-specific
  if security.pipeline_num_v1('intake_dates.month_unique_match', 0) <> 0 then raise exception 'INT-P0-06: intake_dates.month_unique_match is not 0'; end if;
  if security.pipeline_num_v1('intake_evidence.fc_credits_day', 60) <> 60 then raise exception 's1542 post-check: intake_evidence.fc_credits_day changed'; end if;
  -- INT-P0-07: one effective calendar route
  if (select count(*) from pipeline.field_execution_registry where lane_code = 'calendar-reread' and enabled and mode = 'live') <> 1
     or exists (select 1 from cron.job where jobname = 'calendar-reread' and active) or security.job_dispatched_v1('calendar-reread') is null then
    raise exception 'INT-P0-07: the calendar re-read is not one lane with its cron row off';
  end if;
  -- INT-P0-03: no English-only document takes an intake slot (providers with English sources)
  select count(*) into n from (select distinct s.provider_id from pipeline.provider_fact_sources s where s.kind = 'english_policy' limit 200) p  -- fixed: test sample
    cross join lateral jsonb_array_elements(security.intake_evidence_docs_v1(p.provider_id, null)) d where d->>'kind' <> 'intake_calendar';
  if n <> 0 then raise exception 'INT-P0-03: % non-calendar documents were selected', n; end if;
  -- INT-P0-08: a lost lease cannot write (rolled back)
  select q.provider_id, q.fencing_generation into t from pipeline.provider_intake_evidence_queue q limit 1;
  begin
    r := public.svc_intake_evidence_record_v1(jsonb_build_object('provider_id', t.provider_id, 'fencing', -1, 'worker', 's1542-test', 'outcome', 'location_found'));
    if r->>'code' is distinct from 'STALE_CLAIM' then raise exception 'INT-P0-08: a stale claim was not refused: %', r; end if;
    raise exception 's1542-fixture-ok';
  exception when raise_exception then if sqlerrm <> 's1542-fixture-ok' then raise; end if;
  end;
  -- INT-P0-04: a tier 2/3 budget-gate result becomes a tier-policy hold; a tier 0/1 result is a day-budget retry (rolled back)
  foreach k in array array['tier_high', 'tier_low'] loop
    select q.provider_id into t from pipeline.provider_intake_evidence_queue q
     where case when k = 'tier_high' then security.fc_provider_tier_v1(q.provider_id) >= 2 else security.fc_provider_tier_v1(q.provider_id) in (0, 1) end limit 1;
    continue when t.provider_id is null;
    begin
      update pipeline.provider_intake_evidence_queue q set state = 'leased', leased_until = now() + interval '1 minute', fencing_generation = q.fencing_generation + 1  -- fixed: test lease
       where q.provider_id = t.provider_id returning q.fencing_generation into n;
      r := public.svc_intake_evidence_record_v1(jsonb_build_object('provider_id', t.provider_id, 'fencing', n, 'worker', 's1542-test', 'outcome', 'HELD:BUDGET_GATE', 'reason_code', 'no_source'));
      select to_jsonb(q) into x from pipeline.provider_intake_evidence_queue q where q.provider_id = t.provider_id;
      if k = 'tier_high' and (x->>'state' <> 'blocked' or x->>'outcome' <> 'HELD:TIER_POLICY' or x->'hold'->>'code' <> 'HELD:TIER_POLICY') then
        raise exception 'INT-P0-04: tier 2/3 result not held as tier policy: %', x;
      end if;
      if k = 'tier_low' and (x->>'state' <> 'queued' or x->>'outcome' <> 'resource_blocked' or (x->>'next_eligible_at') is null) then
        raise exception 'INT-P0-04: tier 0/1 result is not a next-day retry: %', x;
      end if;
      raise exception 's1542-fixture-ok';
    exception when raise_exception then if sqlerrm <> 's1542-fixture-ok' then raise; end if;
    end;
  end loop;
  -- INT-P0-10: coverage arithmetic (covered + left = N; N/A when N = 0)
  r := security.intake_coverage_v1('p0-2026-12-02');
  for k in select jsonb_object_keys(r->'denominator') loop
    x := r->'denominator'->k;
    if ((x->'any'->>'covered')::int + (x->'any'->>'left')::int) <> (x->>'n')::int
       or ((x->'dated'->>'covered')::int + (x->'dated'->>'left')::int) <> (x->>'n')::int
       or ((x->'future'->>'covered')::int + (x->'future'->>'left')::int) <> (x->>'n')::int
       or ((x->>'n')::int = 0 and x->'dated'->>'covered_pct' is not null) then
      raise exception 'INT-P0-10: coverage arithmetic fails for %: %', k, x;
    end if;
  end loop;
  if (r->'checkpoint'->>'net_dated')::int <> 0 or (r->'checkpoint'->>'cohort')::int < 1 then raise exception 'INT-P0-10: the checkpoint cohort does not start at zero change: %', r->'checkpoint'; end if;
end $post$;
