-- CF-247 s1644 (S2-Build, 5 Dec 2026; COORD-20261205-150 (1), D55, plan wave 1): the daily scheduled cycle.
--   D55 (Platform Admin 5 Dec 20:17): a daily catalogued cycle runs every active mapping with its stop rules; stops and failures return to the Platform
--   Admin. Coordination switches it on (standing approval); this release never starts a cycle by itself.
--   (a) security.mdg_daily_cycle_due_v1(): read-only. Whether a daily cycle should start now and over which universities: the switch
--       mdg.daily_cycle_on is on, the Melbourne hour has reached mdg.daily_cycle_hour, no daily cycle started today (Melbourne date), and the
--       candidates: every university whose fees and intakes modules are active at one version and that is in no open cycle (reading, admitted,
--       held), at most mdg.daily_cycle_max_universities, largest first by active courses. The build is the setting cycle.intended_reader_build.
--   (b) security.mdg_daily_cycle_tick_v1(): with the switch on, it moves the daily cycles along (a reading cycle is admitted once its jobs are
--       done, security.mdg_cycle_admit_v1, with the admit's own C23 stop rules; an admitted cycle is stepped until it ends,
--       security.mdg_cycle_step_v1), starts the day's cycle when (a) says so (security.mdg_cycle_start_v1, pinned fields-v1@<intended build>),
--       and posts each change of state to COORD as a C23 report (pipeline.chat_relays, from CYCLE). A start the platform refuses is reported,
--       never retried within the day (recorded as an ended daily cycle whose stop says START_REFUSED). With the switch off it does nothing.
--   (c) Job mdg-daily-cycle every 15 minutes (catalogued, G1); its only numbers are settings (G2).
--   Off by default: mdg.daily_cycle_on = 0. Recovery and unattended writes are untouched (their own switches).
-- Replaces: nothing (the cycle controller functions are unchanged and are the only way a cycle starts, admits or steps).
-- Retires: nothing.
-- New settings mdg.daily_cycle_on, mdg.daily_cycle_hour, mdg.daily_cycle_max_universities; new job. No table. Nothing dropped or deleted.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'mdg.daily_cycle_on', 'Daily cycle: switch', 'On: the mdg-daily-cycle job starts one controller cycle a day over every university with an active mapping, admits and steps it, and reports to COORD. Off: it does nothing.',
   'number', to_jsonb(0), 0, 1, 'on/off', 3501, 'Switches', 'security.mdg_daily_cycle_tick_v1, job mdg-daily-cycle (s1644)', 'CF-247 s1644 (D55): off until Coordination switches it on'),
  ('pipeline', 'mdg.daily_cycle_hour', 'Daily cycle: start hour (Melbourne)', 'The daily cycle starts at the first run of the job at or after this hour, Melbourne time.',
   'number', to_jsonb(2), 0, 23, 'hour', 3502, 'Job sizes', 'security.mdg_daily_cycle_due_v1 (s1644)', 'CF-247 s1644 (D55)'),
  ('pipeline', 'mdg.daily_cycle_max_universities', 'Daily cycle: most universities in one cycle', 'The daily cycle takes at most this many universities with an active mapping, largest first by active courses.',
   'number', to_jsonb(60), 1, 200, 'universities', 3503, 'Job sizes', 'security.mdg_daily_cycle_due_v1 (s1644)', 'CF-247 s1644 (D55)')
on conflict do nothing;

create or replace function security.mdg_daily_cycle_due_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_on boolean := security.pipeline_num_v1('mdg.daily_cycle_on', 0) >= 1;
        v_hour int := security.pipeline_num_v1('mdg.daily_cycle_hour', 2)::int;
        v_max int := security.pipeline_num_v1('mdg.daily_cycle_max_universities', 60)::int;
        v_now timestamp := now() at time zone 'Australia/Melbourne';  -- fixed: the platform day
        v_build text := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
        v_today boolean; v_provs uuid[];
begin
  v_today := exists (select 1 from pipeline.mdg_cycles y where y.requested_by = 'mdg-daily-cycle'
                      and (y.started_at at time zone 'Australia/Melbourne')::date = v_now::date);
  select coalesce(array_agg(z.provider_id order by z.n desc, z.provider_id), '{}'::uuid[]) into v_provs from (
    select f.provider_id, (select count(*) from catalogue.courses c where c.provider_id = f.provider_id and c.lifecycle_status = 'active') n
      from pipeline.mapping_module_state f join pipeline.mapping_module_state i on i.provider_id = f.provider_id and i.module = 'intakes'
     where f.module = 'fees' and f.active_version is not null and f.active_version = i.active_version
       and not exists (select 1 from pipeline.mdg_cycles y where y.state in ('reading', 'admitted', 'held') and f.provider_id = any (y.provider_ids))
     order by 2 desc, 1 limit v_max) z;
  return jsonb_build_object('on', v_on, 'hour', v_hour, 'melbourne_now', v_now, 'started_today', v_today, 'build', v_build,
                            'candidates', to_jsonb(v_provs), 'due', v_on and extract(hour from v_now) >= v_hour and not v_today
                                                                      and cardinality(v_provs) > 0 and coalesce(v_build, '') ~ '^[0-9a-f]{12}$');
end $function$;
comment on function security.mdg_daily_cycle_due_v1() is
  'CF-247 s1644 (D55): read-only; whether the daily cycle should start now (switch, Melbourne hour, not yet today) and over which universities';
revoke all on function security.mdg_daily_cycle_due_v1() from public, anon, authenticated;

create or replace function security.mdg_daily_cycle_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r record; a jsonb; v_due jsonb; v_start jsonb; v_out jsonb := '[]'::jsonb; v_date text := to_char(now() at time zone 'Australia/Melbourne', 'YYYYMMDD');
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('mdg.daily_cycle_on', 0) < 1 then return jsonb_build_object('ok', true, 'off', true); end if;
  perform pg_advisory_xact_lock(hashtext('cf247 mdg daily cycle'));  -- one run at a time
  -- move the daily cycles along: admit when the reads are done (C23 stop rules in the admit), then step until ended
  for r in select y.id, y.state from pipeline.mdg_cycles y where y.requested_by = 'mdg-daily-cycle' and y.state in ('reading', 'admitted') order by y.started_at loop
    a := case when r.state = 'reading' then security.mdg_cycle_admit_v1(r.id) else security.mdg_cycle_step_v1(r.id) end;
    v_out := v_out || jsonb_build_array(jsonb_build_object('cycle', r.id, 'was', r.state, 'answer', a));
  end loop;
  -- report each daily cycle whose state changed since its last report (C23, to COORD)
  for r in select y.id, y.state, y.report, y.provider_ids, y.jobs from pipeline.mdg_cycles y
            where y.requested_by = 'mdg-daily-cycle' and coalesce(y.report->>'relayed_state', '') <> y.state loop
    perform security.relay_post_v1('CYCLE', 'COORD', 'CYCLE-' || v_date || '-' || left(r.id::text, 8) || '-' || r.state || '-' || to_char(clock_timestamp(), 'HH24MISSMS'), null, 'C23 report',
      '=== RELAY ===' || chr(10) || 'FROM: CYCLE (job mdg-daily-cycle)' || chr(10) || 'TO: COORD' || chr(10) ||
      'AT: ' || to_char(now() at time zone 'Australia/Sydney', 'YYYY-MM-DD HH24:MI') || ' AEDT (database clock)' || chr(10) ||
      'TYPE: C23 report, daily cycle ' || r.id || ' is ' || r.state || chr(10) ||
      'UNIVERSITIES: ' || cardinality(r.provider_ids) || '; JOBS: ' || jsonb_array_length(coalesce(r.jobs, '[]'::jsonb)) || chr(10) ||
      'REPORT: ' || left(coalesce((r.report - 'relayed_state')::text, '{}'), 3500) || chr(10) || '=== END RELAY ===');
    update pipeline.mdg_cycles set report = coalesce(report, '{}'::jsonb) || jsonb_build_object('relayed_state', r.state) where id = r.id;
  end loop;
  -- start the day's cycle when it is due
  v_due := security.mdg_daily_cycle_due_v1();
  if coalesce((v_due->>'due')::boolean, false) then
    begin
      v_start := security.mdg_cycle_start_v1(array(select (x #>> '{}')::uuid from jsonb_array_elements(v_due->'candidates') x),
                                             'daily scheduled cycle ' || v_date || ' (s1644, D55)', 'fields-v1@' || (v_due->>'build'), null);
      update pipeline.mdg_cycles set requested_by = 'mdg-daily-cycle' where id = (v_start->>'cycle')::uuid;
    exception when others then  -- a refused start is reported and not retried today: the refusal is recorded as an ended daily cycle row (so it holds no university)
      v_start := jsonb_build_object('refused', sqlerrm);
      insert into pipeline.mdg_cycles (id, country_id, provider_ids, reader_version, state, bursts, sources, jobs, report, requested_by, reason, ended_at)
      values (gen_random_uuid(), (select c.id from ref.countries c where c.iso_alpha2 = 'AU'), array(select (x #>> '{}')::uuid from jsonb_array_elements(v_due->'candidates') x),
              'fields-v1@' || (v_due->>'build'), 'ended', '{}'::jsonb, '{}'::jsonb, '[]'::jsonb, jsonb_build_object('stop', 'START_REFUSED: ' || left(sqlerrm, 300)),
              'mdg-daily-cycle', 'daily scheduled cycle ' || v_date || ' (s1644, D55): start refused', now());
    end;
  end if;
  return jsonb_build_object('ok', true, 'moved', v_out, 'due', v_due, 'start', v_start);
end $function$;
comment on function security.mdg_daily_cycle_tick_v1() is
  'CF-247 s1644 (D55): with mdg.daily_cycle_on, admits and steps the daily cycles, starts the day''s cycle when due, and reports each state change to COORD (C23)';
revoke all on function security.mdg_daily_cycle_tick_v1() from public, anon, authenticated;

insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('mdg-daily-cycle', 'Platform upkeep', 16, 'Daily scheduled cycle', 'Every 15 minutes, when mdg.daily_cycle_on is on: admits and steps the daily controller cycles and starts the day''s cycle at mdg.daily_cycle_hour (Melbourne) over every university with an active mapping (at most mdg.daily_cycle_max_universities), pinned to cycle.intended_reader_build; reports each state change to COORD (C23).', 6, false, null)
on conflict (jobname) do nothing;
select cron.schedule('mdg-daily-cycle', '*/15 * * * *', $cmd$select security.mdg_daily_cycle_tick_v1();$cmd$);
