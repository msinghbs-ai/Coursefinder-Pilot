-- CF-247 s2085 v7.4.3 runtime: switch off scheduled automatic admission (COORD-S1 release 83, 20 Dec 2026; Platform Admin 19:44: by design only
-- the consumer APIs and the Admin/Portal API run continuously; MANDATE-V743 rule 6 "On demand, not schedules"; inventory
-- docs/platform/globaled-pim/v7.4/RUNTIME-INVENTORY-V743.md in the admin repository).
--   * The 58 rollup targets of the inventory's "Switch off" list are switched off (enabled = false) and the lessons-hold cron job is switched off.
--     Each is marked retiring in pipeline.component_register, replaced_by 'on-demand run / Admit now', retire_after hygiene.retire_after_days.
--     A row the register already holds as retired (its legacy cron job was retired at the rollup cutover) keeps that status and gains the same
--     replaced_by and note.
--   * "Keep but change how it runs": the reconciler runs every 30 minutes with only the rules the on-demand engine needs (the two rules acted on
--     only by the brain jobs, brain_stall_observe and gap_reevaluate, are switched off with those jobs); its overdue limit follows the schedule.
--     The Admin and Portal snapshots that ran more often than every 30 minutes now run every 30 minutes (data-delivery and course-coverage-build
--     first, then admin-summary-snapshots-refresh, stats-15m, monitor-refresh and scholarship-domestic-rule).
-- Schedules and switches only (G2): no function body, job command, setting or table shape changes. The consumer API (G3), the on-demand engine
-- jobs and the platform safety jobs are unchanged. Nothing is dropped or deleted; no new job. Spend: none.
-- Replaces: the scheduled automatic admission, reading, configuration and start targets listed above (scheduled admission)
-- Retires: the 58 rollup targets and the lessons-hold cron job above (register status retiring; drop only by a paste file after the retention)
-- Guards: tests/uat/cf-247-s2085-runtime-switch-off-contract.spec.mjs. Read-back in the migration.

set local lock_timeout = '60s';  -- fixed: a target's row is locked while it runs (runs are held under their time budgets); wait for the run to end

create temporary table cf_r83_off(code text primary key) on commit drop;
insert into cf_r83_off(code) values
  ('bulk-admit'), ('d74-verified-deadline-duration'), ('d74-verified-intakes'), ('d74-verified-fees-english'), ('d74-official-links'),
  ('d74-fee-schedules'), ('d74-descriptions'),
  ('proof-compare-confirmed'), ('d74-proof-compare'), ('d74-proof-chunks'), ('proof-pending-rejudge'), ('d74-c23-receipts'), ('gap-controller'),
  ('boost-fields-queue'), ('admit-reprepare-stale'), ('admit-judged-requeue'),
  ('course-page-cycle'), ('d74-course-monitor'), ('d74-course-monitor-recheck'), ('course-field-reader'), ('page-cricos-index'),
  ('site-map-store-retry'), ('aer-section-read'), ('native-l3-entry-pdf'), ('native-l3-course-page'),
  ('mapping-autoswitch'), ('mapping-autobuild'), ('mapping-requalify-reads'), ('mapping-build-daily'), ('workflow-requalify-start'),
  ('adapter-build-readiness'), ('layer3-rule-proposal'), ('lesson-rule-review'),
  ('small-provider-start'), ('workflow-start'), ('engine-kick'), ('engine-pilot-start'), ('engine-pilot-adopt'), ('engine-pilot-gaps'),
  ('unifinder-runner'), ('university-evidence-steps'),
  ('brain-streams'), ('brain-roadblocks'), ('brain-calendar-missing'), ('brain-mapping-incomplete'), ('brain-page-moved'),
  ('brain-weekly-ranking'), ('page-moved-daily'), ('link-refresh-daily'), ('calendar-gap-daily'), ('provider-priority-refresh'),
  ('cdesc-e16-reoffer'), ('layer1-next-due-roll'),
  ('aer-outcome-register'), ('aer-validation-renew-course'), ('aer-validation-renew-matrix'), ('course-field-source-build'),
  ('d74-provider-consumer-daily');

create temporary table cf_r83_slow(code text primary key, old_schedule text not null, new_schedule text not null) on commit drop;
insert into cf_r83_slow(code, old_schedule, new_schedule) values
  ('data-delivery',                   '* * * * *',       '1,31 * * * *'),
  ('course-coverage-build',           '0-58/2 * * * *',  '2,32 * * * *'),
  ('admin-summary-snapshots-refresh', '1-59/15 * * * *', '1,31 * * * *'),
  ('stats-15m',                       '1-59/15 * * * *', '16,46 * * * *'),
  ('monitor-refresh',                 '*/5 * * * *',     '5,35 * * * *'),
  ('scholarship-domestic-rule',       '3-59/10 * * * *', '13,43 * * * *'),
  ('reconciler',                      '3-59/5 * * * *',  '3,33 * * * *');

do $pre$
declare v_missing text; v_moved text;
begin
  select string_agg(o.code, ', ') into v_missing from cf_r83_off o where not exists (select 1 from pipeline.rollup_targets t where t.target_code = o.code);
  if v_missing is not null then raise exception 's2085 pre-check: not a rollup target: %', v_missing; end if;
  select string_agg(s.code, ', ') into v_moved from cf_r83_slow s join pipeline.rollup_targets t on t.target_code = s.code
   where t.schedule is distinct from s.old_schedule;
  if v_moved is not null then raise exception 's2085 pre-check: schedule is not the one recorded in the inventory: %', v_moved; end if;
  if (select count(*) from cf_r83_slow s join pipeline.rollup_targets t on t.target_code = s.code) <> (select count(*) from cf_r83_slow) then
    raise exception 's2085 pre-check: a target to slow is missing'; end if;
  if not exists (select 1 from cron.job where jobname = 'lessons-hold') then raise exception 's2085 pre-check: lessons-hold cron job missing'; end if;
  if exists (select 1 from cf_r83_off o where o.code in ('workflow-dispatch', 'reader-dispatch', 'mdg-evaluate', 'admit-now', 'mapping-carry-forward',
                                                         'website-sync-check', 'zoho-sync-check', 'platform-alerts', 'platform-health')) then
    raise exception 's2085 pre-check: the switch-off list names a kept job'; end if;
end $pre$;

-- 1. Switch off the scheduled admission targets and lessons-hold
update pipeline.rollup_targets t
   set enabled = false, updated_at = now(),
       note = concat_ws(' | ', nullif(t.note, ''), 'Switched off by COORD-S1 release 83 (v7.4.3 runtime, 20 Dec 2026): on-demand run / Admit now')
  from cf_r83_off o
 where t.target_code = o.code and t.enabled;

select cron.alter_job(j.jobid, active := false) from cron.job j where j.jobname = 'lessons-hold' and j.active;

-- 2. Register: retiring, replaced by the on-demand run and Admit now
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaced_by, introduced_in, retire_after, note)
select 'job', o.code, 'Platform', 'Scheduled admission', 'Rollup target ' || o.code || ' (scheduled automatic admission, reading or configuration)',
       'retiring', 'on-demand run / Admit now', 'CF-247 s2085',
       current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::int,
       'COORD-S1 release 83 (Platform Admin 20 Dec 2026 19:44): switched off; on demand, not schedules'
  from (select code from cf_r83_off union all select 'lessons-hold') o
on conflict (kind, name) do update
   set status = case when pipeline.component_register.status = 'retired' then 'retired' else 'retiring' end,
       replaced_by = excluded.replaced_by,
       retire_after = case when pipeline.component_register.status = 'retired' then pipeline.component_register.retire_after else excluded.retire_after end,
       note = excluded.note, updated_at = now();

-- 3. Keep but change how it runs: snapshots and the reconciler every 30 minutes
update pipeline.rollup_targets t set schedule = s.new_schedule, updated_at = now()
  from cf_r83_slow s where t.target_code = s.code;

update pipeline.rollup_targets set max_age = interval '1 hour', updated_at = now()  -- fixed: the overdue limit follows the 30-minute schedule
 where target_code = 'reconciler' and max_age < interval '1 hour';

update pipeline.recovery_rules set is_on = false
 where rule_key in ('brain_stall_observe', 'gap_reevaluate') and is_on;

do $rb$
declare v_bad text;
begin
  select string_agg(o.code, ', ') into v_bad from cf_r83_off o join pipeline.rollup_targets t on t.target_code = o.code where t.enabled;
  if v_bad is not null then raise exception 's2085 read-back: still on: %', v_bad; end if;
  if exists (select 1 from cron.job where jobname = 'lessons-hold' and active) then raise exception 's2085 read-back: lessons-hold still on'; end if;
  select string_agg(o.code, ', ') into v_bad from (select code from cf_r83_off union all select 'lessons-hold') o
   where not exists (select 1 from pipeline.component_register c where c.kind = 'job' and c.name = o.code
                       and c.status in ('retiring', 'retired') and c.replaced_by = 'on-demand run / Admit now');
  if v_bad is not null then raise exception 's2085 read-back: register not marked: %', v_bad; end if;
  select string_agg(s.code, ', ') into v_bad from cf_r83_slow s join pipeline.rollup_targets t on t.target_code = s.code where t.schedule <> s.new_schedule;
  if v_bad is not null then raise exception 's2085 read-back: schedule not set: %', v_bad; end if;
  if exists (select 1 from pipeline.recovery_rules where rule_key in ('brain_stall_observe', 'gap_reevaluate') and is_on) then
    raise exception 's2085 read-back: a brain-only reconciler rule is still on'; end if;
  if exists (select 1 from pipeline.rollup_targets where target_code in ('workflow-dispatch', 'admit-now', 'mapping-carry-forward') and not enabled) then
    raise exception 's2085 read-back: an on-demand engine target is off'; end if;
end $rb$;
