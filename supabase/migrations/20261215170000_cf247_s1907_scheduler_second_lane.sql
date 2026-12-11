-- CF-247 s1907: a second scheduler lane, so proof, judgement and the no-chat flow run beside the busy serial lane (item 2 of COORD-S1's brief).
-- APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 23:06 and 23:07 AEDT (S1-Build-Admission chat): "build items 1 to 3 from
-- COORD-S1's 23:07 design brief, with the 23:10 container direction, in that order." Item 2: "PARALLEL PROOF AND JUDGEMENT for whatever still uses
-- the queue (several workers or on the containers)". Generic engine work: no university, course, address, pattern, amount, date or period wording.
--
-- Measured 23:08: the one rollup lane (security.rollup_tick_v1, every minute, one tick lock) was busy 521 of 600 seconds; d74-verified-fees-english
-- 60 s a run, d74-verified-intakes 41 s, d74-proof-chunks 29 s; the course page cycle (s1905) had not run 4 minutes after release.
-- 1. security.rollup_tick_group_v1(group): the same tick as security.rollup_tick_v1 (made from its live body, md5-checked), for the targets of one
--    rollup group, with its own lock, so two lanes run side by side. Each target still runs alone (rollup_run_target_v1 locks its row).
-- 2. security.rollup_tick_v1 keeps lane A: the targets of group A (and any target with no group).
-- 3. Cron job rollup-scheduler-b (every minute) runs group B; catalogued. Switch: rollup.lane_b_on.
-- 4. Group B: the course page cycle and bulk admission (already B), the intake writer (d74-verified-intakes) and the gap controller, so lane A keeps
--    the proof chunks and the fee, English and link writers. Moving a target is a row change (rollup_targets.rollup_group).
-- Replaces: nothing (lane A is the existing tick, limited to its group)
-- Retires: nothing
-- G1: the new cron job is catalogued. G2: rollup.lane_b_on; the tick's budgets are the existing rollup.* settings. G3: no consumer object.
-- No AI. Nothing dropped or deleted. Active cron jobs go from 21 to 22 (limit 140).

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'rollup.lane_b_on', 'Rollup scheduler: lane B on',
        '1: the second lane (cron rollup-scheduler-b) runs the targets of rollup group B beside lane A. 0: lane B runs nothing (move its targets to group A to run them in lane A).',
        'number', to_jsonb(1), 0, 1, 'switch', 'Rollup scheduler', 'security.rollup_tick_group_v1', 3950, 'CF-247 s1907 (Platform Admin approval 11 Dec 2026 23:06/23:07)')
on conflict do nothing;

do $$
declare v_def text; v_new text; v_n integer;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.rollup_tick_v1()'::regprocedure) <> '4e0dbf60b192f5ab9b346fbdcdbae4cb' then
    raise exception 's1907: security.rollup_tick_v1 is not the expected live body';
  end if;
  v_def := pg_get_functiondef('security.rollup_tick_v1()'::regprocedure);
  -- 1. the lane procedure, from the live body
  v_new := v_def;
  v_n := (length(v_new) - length(replace(v_new, 'PROCEDURE security.rollup_tick_v1()', ''))) / length('PROCEDURE security.rollup_tick_v1()');
  if v_n <> 1 then raise exception 's1907: the procedure name is found % time(s)', v_n; end if;
  v_new := replace(v_new, 'PROCEDURE security.rollup_tick_v1()', 'PROCEDURE security.rollup_tick_group_v1(p_group text)');
  v_n := (length(v_new) - length(replace(v_new, 'hashtext(''cf247:rollup_tick'')', ''))) / length('hashtext(''cf247:rollup_tick'')');
  if v_n <> 2 then raise exception 's1907: the tick lock is found % time(s)', v_n; end if;
  v_new := replace(v_new, 'hashtext(''cf247:rollup_tick'')', 'hashtext(''cf247:rollup_tick:'' || p_group)');
  v_n := (length(v_new) - length(replace(v_new, 'where t.enabled and (', ''))) / length('where t.enabled and (');
  if v_n <> 1 then raise exception 's1907: the target filter is found % time(s)', v_n; end if;
  v_new := replace(v_new, 'where t.enabled and (', 'where t.enabled and coalesce(t.rollup_group, ''A'') = p_group and (');
  v_n := (length(v_new) - length(replace(v_new, 'if security.pipeline_num_v1(''rollup.scheduler_on'', 0) < 1 then return; end if;', '')))
         / length('if security.pipeline_num_v1(''rollup.scheduler_on'', 0) < 1 then return; end if;');
  if v_n <> 1 then raise exception 's1907: the scheduler switch is found % time(s)', v_n; end if;
  v_new := replace(v_new, 'if security.pipeline_num_v1(''rollup.scheduler_on'', 0) < 1 then return; end if;',
    'if security.pipeline_num_v1(''rollup.scheduler_on'', 0) < 1 then return; end if;' || chr(10)
    || '  -- CF-247 s1907: a lane other than A runs only while its switch is on (lane B: rollup.lane_b_on)' || chr(10)
    || '  if coalesce(p_group, '''') = '''' or p_group = ''A'' then return; end if;  -- lane A is security.rollup_tick_v1' || chr(10)
    || '  if p_group = ''B'' and security.pipeline_num_v1(''rollup.lane_b_on'', 1) < 1 then return; end if;');
  execute v_new;
  -- 2. lane A keeps its own targets
  v_new := replace(v_def, 'where t.enabled and (', 'where t.enabled and coalesce(t.rollup_group, ''A'') = ''A'' and (  -- CF-247 s1907: lane A' || chr(10) || '           ');
  execute v_new;
  if position('CF-247 s1907: lane A' in (select prosrc from pg_proc where oid = 'security.rollup_tick_v1()'::regprocedure)) = 0 then
    raise exception 's1907: security.rollup_tick_v1 did not take the edit';
  end if;
end
$$;
comment on procedure security.rollup_tick_group_v1(text) is
  'CF-247 s1907: the rollup tick for one group other than A (the same order, budgets and records as security.rollup_tick_v1, its own lock), so two lanes run side by side; lane B is switched by rollup.lane_b_on.';
revoke all on procedure security.rollup_tick_group_v1(text) from public, anon, authenticated;

-- 4. what lane B runs
update pipeline.rollup_targets set rollup_group = 'B', updated_at = now(),
       note = coalesce(note, '') || ' | CF-247 s1907 (11 Dec 2026): moved to lane B (rollup group B) beside the busy lane A.'
 where target_code in ('d74-verified-intakes', 'gap-controller') and coalesce(rollup_group, 'A') = 'A';

-- 3. the lane B job, catalogued first
insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('rollup-scheduler-b', 'Reports', 6, 'Rollup scheduler, lane B',
        'Every minute: runs the due targets of rollup group B (pipeline.rollup_targets) beside lane A, with the same order and time budgets (Settings > Pipeline settings > Rollup scheduler). Switch: rollup.lane_b_on.',
        6, false, null)
on conflict (jobname) do nothing;
select cron.schedule('rollup-scheduler-b', '* * * * *', $cmd$call security.rollup_tick_group_v1('B')$cmd$);
