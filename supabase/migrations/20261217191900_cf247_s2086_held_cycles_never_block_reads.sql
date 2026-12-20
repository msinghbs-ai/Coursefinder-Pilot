-- CF-247 s2086 held cycles never block a read (COORD-S1 release 84, P0, 20 Dec 2026; S3-UniAdmit 21:07, a university's request waited on
-- a held cycle from an earlier, failed run). Inside the approved on-demand engine item; generic, no university values.
--   * security.workflow_stage_v1, read stage: only a cycle that is still running (reading, or admitted and being stepped) holds the university.
--     A held or ended cycle never blocks a new read.
--   * New security.mdg_held_cycle_close_v1(p_provider): the engine ends a held cycle that admitted nothing (admitted_at is null), is older than
--     the setting mdg.held_cycle_close_hours, and whose requesting workflow run is closed or gone. Its hold reason stays in report.stop; the
--     close is added to report.closed and logged in pipeline.admin_control_events (area 'engine', action 'held_cycle_closed').
--   * It runs in the read stage for the run's university, and every mdg-evaluate firing for all universities (security.mdg_evaluate_tick_v1).
--   * New setting mdg.held_cycle_close_hours (G2: label, range, unit, used_by).
-- No table shape, job or schedule change. G3 untouched. Nothing dropped or deleted. Spend: none.
-- Replaces: the read stage's wait on any cycle that is not ended (a held cycle never ended, so its university could never be read again)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2086-held-cycles-never-block-reads-contract.spec.mjs; rolled-back database test supabase/tests/s2086_held_cycles.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'mdg.held_cycle_close_hours', 'Controller: a held cycle that admitted nothing is ended after',
        'A controller cycle held with nothing admitted, whose workflow run has ended, is ended by the engine after this many hours; its hold reason is kept in its report. A held cycle never blocks a new read.',
        'number', to_jsonb(1), 1, 720, 'hours', 3504, 'CF-247 s2086 (COORD-S1 release 84)', 'Master Delta & Gap Controller',
        'security.mdg_held_cycle_close_v1 (s2086), from security.workflow_stage_v1 read and security.mdg_evaluate_tick_v1')
on conflict (toolset_key, key) do nothing;

create or replace function security.mdg_held_cycle_close_v1(p_provider uuid default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2086: end held cycles that admitted nothing, once their workflow run has ended and they are older than mdg.held_cycle_close_hours.
declare v_hours numeric := greatest(security.pipeline_num_v1('mdg.held_cycle_close_hours', 1), 1); r record; v_ids jsonb := '[]'::jsonb;
begin
  for r in
    select y.id, y.report->>'stop' stop, y.requested_by from pipeline.mdg_cycles y
     where y.state = 'held' and y.admitted_at is null
       and y.started_at < now() - make_interval(secs => (v_hours * 3600)::int)
       and (p_provider is null or p_provider = any (y.provider_ids))
       and not exists (select 1 from pipeline.university_runs u
                        where y.requested_by = 'workflow:' || u.id::text and u.state not in ('done', 'failed', 'refused'))
     order by y.started_at
     for update of y skip locked
  loop
    update pipeline.mdg_cycles y
       set state = 'ended', ended_at = now(),
           report = coalesce(y.report, '{}'::jsonb) || jsonb_build_object('closed', jsonb_build_object(
                      'at', now(), 'by', 'security.mdg_held_cycle_close_v1', 'held_reason', r.stop, 'after_hours', v_hours, 'admitted', 0))
     where y.id = r.id and y.state = 'held';
    insert into pipeline.admin_control_events (area, action, target, detail)
    values ('engine', 'held_cycle_closed', r.id::text,
            jsonb_build_object('cycle', r.id, 'held_reason', r.stop, 'requested_by', r.requested_by, 'after_hours', v_hours,
                               'rule', 'a held cycle that admitted nothing is ended once its run has ended (s2086)'));
    v_ids := v_ids || to_jsonb(r.id);
  end loop;
  return jsonb_build_object('closed', jsonb_array_length(v_ids), 'cycles', v_ids);
end $f$;
comment on function security.mdg_held_cycle_close_v1(uuid) is
  'CF-247 s2086: ends held controller cycles that admitted nothing, older than mdg.held_cycle_close_hours, whose workflow run has ended; the hold reason stays in report.stop and the close is logged.';
revoke all on function security.mdg_held_cycle_close_v1(uuid) from public, anon, authenticated;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2086 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2086 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- the read stage waits only for a running cycle; it first ends this university's held cycles that are due
select pg_temp.cf_edit_def('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure, '978e7a00cc13689f4d17f01767ae1299',
  array[$oa$    if exists (select 1 from pipeline.mdg_cycles y where r.provider_id = any (y.provider_ids) and y.state not in ('ended')) then$oa$],
  array[$na$    -- CF-247 s2086 (COORD-S1 release 84): a held cycle never blocks a read; one that admitted nothing is ended once due
    perform security.mdg_held_cycle_close_v1(r.provider_id);
    if exists (select 1 from pipeline.mdg_cycles y where r.provider_id = any (y.provider_ids) and y.state in ('reading', 'admitted')) then$na$]);

-- every mdg-evaluate firing ends the held cycles that are due, for every university
select pg_temp.cf_edit_def('security.mdg_evaluate_tick_v1()'::regprocedure, '1419f7ee8497caa75a8c10d74092b1ac',
  array[$oa$  return jsonb_build_object('ok', true, 'fees', v_f, 'intakes', v_i, 'cycles_stepped', v_steps);$oa$],
  array[$na$  return jsonb_build_object('ok', true, 'fees', v_f, 'intakes', v_i, 'cycles_stepped', v_steps,
                            'held_closed', security.mdg_held_cycle_close_v1(null));  -- CF-247 s2086$na$]);

do $rb$
declare d text := pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure);
begin
  if strpos(d, $x$y.state in ('reading', 'admitted')) then$x$) = 0 or strpos(d, $x$y.state not in ('ended')) then$x$) > 0 then
    raise exception 's2086 read-back: the read stage still waits on a cycle that is not running'; end if;
  if strpos(pg_get_functiondef('security.mdg_evaluate_tick_v1()'::regprocedure), 'mdg_held_cycle_close_v1(null)') = 0 then
    raise exception 's2086 read-back: mdg-evaluate does not end due held cycles'; end if;
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'mdg.held_cycle_close_hours'
                   and label is not null and min_value is not null and max_value is not null and unit = 'hours' and used_by is not null) then
    raise exception 's2086 read-back: the setting mdg.held_cycle_close_hours is incomplete'; end if;
end $rb$;
