-- CF-247 s1493 (1 Dec 2026, S1-Build; Platform Admin decision in chat 1 Dec 2026 05:5x AEDT, Admin #1293 comment 7288717918: "acknowledge stale,
-- re-enable"): the alert path is recovered without sending a backlog. The Platform watchdog (platform-watchdog.yml) has failed at every run since
-- 27 Nov 2026 15:22 UTC with "alerts are not being collected: 119 waiting since 27 Nov 02:20": the collector, the Claude scheduled task
-- "Work queue alerts" (RECOVERY-RUNBOOK section G, security.platform_alerts_take_v1), was switched off with other StudySearch scheduled tasks on
-- 28 Nov. No existing route closes an alert without sending it (public.admin_platform_alerts acknowledges issues, not alerts), so this one-off
-- change marks every alert still pending from before the decision as failed with the reason "not sent: stale", the state the collector itself
-- gives an alert it gave up on (security.platform_alerts_confirm_v1). Nothing is deleted; the alerts stay on Platform health with their reason.
-- Alerts raised after the decision are untouched and are delivered once the scheduled task is switched on again (a separate step, by S1-Build).
-- G1: no job. G2: the cut-off is the decision time, a one-off fact, not an operational value. G3: no consumer object (checked). Locks and cron
-- unchanged. No spend.
-- Replaces: nothing
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the alert rows

create temp table s1493_guard on commit drop as
select (select count(*) from cron.job where active) as cron_before, (select count(*) from pipeline.manual_locks) as locks_before,
       (select count(*) from pipeline.platform_alerts where status = 'pending' and created_at < timestamptz '2026-12-01 05:50:00+11') as stale;

do $g$
declare v jsonb := security.consumer_api_check_v1(); n int := (select stale from pg_temp.s1493_guard);
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if n > 300 then raise exception 'guard: % stale pending alerts, more than the 119 the decision covered (plus at most a few days of new ones)', n; end if;
end $g$;

update pipeline.platform_alerts
   set status = 'failed', lease_until = null,
       last_error = 'not sent: stale (pending since before 1 Dec 2026 05:50 AEDT while the collector was switched off); closed unsent by Platform Admin decision, Admin #1293 comment 7288717918 (CF-247 s1493)'
 where status = 'pending' and created_at < timestamptz '2026-12-01 05:50:00+11';

insert into pipeline.admin_control_events(area, action, target, detail, actor)
values ('platform health', 'alerts_closed_unsent', 'pipeline.platform_alerts',
        jsonb_build_object('count', (select stale from pg_temp.s1493_guard), 'before', '2026-12-01 05:50+11', 'reason', 'stale backlog while the collector was off; Platform Admin decision 1 Dec 2026, Admin #1293 comment 7288717918', 'via', 'CF-247 s1493 migration'), null);

do $post$
declare b record; w jsonb := security.platform_watchdog_v1();
begin
  select * into b from pg_temp.s1493_guard;
  if (select count(*) from cron.job where active) <> b.cron_before then raise exception 'post-check: active cron changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks_before then raise exception 'post-check: manual locks changed'; end if;
  if exists (select 1 from pipeline.platform_alerts where status = 'pending' and created_at < timestamptz '2026-12-01 05:50:00+11') then raise exception 'post-check: a stale alert is still pending'; end if;
  if coalesce((w->>'alerts_waiting_too_long')::int, 0) > 0 then raise exception 'post-check: the watchdog still sees % alerts waiting too long', w->>'alerts_waiting_too_long'; end if;
  raise notice 'CF-247 s1493: % stale alerts closed unsent; watchdog ok=% problems=%', b.stale, w->>'ok', w->'problems';
end $post$;
