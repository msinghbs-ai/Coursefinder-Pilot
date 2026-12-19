-- CF-247 s2070 Housekeeping-LegacyRetirement-Wave1 (Platform Admin instruction 19 Dec 2026 18:42 AEDT, admin #3876; COORD-S1 release 46 and
-- 2026-12-19/UI-ALIGNMENT-AND-LEGACY-RETIREMENT.md). Nothing is dropped or deleted here: drops and cron.unschedule go to the Platform Admin as the paste
-- file docs/paste/PASTE-S2070-WAVE1-RETIREMENT.sql (admin repository), after the usage check recorded in the S1-Build outbox.
--   1. The retiring cron row provider-fee-ranges-refresh is switched off: the live rollup target of the same name runs the same call (both ran hourly).
--   2. Settings screens no longer show a setting the component register marks retiring or retired (46 today): public.admin_settings_register_read and
--      public.admin_toolsets_read (guarded edits). The rows stay until the paste file removes them.
--   3. Stale health checks (F6): queue_watch and aer were last written on 2 Dec 2026 by jobs the Platform Admin paused; they show as skipped with the
--      reason instead of an old warning. The dispatchers check is unchanged (it reports the paused dispatchers as they are).
--   4. The 80 inactive cron jobs registered active (all switched off by the Platform Admin's maintenance pause of 2 Dec 2026, 20:58 AEDT) are
--      classified in the register note as paused, not retiring: resume or retire is the Platform Admin's decision.
-- Generic: no university, address or value. G3 consumer functions untouched. The 32 layer1-ca-* functions are not retired here (decision pending).
-- Replaces: the duplicate provider-fee-ranges-refresh cron run; the settings screens' listing of retiring settings
-- Retires: nothing (the paste file retires)

do $c$
begin
  perform cron.alter_job(j.jobid, active := false) from cron.job j where j.jobname = 'provider-fee-ranges-refresh' and j.active
    and exists (select 1 from pipeline.rollup_targets t where t.legacy_job = j.jobname and t.mode = 'live' and t.enabled);
end $c$;

do $m$
declare d text;
  a1 text := $o$from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' group by s.section) z),$o$;
  b1 text := $o$from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline'
                             and not exists (select 1 from pipeline.component_register r where r.kind = 'setting' and r.name = s.toolset_key || '.' || s.key and r.status in ('retiring', 'retired'))  -- s2070
                           group by s.section) z),$o$;
  a2 text := $o$                     from pipeline.platform_toolset_settings s where s.toolset_key = t.key)) order by t.sort), '[]'::jsonb)$o$;
  b2 text := $o$                     from pipeline.platform_toolset_settings s where s.toolset_key = t.key
                      and not exists (select 1 from pipeline.component_register r where r.kind = 'setting' and r.name = s.toolset_key || '.' || s.key and r.status in ('retiring', 'retired')))) order by t.sort), '[]'::jsonb)  -- s2070$o$;
begin
  d := pg_get_functiondef('public.admin_settings_register_read()'::regprocedure);
  if md5(d) <> 'bbea93cdf34748e3a01ea127fb16ef58' then raise exception 's2070: admin_settings_register_read is not the expected live body'; end if;
  if (length(d) - length(replace(d, a1, ''))) / length(a1) <> 1 then raise exception 's2070: settings register anchor not found once'; end if;
  execute replace(d, a1, b1);
  d := pg_get_functiondef('public.admin_toolsets_read()'::regprocedure);
  if md5(d) <> 'df2380c6d541db3756bcc88c5e62641a' then raise exception 's2070: admin_toolsets_read is not the expected live body'; end if;
  if (length(d) - length(replace(d, a2, ''))) / length(a2) <> 1 then raise exception 's2070: toolsets anchor not found once'; end if;
  execute replace(d, a2, b2);
end $m$;

update pipeline.platform_health_checks
   set status = 'skipped',
       detail = coalesce(detail, '{}'::jsonb) || jsonb_build_object('retired_view', true,
                  'note', 'Not checked since its job was paused by the Platform Admin on 2 Dec 2026 (maintenance pause). Housekeeping-LegacyRetirement-Wave1 (s2070).')
 where key in ('queue_watch', 'aer') and checked_at < now() - interval '7 days';  -- fixed: only a check not written for a week

update pipeline.component_register r
   set note = left(coalesce(nullif(r.note, '') || ' | ', '') || 'Paused (not retiring): switched off by the Platform Admin''s maintenance pause of 2 Dec 2026 20:58 AEDT; resume or retire is the Platform Admin''s decision (s2070 classification, 19 Dec 2026).', 2000)
  from cron.job j
 where r.kind = 'job' and r.name = j.jobname and r.status = 'active' and not j.active
   and coalesce(r.note, '') not like '%s2070 classification%';

-- read-back
do $rb$
begin
  if exists (select 1 from cron.job where jobname = 'provider-fee-ranges-refresh' and active) then raise exception 's2070 read-back: the duplicate cron row is still on'; end if;
  if pg_get_functiondef('public.admin_settings_register_read()'::regprocedure) !~ 's2070' or pg_get_functiondef('public.admin_toolsets_read()'::regprocedure) !~ 's2070' then
    raise exception 's2070 read-back: settings screens still list retiring settings'; end if;
end $rb$;
