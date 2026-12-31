-- CF-247 s2366 UpdateCycle-DailyStart (approved by the Platform Admin by name, 31 Dec 2026 02:19; COORD-S1 releases 559 and 651; UPDATE-CYCLE-V743.md section 6; author lane S2-Build-2; S2-Build numbers, merges
-- and deploys). Database only. Generic engine: no university, country, hour or number of courses is written here.
--   The update cycle (s2327, s2326) has its steps but nobody who calls them. This part is that caller:
--   (1) security.cycle_daily_tick_v1(): for each university of the setting cycle.daily_universities it moves today's look on, starts one run a day from the hour cycle.daily_hour (Melbourne time), and hands changed
--       lines to the read and compare. It works only through what is due, within the limits on Settings; it reads, compares and writes nothing itself.
--   (2) one university's fault stops only that university: it is undone, and recorded once a day by its own words. A line not handed over yet (the university is busy) is offered again at the next tick, so none is lost.
--   (3) security.cycle_run_report_v1(run): what a run found, one answer for every due course, and every line without an answer by name. Reads only.
--   Ships off: cycle.daily_on is 0, cycle.daily_universities is empty and cycle.update_on (s2327) is 0. Each of the three must be set, on Settings, with a reason.
--   It runs as a target of the platform's scheduler (pipeline.rollup_targets), as Admit now does: no cron job is added or changed.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No temporary objects. No catalogue value is written by this file. Spend: none by this file; on, the looks keep the limits of s2327.
-- Replaces: nothing
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2366-update-cycle-daily-start-contract.spec.mjs; rolled-back database test supabase/tests/s2366_update_cycle_daily_start.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare f text;
begin
  foreach f in array string_to_array('security.cycle_look_start_v1(uuid,text[],uuid[],uuid,text) security.cycle_look_step_v1(uuid,integer) security.cycle_hand_over_v1(uuid) security.cycle_update_start_v1(uuid,jsonb,uuid,text)', ' ') loop
    if to_regprocedure(f) is null then raise exception 's2366 pre-flight: % is not live yet; s2327 and s2326 go first', f; end if; end loop;
  if exists (select 1 from pipeline.rollup_targets where target_code = 'update-cycle-daily') then raise exception 's2366 pre-flight: the daily start is already registered'; end if;
  perform set_config('s2366.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
select 'pipeline', v.key, v.label, v.help, v.kind, v.value::jsonb, v.lo, v.hi, v.unit, v.sort, 'CF-247 s2366 UpdateCycle-DailyStart (Platform Admin 30 Dec 2026 23:29 and 31 Dec 2026 02:19): ships off', 'Governance',
       'security.cycle_daily_tick_v1 (s2366)', now()
  from (values
    ('cycle.daily_on', 'Update cycle: daily start on', '1: each university of the daily list starts its update cycle once a day by itself. 0: nothing starts by itself. The update cycle must be on too (cycle.update_on).', 'number', '0', 0, 1, 'switch', 4014),
    ('cycle.daily_hour', 'Update cycle: daily start from', 'The hour of the day, Melbourne time, from which the daily start may begin.', 'number', '18', 0, 23, 'hour', 4015),
    ('cycle.daily_universities', 'Update cycle: universities with a daily start', 'The universities (their ids) that start by themselves each day. Empty: none.', 'list', '[]', null, null, 'provider ids', 4016)) v(key, label, help, kind, value, lo, hi, unit, sort)
on conflict (toolset_key, key) do nothing;

create function security.cycle_daily_tick_v1()
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2366: the one caller of the update cycle's steps. Off: it answers so and does nothing
declare
  c_reason constant text := 'daily start of the update cycle'; v_now timestamp := now() at time zone 'Australia/Melbourne'; v_hour integer := security.pipeline_num_v1('cycle.daily_hour', 18)::integer;
  v_list jsonb := security.toolset_setting('pipeline', 'cycle.daily_universities'); x record; r pipeline.cycle_look_runs; h uuid; a jsonb; b jsonb; v_out jsonb := '[]'::jsonb; v_why text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('cycle.daily_on', 0) < 1 or security.pipeline_num_v1('cycle.update_on', 0) < 1 then return jsonb_build_object('on', false); end if;
  if not pg_try_advisory_xact_lock(hashtextextended('cycle_daily_tick', 0)) then return jsonb_build_object('on', true, 'why', 'BUSY'); end if;
  for x in select distinct on (e.v) e.v, case when pg_input_is_valid(e.v, 'uuid') then e.v::uuid end id from jsonb_array_elements_text(case when jsonb_typeof(v_list) = 'array' then v_list else '[]'::jsonb end) e(v) order by e.v loop
    a := null; b := null; v_why := null; r := null; h := null;
    begin
      if x.id is null then raise exception 'not a university id'; end if;
      select * into r from pipeline.cycle_look_runs q where q.provider_id = x.id and q.reason = c_reason order by q.created_at desc limit 1;
      if r.state = 'looking' then a := security.cycle_look_step_v1(r.id);
      elsif extract(hour from v_now) >= v_hour and (r.id is null or (r.created_at at time zone 'Australia/Melbourne')::date < v_now::date) then a := security.cycle_look_start_v1(x.id, null, null, null, c_reason);
      end if;
    exception when others then v_why := sqlerrm; end;
    -- the changed lines of an ended look, the oldest first; a university that is busy answers so and is asked again at the next tick
    begin
      select q.id into h from pipeline.cycle_look_runs q where q.provider_id = x.id and q.reason = c_reason and q.state = 'looked'
         and exists (select 1 from pipeline.cycle_due_lines t where t.run_id = q.id and t.handed_at is null and t.look_outcome in ('NEW_COPY', 'NO_LOOK_NEEDED')) order by q.created_at limit 1;
      if h is not null then b := security.cycle_hand_over_v1(h); end if;
    exception when others then v_why := concat_ws('; ', v_why, sqlerrm); end;
    if v_why is not null then  -- once a day by its own words
      insert into pipeline.admin_control_events (area, action, target, detail)
      select 'pipeline', 'cycle_daily_fault', x.v, jsonb_build_object('why', left(v_why, 500), 'day', v_now::date, 'run', coalesce(h, r.id), 'change_ref', 'CF-247 s2366')  -- fixed: display width
       where not exists (select 1 from pipeline.admin_control_events e where e.area = 'pipeline' and e.action = 'cycle_daily_fault' and e.target = x.v and e.detail->>'day' = v_now::date::text and e.detail->>'why' = left(v_why, 500));
    end if;
    v_out := v_out || jsonb_build_object('university', x.v, 'look', a, 'handed', b, 'fault', v_why);
  end loop;
  return jsonb_build_object('on', true, 'universities', v_out);
end $function$;
comment on function security.cycle_daily_tick_v1() is 'CF-247 s2366: the update cycle''s daily start and its next step for each university of cycle.daily_universities; off while cycle.daily_on or cycle.update_on is 0; service only.';

create function security.cycle_run_report_v1(p_run uuid)
returns jsonb
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2366: what one run found. A due line is answered when its look ended unchanged or held, or, where it was handed over, when the compare stored its outcome
  with l as materialized (
    select t.course_id, t.award_id, t.field, t.look_outcome, t.look_why,
           case when t.look_outcome in ('UNCHANGED', 'HELD') then t.look_outcome when t.update_run_id is not null then o.outcome end answer
      from pipeline.cycle_due_lines t
      left join lateral (select q.outcome from pipeline.cycle_outcomes q where q.run_id = t.update_run_id and q.field = t.field and q.entity_id = coalesce(t.course_id, t.award_id, t.provider_id) limit 1) o on true
     where t.run_id = p_run)
  select jsonb_build_object('run', r.id, 'university', r.provider_id, 'reason', r.reason, 'started', r.created_at, 'state', r.state, 'left_for_next', r.left_for_next,
    'lines', (select count(*) from l), 'courses', (select count(distinct l.course_id) from l),
    'courses_answered', (select count(*) from (select l.course_id from l where l.course_id is not null group by l.course_id having bool_and(l.answer is not null)) z),
    'answers', (select coalesce(jsonb_object_agg(z.a, z.n), '{}'::jsonb) from (select l.answer a, count(*) n from l where l.answer is not null group by 1) z),
    'open', (select coalesce(jsonb_agg(jsonb_build_object('course', z.course_id, 'award', z.award_id, 'field', z.field, 'look', z.look_outcome)), '[]'::jsonb) from (select * from l where l.answer is null order by l.course_id, l.field limit 200) z))  -- fixed: display length
    from pipeline.cycle_look_runs r where r.id = p_run
$function$;
comment on function security.cycle_run_report_v1(uuid) is 'CF-247 s2366: what one run of the update cycle found: answers by kind, courses fully answered, and every line still open; reads only.';

revoke all on function security.cycle_daily_tick_v1(), security.cycle_run_report_v1(uuid) from public, anon, authenticated;

insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('update-cycle-daily', 'Platform upkeep', 34, 'Update cycle: daily start',
        'Every 2 minutes, for the universities of cycle.daily_universities only: starts their update cycle once a day from cycle.daily_hour and moves it on, a few addresses at a time. Does nothing while cycle.daily_on or cycle.update_on is 0.', 6, false, null)
on conflict (jobname) do nothing;
insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, note)
values ('update-cycle-daily', null, 'select security.cycle_daily_tick_v1()', md5('select security.cycle_daily_tick_v1()'), '*/2 * * * *', 'B', 5, true, 'live', 45000,
        'CF-247 s2366 UpdateCycle-DailyStart: does nothing while cycle.daily_on or cycle.update_on is 0');

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.cycle_daily_tick_v1', 'L2 read', 'Admission', 'Starts the update cycle once a day for the listed universities and moves it on; off by cycle.daily_on', 'active', '{}'::text[], 's2366', 'UPDATE-CYCLE-V743.md section 6'),
  ('function', 'security.cycle_run_report_v1', 'L2 read', 'Admission', 'What one run of the update cycle found, one answer for every due course', 'active', '{}'::text[], 's2366', 'UPDATE-CYCLE-V743.md section 7, line 9'),
  ('job', 'update-cycle-daily', 'Platform', 'Platform upkeep', 'The daily start of the update cycle (rollup target, group B); off by cycle.daily_on', 'active', '{}'::text[], 's2366', 'UPDATE-CYCLE-V743.md section 6')
on conflict do nothing;

do $post$
begin
  if security.cycle_daily_tick_v1() is distinct from '{"on": false}'::jsonb then raise exception 's2366 read-back: the daily start is not off'; end if;
  if (select count(*) from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and (s.key, s.value) in (('cycle.daily_on', '0'::jsonb), ('cycle.daily_universities', '[]'::jsonb))) <> 2 then raise exception 's2366 read-back: the settings are not off'; end if;
  if not exists (select 1 from pipeline.rollup_targets t where t.target_code = 'update-cycle-daily' and t.call_md5 = md5(t.call_sql)) then raise exception 's2366 read-back: the scheduler target is not registered'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2366.cron') then raise exception 's2366 read-back: the number of active jobs moved'; end if;
  if has_function_privilege('authenticated', 'security.cycle_daily_tick_v1()', 'execute') or has_function_privilege('anon', 'security.cycle_run_report_v1(uuid)', 'execute') then raise exception 's2366 read-back: a function is open'; end if;
end $post$;
