-- CF-247 s1888 "Engine control" screen (Settings › Engine control).
-- Approval (RULE 0.1): APPROVED BY NAME, in writing, by the Platform Admin, 10 Dec 2026 22:47 AEDT ("Engine control screen"); at 23:08 AEDT the
--   Platform Admin asked S1 to spin an agent to build it. Generic engine and UI work only (RULE 0.1): no university, course, URL, word list or amount.
-- Design note: admin docs/platform/2026-12-10-s1-engine-control-screen.md.
-- What it adds:
-- 1. Scheduler targets: pipeline.rollup_target_controls (one row a target the Platform Admin acted on): paused (a paused target is not started
--    on its schedule; everything else about it is kept) and run_requested_at (Run now: the next scheduler minute runs the target once through
--    security.rollup_run_target_v1, the same call_sql path, md5 check and run record as a scheduled run; its schedule is kept). A side table and
--    not new columns: the scheduler holds pipeline.rollup_targets during each run, so a column change could not get its lock (rehearsals
--    48547144799 and 48547750892). security.rollup_tick_v1 joins it and honours both, and the engine mode below.
-- 2. Engine mode (G2): setting engine.mode, 0 Normal, 1 Catch-up, 2 Yearly refresh, read with security.pipeline_num_v1. Catch-up runs the targets
--    in engine.catch_up_targets first (the gap controller and the D74 targets); Yearly refresh runs engine.yearly_refresh_targets first, and
--    security.read_needed_v1 re-reads a filled course page whose last good read is older than the moment Yearly refresh was switched on (its
--    filled check is by reporting year, as before). The mode is changed on Settings through the existing settings write, with a reason.
-- 3. Universities: pipeline.engine_provider_controls (one row a university the Platform Admin acted on). Pause holds the university in the three
--    D74 pickers (security.d74_intake_candidates_v1, d74_field_candidates_v1, d74_extra_candidates_v1, through security.engine_pick_ok_v1). Kick
--    queues one run of rollup target engine-kick: security.gap_reevaluate_v2 (the provider-scoped equivalent of gap_reevaluate_v1, which now
--    delegates to it) and the three D74 ticks with the pickers focused on that university (transaction setting cf.engine_focus_provider).
-- 4. security.engine_control_v1 (SECURITY DEFINER): Run now, Pause, Resume, Priority up / down (inside or outside the protected band set by
--    rollup.protected_priority_max, never across it), Restart (cancels only a run that has held its target longer than
--    engine.restart_stuck_after_seconds: the lease the scheduler holds; nothing in the catalogue is touched), university Pause, Resume and Kick.
--    Each needs a reason and is logged in pipeline.admin_control_events (area engine; detail by, before, after, reason, reverse).
--    Screen calls: public.admin_engine_control_v1() (read) and public.admin_engine_control_write_v1(action, args), Platform Admin only
--    (security.current_role_rank() >= 6, as the other admin writes).
-- Live head read 11 Dec 2026 00:30 AEDT: 20261214235000 (S2-Dev-B's IELTS fix #2187 took 20261214233000 and s1887; the universal English reader #2189 took 20261214235000), so this is 20261215000000 and s1888; the six edited bodies were checked live again (md5 unchanged). Active cron jobs: 21, unchanged (engine-kick is a rollup target,
--   started by the existing rollup-scheduler job).
-- Replaces: security.rollup_tick_v1 (pg_get_functiondef md5 c18816cf35d6790cd82373ad0fe3036e), security.d74_intake_candidates_v1
--   (2fe66bdb7170ebec5215e799d34f74fe), security.d74_field_candidates_v1 (174e84c2661113047023f83850267007), security.d74_extra_candidates_v1
--   (42724cbf607e8e0a4e6c6b7a174c608c), security.read_needed_v1 (144c8d4d8c47b07c4c15670bb38ef41d), security.gap_reevaluate_v1
--   (b2c68c083d704f514d3391cdedd317d7, now a call of security.gap_reevaluate_v2 with no university): exact edits, each found once.
-- Retires: nothing.
-- Guards: md5 pre-checks, edit points found exactly once. G1: one rollup target catalogued, no cron row. G2: every number a setting (fixed
--   technical values marked). G3: no consumer object. Manual locks untouched. No catalogue value. Nothing dropped or deleted. Spend: none.
-- Spec: tests/uat/cf-247-s1888-engine-control-contract.spec.mjs.

-- pre-checks: every body this migration edits is the one read live
do $pre$
declare x record;
begin
  for x in select * from (values
    ('security.rollup_tick_v1()', 'c18816cf35d6790cd82373ad0fe3036e'),
    ('security.d74_intake_candidates_v1(integer,integer)', '2fe66bdb7170ebec5215e799d34f74fe'),
    ('security.d74_field_candidates_v1(integer,integer)', '174e84c2661113047023f83850267007'),
    ('security.d74_extra_candidates_v1(integer,integer)', '42724cbf607e8e0a4e6c6b7a174c608c'),
    ('security.read_needed_v1(uuid,text)', '144c8d4d8c47b07c4c15670bb38ef41d'),
    ('security.gap_reevaluate_v1(integer)', 'b2c68c083d704f514d3391cdedd317d7')) v(sig, m)
  loop
    if md5(replace(pg_get_functiondef(x.sig::regprocedure), chr(13), '')) <> x.m then
      raise exception 's1888 pre-check: % is not the expected live body (md5 %)', x.sig, md5(pg_get_functiondef(x.sig::regprocedure));
    end if;
  end loop;
  if exists (select from pipeline.rollup_targets where target_code = 'engine-kick') then raise exception 's1888 pre-check: target engine-kick already exists'; end if;
end $pre$;

set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 'pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 'pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- 1. settings (G2): label, range, unit and used_by; shown on Settings › Settings (section Engine control) and changed there with a reason
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
values
  ('pipeline', 'engine.mode', 'Engine mode',
   '0 Normal: the scheduler''s usual order (protected priorities, then starved targets, then priority). 1 Catch-up: the targets listed in Engine mode: Catch-up targets (the gap controller and the D74 writers) start first in every tick. 2 Yearly refresh: the targets listed in Engine mode: Yearly refresh targets start first, and a course page whose fields are filled for the reporting year is read again when its last good read is older than the moment Yearly refresh was switched on. Changed on Settings › Engine control or here, with a reason.',
   'number', '0'::jsonb, 0, 2, 'mode (0 normal, 1 catch-up, 2 yearly refresh)', 3901, 'CF-247 s1888 Engine control (Platform Admin approval by name 10 Dec 2026 22:47)', 'Engine control',
   'security.rollup_tick_v1 (rollup-scheduler), security.read_needed_v1 (public.svc_ondemand_submit_v1), public.admin_engine_control_v1', now()),
  ('pipeline', 'engine.catch_up_targets', 'Engine mode: Catch-up targets',
   'Scheduler targets (rollup target codes) that start first in every tick while the engine mode is Catch-up, in their priority order.',
   'list', '["gap-controller","d74-verified-intakes","d74-verified-fees-english","d74-verified-deadline-duration","d74-fee-schedules","d74-proof-chunks"]'::jsonb,
   null, null, 'targets', 3902, 'CF-247 s1888 Engine control: the gap controller and the D74 targets', 'Engine control', 'security.rollup_tick_v1 (rollup-scheduler)', now()),
  ('pipeline', 'engine.yearly_refresh_targets', 'Engine mode: Yearly refresh targets',
   'Scheduler targets (rollup target codes) that start first in every tick while the engine mode is Yearly refresh, in their priority order.',
   'list', '["link-refresh-daily","gap-controller","course-field-reader"]'::jsonb,
   null, null, 'targets', 3903, 'CF-247 s1888 Engine control', 'Engine control', 'security.rollup_tick_v1 (rollup-scheduler)', now()),
  ('pipeline', 'engine.kicks_per_tick', 'Engine control: university kicks a run',
   'How many queued university kicks one run of the engine-kick target carries out (each is a gap re-check and the three D74 ticks for that university). 0 holds the queue.',
   'number', '1'::jsonb, 0, 10, 'universities', 3904, 'CF-247 s1888 Engine control', 'Engine control', 'security.engine_kick_tick_v1 (rollup target engine-kick)', now()),
  ('pipeline', 'engine.kick_gap_limit', 'Engine control: gaps re-checked a kick',
   'The most solved or given-up gaps of the university one kick re-checks (security.gap_reevaluate_v2).',
   'number', '50'::jsonb, 1, 1000, 'gaps', 3905, 'CF-247 s1888 Engine control', 'Engine control', 'security.engine_kick_tick_v1 (rollup target engine-kick)', now()),
  ('pipeline', 'engine.restart_stuck_after_seconds', 'Engine control: a run is stuck after',
   'Restart stops a target''s run only when the run has held its target for longer than this (the database stops a statement at 120 seconds, so a longer hold is stuck). Its unfinished work is rolled back; nothing else is changed.',
   'number', '150'::jsonb, 60, 3600, 'seconds', 3906, 'CF-247 s1888 Engine control', 'Engine control', 'security.engine_control_v1 (Restart)', now()),
  ('pipeline', 'engine.priority_lowest', 'Engine control: lowest priority a target can be moved to',
   'Priority down stops here. Priority up stops at the first unprotected priority (one after Rollup order: protected priorities); a protected target stays protected.',
   'number', '100'::jsonb, 10, 1000, 'priority', 3907, 'CF-247 s1888 Engine control', 'Engine control', 'security.engine_control_v1 (Priority up / down)', now())
on conflict (toolset_key, key) do nothing;

-- 2. scheduler targets: paused and Run now
create table if not exists pipeline.rollup_target_controls (
  target_code text primary key,
  paused boolean not null default false,
  run_requested_at timestamptz,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table pipeline.rollup_target_controls is 'CF-247 s1888 Engine control: one row a scheduler target (pipeline.rollup_targets.target_code) the Platform Admin acted on. paused holds the target off its schedule (Pause; enabled stays the owner''s on/off switch); run_requested_at is Run now: the next scheduler tick runs the target once (security.rollup_run_target_v1) and clears it. Changed only through security.engine_control_v1 and the tick. Never read by the consumer API.';
alter table pipeline.rollup_target_controls enable row level security;
revoke all on table pipeline.rollup_target_controls from public, anon, authenticated;

-- 3. universities: pause in the D74 pickers, kick
create table if not exists pipeline.engine_provider_controls (
  provider_id uuid primary key references catalogue.providers(id),
  paused boolean not null default false,
  kick_requested_at timestamptz,
  kick_requested_by uuid,
  last_kick_started_at timestamptz,
  last_kick_finished_at timestamptz,
  last_kick_result jsonb,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table pipeline.engine_provider_controls is 'CF-247 s1888 Engine control: one row a university the Platform Admin paused or kicked. paused holds it in the D74 pickers (security.engine_pick_ok_v1); kick_requested_at queues one run of rollup target engine-kick (gap re-check and the D74 ticks for that university). Changed only through security.engine_control_v1, each change logged in pipeline.admin_control_events (area engine). Never read by the consumer API.';
alter table pipeline.engine_provider_controls enable row level security;
revoke all on table pipeline.engine_provider_controls from public, anon, authenticated;

create or replace function security.engine_list_setting_v1(p_key text)
returns text[] language sql stable security definer set search_path to '' as $f$
  select coalesce(array(select jsonb_array_elements_text(s.value) from pipeline.platform_toolset_settings s
                         where s.toolset_key = 'pipeline' and s.key = p_key and jsonb_typeof(s.value) = 'array'), '{}'::text[])
$f$;
comment on function security.engine_list_setting_v1(text) is 'CF-247 s1888: a list setting of toolset pipeline as text[] (empty when absent).';

create or replace function security.engine_pick_ok_v1(p_provider uuid)
returns boolean language sql stable security definer set search_path to '' as $f$
  select not exists (select from pipeline.engine_provider_controls c where c.provider_id = p_provider and c.paused)
     and (nullif(current_setting('cf.engine_focus_provider', true), '') is null
          or current_setting('cf.engine_focus_provider', true) = p_provider::text)
$f$;
comment on function security.engine_pick_ok_v1(uuid) is 'CF-247 s1888: whether the D74 pickers may take this university now: not paused on Engine control, and (during a kick) the kicked university.';

create or replace function security.engine_yearly_refresh_since_v1()
returns timestamptz language sql stable security definer set search_path to '' as $f$
  select s.updated_at from pipeline.platform_toolset_settings s
   where s.toolset_key = 'pipeline' and s.key = 'engine.mode' and security.pipeline_num_v1('engine.mode', 0) = 2
$f$;
comment on function security.engine_yearly_refresh_since_v1() is 'CF-247 s1888: when the engine mode was switched to Yearly refresh (null in any other mode).';

revoke all on function security.engine_list_setting_v1(text), security.engine_pick_ok_v1(uuid), security.engine_yearly_refresh_since_v1() from public, anon, authenticated;

-- 4. the scheduler honours Pause, Run now and the engine mode (exact edits)
select pg_temp.cf_edit_def('security.rollup_tick_v1()'::regprocedure, 'c18816cf35d6790cd82373ad0fe3036e',
  array[
    $o$        v_r record; v_el numeric; v_n int := 0;$o$,
    $o$  v_protect := security.pipeline_num_v1('rollup.protected_priority_max', 5)::int;$o$,
    $o$    select t.target_code, t.mode, d.due_at, d.n,$o$,
    $o$      from pipeline.rollup_targets t
      cross join lateral ($o$,
    $o$     where t.enabled and d.due_at is not null$o$,
    $o$     order by case when t.priority <= v_protect then 0 when d.first_due < v_tick - make_interval(mins => v_starve) then 1 else 2 end,  -- s1290: protected, then starved$o$,
    $o$      update pipeline.rollup_targets set last_due_at = v_r.due_at, updated_at = now() where target_code = v_r.target_code;$o$],
  array[
    $n$        v_r record; v_el numeric; v_n int := 0;
        v_first text[];  -- s1888 Engine control: the engine mode's targets$n$,
    $n$  v_protect := security.pipeline_num_v1('rollup.protected_priority_max', 5)::int;
  v_first := case security.pipeline_num_v1('engine.mode', 0)::int  -- s1888: 0 normal, 1 catch-up, 2 yearly refresh
               when 1 then security.engine_list_setting_v1('engine.catch_up_targets')
               when 2 then security.engine_list_setting_v1('engine.yearly_refresh_targets') else '{}'::text[] end;$n$,
    $n$    select t.target_code, t.mode, coalesce(d.due_at, t.last_due_at, v_tick) due_at, d.n,  -- s1888: a Run now of a target that is not due keeps its schedule$n$,
    $n$      from pipeline.rollup_targets t
      left join pipeline.rollup_target_controls tc on tc.target_code = t.target_code  -- s1888 Engine control: Pause and Run now
      cross join lateral ($n$,
    $n$     where t.enabled and ((d.due_at is not null and not coalesce(tc.paused, false)) or (tc.run_requested_at is not null and t.mode = 'live'))  -- s1888: Pause holds the schedule; Run now runs once$n$,
    $n$     order by case when tc.run_requested_at is not null then 0 when t.target_code = any (v_first) then 1 when t.priority <= v_protect then 2
                   when d.first_due < v_tick - make_interval(mins => v_starve) then 3 else 4 end,  -- s1290: protected, then starved; s1888: Run now, then the engine mode's targets$n$,
    $n$      update pipeline.rollup_targets set last_due_at = v_r.due_at, updated_at = now() where target_code = v_r.target_code;
      update pipeline.rollup_target_controls set run_requested_at = null where target_code = v_r.target_code and run_requested_at is not null;  -- s1888: a Run now is taken once$n$]);

-- 5. a paused university waits in the D74 pickers; a kick focuses them on one university (exact edits)
select pg_temp.cf_edit_def('security.d74_intake_candidates_v1(integer,integer)'::regprocedure, '2fe66bdb7170ebec5215e799d34f74fe',
  array[$o$where security.d74_write_stop_v1(p.id, 'intakes', p_year) is null) u$o$],
  array[$n$where security.d74_write_stop_v1(p.id, 'intakes', p_year) is null and security.engine_pick_ok_v1(p.id)) u  /* s1888 Engine control: paused or not the kicked university */$n$]);
select pg_temp.cf_edit_def('security.d74_field_candidates_v1(integer,integer)'::regprocedure, '174e84c2661113047023f83850267007',
  array[$o$where security.d74_write_stop_v1(p.id, f.fld, p_year) is null) x$o$],
  array[$n$where security.d74_write_stop_v1(p.id, f.fld, p_year) is null and security.engine_pick_ok_v1(p.id)) x  /* s1888 Engine control */$n$]);
select pg_temp.cf_edit_def('security.d74_extra_candidates_v1(integer,integer)'::regprocedure, '42724cbf607e8e0a4e6c6b7a174c608c',
  array[$o$and security.d74_write_stop_v1(p.id, f.field, p_year) is null$o$],
  array[$n$and security.d74_write_stop_v1(p.id, f.field, p_year) is null and security.engine_pick_ok_v1(p.id)  /* s1888 Engine control */$n$]);

-- 6. Yearly refresh: a filled page last read before the switch is read again (exact edit)
select pg_temp.cf_edit_def('security.read_needed_v1(uuid,text)'::regprocedure, '144c8d4d8c47b07c4c15670bb38ef41d',
  array[$o$  if last_ok < now() - make_interval(days => security.pipeline_num_v1('read.skip_filled_recheck_days', 30)::int) then$o$],
  array[$n$  if last_ok < security.engine_yearly_refresh_since_v1() then  -- s1888 Engine control: Yearly refresh re-reads a filled page last read before the switch
    return jsonb_build_object('decision', 'reread_due', 'why', 'yearly_refresh', 'filled', filled, 'course_id', c.id, 'last_read', last_ok);
  end if;
  if last_ok < now() - make_interval(days => security.pipeline_num_v1('read.skip_filled_recheck_days', 30)::int) then$n$]);

-- 7. the gap re-check for one university: gap_reevaluate_v2 is gap_reevaluate_v1 with a university filter; v1 calls it with none
select pg_temp.cf_edit_def('security.gap_reevaluate_v1(integer)'::regprocedure, 'b2c68c083d704f514d3391cdedd317d7',
  array[$o$security.gap_reevaluate_v1(p_limit integer)$o$,
        $o$where r.state = 'open' and p.state = 'solved'$o$,
        $o$where r.state = 'open' and p.state = 'exception'$o$],
  array[$n$security.gap_reevaluate_v2(p_limit integer, p_provider uuid)$n$,
        $n$where r.state = 'open' and p.state = 'solved' and (p_provider is null or r.provider_id = p_provider)$n$,
        $n$where r.state = 'open' and p.state = 'exception' and (p_provider is null or r.provider_id = p_provider)$n$]);
create or replace function security.gap_reevaluate_v1(p_limit integer)
returns jsonb language sql security definer set search_path to '' as $f$
  select security.gap_reevaluate_v2(p_limit, null)  -- s1888: one body; v2 with no university is v1
$f$;
revoke all on function security.gap_reevaluate_v2(integer, uuid) from public, anon, authenticated;
comment on function security.gap_reevaluate_v2(integer, uuid) is 'CF-247 s1888: security.gap_reevaluate_v1 for one university (null: all). Closes solved open gaps and requeues given-up ones whose cause changed, with receipts.';

-- 8. the kick: rollup target engine-kick
create or replace function security.engine_kick_tick_v1()
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare
  k record; v_t0 timestamptz; v_gap jsonb; v_i jsonb; v_f jsonb; v_x jsonb; v_err text; v_sum jsonb; v_out jsonb := '[]'::jsonb;
begin
  if not pg_try_advisory_xact_lock(hashtext('engine-kick-tick')) then return jsonb_build_object('busy', true); end if;  -- fixed: one kick run at a time
  for k in select c.provider_id, c.kick_requested_by, c.kick_requested_at from pipeline.engine_provider_controls c
            where c.kick_requested_at is not null and not c.paused
            order by c.kick_requested_at, c.provider_id
            limit greatest(0, security.pipeline_num_v1('engine.kicks_per_tick', 1)::int)
            for update skip locked
  loop
    v_t0 := clock_timestamp(); v_err := null; v_gap := null; v_i := null; v_f := null; v_x := null;
    begin
      v_gap := security.gap_reevaluate_v2(security.pipeline_num_v1('engine.kick_gap_limit', 50)::int, k.provider_id);
      perform set_config('cf.engine_focus_provider', k.provider_id::text, true);
      v_i := security.d74_intakes_tick_v1();
      v_f := security.d74_fields_tick_v1();
      v_x := security.d74_extra_fields_tick_v1();
      perform set_config('cf.engine_focus_provider', '', true);
    exception when others then
      get stacked diagnostics v_err = message_text;
      perform set_config('cf.engine_focus_provider', '', true);
    end;
    v_sum := jsonb_build_object(
      'gap', v_gap,
      'd74', (select jsonb_object_agg(x.k, jsonb_build_object('status', x.r->>'status', 'reason', x.r->>'reason', 'busy', x.r->'busy',
                       'jobs', case when jsonb_typeof(x.r->'admissions') = 'array' then jsonb_array_length(x.r->'admissions') else 0 end,
                       'batches', (select coalesce(sum(case when (a->>'batches') ~ '^[0-9]+$' then (a->>'batches')::int when a ? 'batch' then 1 else 0 end), 0)
                                     from jsonb_array_elements(case when jsonb_typeof(x.r->'admissions') = 'array' then x.r->'admissions' else '[]'::jsonb end) a)))
                from (values ('intakes', v_i), ('fees_english', v_f), ('deadline_duration', v_x)) x(k, r) where x.r is not null),
      'error', left(v_err, 500), 'ms', round(extract(epoch from clock_timestamp() - v_t0) * 1000)::int);
    update pipeline.engine_provider_controls
       set kick_requested_at = null, last_kick_started_at = v_t0, last_kick_finished_at = clock_timestamp(), last_kick_result = v_sum, updated_at = now()
     where provider_id = k.provider_id;
    insert into pipeline.admin_control_events(area, action, target, detail, actor)
    values ('engine', 'provider_kick_run', k.provider_id::text,
            jsonb_build_object('by', 'engine-kick', 'requested_by', k.kick_requested_by, 'requested_at', k.kick_requested_at, 'result', v_sum,
                               'reverse', 'nothing to reverse: a kick runs the existing gap re-check and D74 ticks, whose own receipts record each write'),
            k.kick_requested_by);
    v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', k.provider_id) || v_sum);
  end loop;
  return jsonb_build_object('kicks', v_out);
end $f$;
revoke all on function security.engine_kick_tick_v1() from public, anon, authenticated;
comment on function security.engine_kick_tick_v1() is 'CF-247 s1888: rollup target engine-kick. Carries out the oldest queued university kicks (engine.kicks_per_tick): security.gap_reevaluate_v2 for the university, then security.d74_intakes_tick_v1, d74_fields_tick_v1 and d74_extra_fields_tick_v1 with the D74 pickers focused on it. Logged in pipeline.admin_control_events (engine, provider_kick_run).';

-- 9. the controls
create or replace function security.engine_control_v1(p_action text, p_args jsonb, p_actor uuid)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare
  v_reason text := btrim(coalesce(p_args->>'reason', ''));
  v_code text := nullif(btrim(coalesce(p_args->>'target', '')), '');
  v_t pipeline.rollup_targets;
  v_tc pipeline.rollup_target_controls;
  v_c pipeline.engine_provider_controls;
  v_prov uuid;
  v_before jsonb; v_after jsonb; v_reverse text; v_out jsonb := '{}'::jsonb; v_event text;
  v_protect int := security.pipeline_num_v1('rollup.protected_priority_max', 5)::int;
  v_lowest int := security.pipeline_num_v1('engine.priority_lowest', 100)::int;
  v_new int; v_lo int; v_hi int;
  v_xmax xid; v_pid int; v_started timestamptz; v_limit int; v_held numeric;
begin
  if p_actor is null then raise exception 'Signed Platform Admin required' using errcode = '42501'; end if;
  if length(v_reason) < 10 or length(v_reason) > 1000 then raise exception 'INVALID_INPUT: give a reason of at least 10 characters'; end if;
  if p_action in ('run_now', 'pause', 'resume', 'priority_up', 'priority_down', 'restart') then
    select * into v_t from pipeline.rollup_targets where target_code = v_code;
    if v_t.target_code is null then raise exception 'INVALID_INPUT: choose a scheduler target'; end if;
    insert into pipeline.rollup_target_controls(target_code, updated_by) values (v_code, p_actor) on conflict (target_code) do nothing;
    select * into v_tc from pipeline.rollup_target_controls where target_code = v_code for update;
    v_before := jsonb_build_object('enabled', v_t.enabled, 'paused', v_tc.paused, 'priority', v_t.priority, 'run_requested_at', v_tc.run_requested_at);
    if p_action in ('priority_up', 'priority_down') then
      begin
        perform 1 from pipeline.rollup_targets where target_code = v_code for update nowait;
      exception when lock_not_available then
        raise exception 'INVALID_INPUT: % is running now; try again when its run ends', v_code;
      end;
    end if;
  elsif p_action in ('provider_pause', 'provider_resume', 'provider_kick') then
    v_prov := case when pg_input_is_valid(p_args->>'provider_id', 'uuid') then (p_args->>'provider_id')::uuid end;
    if v_prov is null or not exists (select from catalogue.providers p where p.id = v_prov) then raise exception 'INVALID_INPUT: choose a university'; end if;
    insert into pipeline.engine_provider_controls(provider_id, updated_by) values (v_prov, p_actor) on conflict (provider_id) do nothing;
    begin
      select * into v_c from pipeline.engine_provider_controls where provider_id = v_prov for update nowait;
    exception when lock_not_available then
      raise exception 'INVALID_INPUT: a kick of this university is running now; try again when it ends';
    end;
    v_before := jsonb_build_object('paused', v_c.paused, 'kick_requested_at', v_c.kick_requested_at);
  else
    raise exception 'INVALID_INPUT: unknown action %', p_action;
  end if;

  case p_action
  when 'run_now' then
    if not v_t.enabled then raise exception 'INVALID_INPUT: % is switched off by its owner; Run now is for a target that is on', v_code; end if;
    if v_t.mode <> 'live' then raise exception 'INVALID_INPUT: % only records what is due (shadow); it cannot run', v_code; end if;
    update pipeline.rollup_target_controls set run_requested_at = coalesce(run_requested_at, now()), updated_at = now(), updated_by = p_actor where target_code = v_code;
    v_reverse := 'clear run_requested_at before the next scheduler minute';
    v_out := jsonb_build_object('queued', true, 'scheduler_on', security.pipeline_num_v1('rollup.scheduler_on', 0) >= 1);
  when 'pause', 'resume' then
    if v_tc.paused = (p_action = 'pause') then raise exception 'INVALID_INPUT: % is already %', v_code, case when v_tc.paused then 'paused' else 'running on its schedule' end; end if;
    update pipeline.rollup_target_controls set paused = (p_action = 'pause'), updated_at = now(), updated_by = p_actor where target_code = v_code;
    v_reverse := case when p_action = 'pause' then 'Resume (paused = false)' else 'Pause (paused = true)' end;
  when 'priority_up', 'priority_down' then
    v_lo := case when v_t.priority <= v_protect then 0 else v_protect + 1 end;  -- fixed: 0 is the first priority
    v_hi := case when v_t.priority <= v_protect then v_protect else greatest(v_lowest, v_t.priority) end;
    v_new := v_t.priority + case when p_action = 'priority_up' then -1 else 1 end;  -- fixed: one step
    if v_new < v_lo or v_new > v_hi then
      raise exception 'INVALID_INPUT: % stays between priority % and % (protected priorities end at %)', v_code, v_lo, v_hi, v_protect;
    end if;
    update pipeline.rollup_targets set priority = v_new, updated_at = now() where target_code = v_code;
    v_reverse := format('priority = %s', v_t.priority);
  when 'restart' then
    -- the scheduler's lease on a target is the row lock security.rollup_run_target_v1 holds while the run lasts
    select t.xmax into v_xmax from pipeline.rollup_targets t where t.target_code = v_code;
    select l.pid into v_pid from pg_catalog.pg_locks l
     where l.locktype = 'transactionid' and l.transactionid = v_xmax and l.granted and l.mode = 'ExclusiveLock' and l.pid <> pg_catalog.pg_backend_pid()
     limit 1;
    v_limit := security.pipeline_num_v1('engine.restart_stuck_after_seconds', 150)::int;
    if v_pid is not null then select a.xact_start into v_started from pg_catalog.pg_stat_activity a where a.pid = v_pid; end if;
    v_held := round(extract(epoch from now() - v_started)::numeric, 1);
    if v_pid is null then
      v_out := jsonb_build_object('restarted', false, 'finding', 'not_running');
    elsif v_started is null or v_started > now() - make_interval(secs => v_limit) then
      v_out := jsonb_build_object('restarted', false, 'finding', 'running_within_limit', 'held_seconds', v_held, 'limit_seconds', v_limit);
    else
      v_out := jsonb_build_object('restarted', pg_catalog.pg_cancel_backend(v_pid), 'finding', 'stuck_run_stopped', 'held_seconds', v_held, 'limit_seconds', v_limit);
    end if;
    v_reverse := 'nothing to reverse: a stopped run''s unfinished work is rolled back and the target runs again at its next due minute';
  when 'provider_pause', 'provider_resume' then
    if v_c.paused = (p_action = 'provider_pause') then raise exception 'INVALID_INPUT: the university is already %', case when v_c.paused then 'paused' else 'running' end; end if;
    update pipeline.engine_provider_controls set paused = (p_action = 'provider_pause'), updated_at = now(), updated_by = p_actor where provider_id = v_prov;
    v_reverse := case when p_action = 'provider_pause' then 'Resume the university (paused = false)' else 'Pause the university (paused = true)' end;
  when 'provider_kick' then
    if v_c.paused then raise exception 'INVALID_INPUT: the university is paused; resume it before a kick'; end if;
    update pipeline.engine_provider_controls set kick_requested_at = coalesce(kick_requested_at, now()), kick_requested_by = p_actor, updated_at = now(), updated_by = p_actor
     where provider_id = v_prov;
    v_out := jsonb_build_object('queued', true, 'runs_with', 'engine-kick',
                                'target_on', coalesce((select t.enabled and not coalesce(tc.paused, false) from pipeline.rollup_targets t
                                                        left join pipeline.rollup_target_controls tc on tc.target_code = t.target_code
                                                       where t.target_code = 'engine-kick'), false),
                                'scheduler_on', security.pipeline_num_v1('rollup.scheduler_on', 0) >= 1);
    v_reverse := 'clear kick_requested_at before the engine-kick target runs';
  end case;

  if v_prov is null then
    select jsonb_build_object('enabled', t.enabled, 'paused', coalesce(tc.paused, false), 'priority', t.priority, 'run_requested_at', tc.run_requested_at) into v_after
      from pipeline.rollup_targets t left join pipeline.rollup_target_controls tc on tc.target_code = t.target_code where t.target_code = v_code;
  else
    select jsonb_build_object('paused', c.paused, 'kick_requested_at', c.kick_requested_at) into v_after
      from pipeline.engine_provider_controls c where c.provider_id = v_prov;
  end if;
  v_event := case when v_prov is null then 'target_' || p_action else p_action end;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('engine', v_event, coalesce(v_code, v_prov::text),
          jsonb_build_object('by', p_actor::text, 'before', v_before, 'after', v_after, 'reason', v_reason, 'reverse', v_reverse) || v_out, p_actor);
  return jsonb_build_object('action', p_action, 'target', coalesce(v_code, v_prov::text), 'before', v_before, 'after', v_after) || v_out;
end $f$;
revoke all on function security.engine_control_v1(text, jsonb, uuid) from public, anon, authenticated;
comment on function security.engine_control_v1(text, jsonb, uuid) is 'CF-247 s1888 Engine control: run_now, pause, resume, priority_up, priority_down, restart (scheduler targets); provider_pause, provider_resume, provider_kick (universities). Each needs a reason (args.reason) and is logged in pipeline.admin_control_events (area engine).';

-- 10. screen calls (Platform Admin only)
create or replace function public.admin_engine_control_write_v1(p_action text, p_args jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null or coalesce(security.current_role_rank(), 0) < 6 then
    raise exception 'Signed Platform Admin required' using errcode = '42501';
  end if;
  return security.engine_control_v1(p_action, coalesce(p_args, '{}'::jsonb), v_actor);
end $f$;
revoke all on function public.admin_engine_control_write_v1(text, jsonb) from public, anon;
grant execute on function public.admin_engine_control_write_v1(text, jsonb) to authenticated;
comment on function public.admin_engine_control_write_v1(text, jsonb) is 'CF-247 s1888: Settings › Engine control writes (Platform Admin only), through security.engine_control_v1.';

create or replace function public.admin_engine_control_v1()
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare
  v_since timestamptz := now() - make_interval(hours => 24);  -- fixed: the screen's 24-hour window
  v_countries text[] := array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)));
  v_year int := security.d74_reporting_year_v1();
  v_protect int := security.pipeline_num_v1('rollup.protected_priority_max', 5)::int;
  v_mode int := security.pipeline_num_v1('engine.mode', 0)::int;
  v_first text[];
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then
    raise exception 'Signed Platform Admin required' using errcode = '42501';
  end if;
  v_first := case v_mode when 1 then security.engine_list_setting_v1('engine.catch_up_targets')
                         when 2 then security.engine_list_setting_v1('engine.yearly_refresh_targets') else '{}'::text[] end;
  return jsonb_build_object(
    'as_of', now(),
    'can_change', true,
    'scheduler_on', security.pipeline_num_v1('rollup.scheduler_on', 0) >= 1,
    'protected_priority_max', v_protect,
    'priority_lowest', security.pipeline_num_v1('engine.priority_lowest', 100)::int,
    'restart_stuck_after_seconds', security.pipeline_num_v1('engine.restart_stuck_after_seconds', 150)::int,
    'mode', (select jsonb_build_object('key', s.key, 'value', v_mode, 'label', s.label, 'help', s.help, 'min', s.min_value, 'max', s.max_value,
                                       'unit', s.unit, 'reason', s.reason, 'updated_at', s.updated_at, 'first_targets', to_jsonb(v_first),
                                       'yearly_refresh_since', security.engine_yearly_refresh_since_v1())
               from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'engine.mode'),
    'modes', jsonb_build_array(
      jsonb_build_object('value', 0, 'label', 'Normal', 'help', 'The scheduler''s usual order.'),
      jsonb_build_object('value', 1, 'label', 'Catch-up', 'help', 'The gap controller and the D74 targets start first.', 'targets', to_jsonb(security.engine_list_setting_v1('engine.catch_up_targets'))),
      jsonb_build_object('value', 2, 'label', 'Yearly refresh', 'help', 'The yearly refresh targets start first, and filled course pages last read before the switch are read again.', 'targets', to_jsonb(security.engine_list_setting_v1('engine.yearly_refresh_targets')))),
    'targets', coalesce((
      select jsonb_agg(jsonb_build_object(
               'target_code', t.target_code, 'group', t.rollup_group, 'priority', t.priority, 'schedule', t.schedule, 'enabled', t.enabled,
               'mode', t.mode, 'paused', coalesce(tc.paused, false), 'run_requested_at', tc.run_requested_at, 'protected', t.priority <= v_protect,
               'first_in_mode', t.target_code = any (v_first), 'note', t.note, 'max_age', t.max_age, 'expected_ms', t.expected_ms,
               'last_due_at', t.last_due_at, 'last_started_at', t.last_started_at, 'last_finished_at', t.last_finished_at,
               'last_status', t.last_status, 'last_error', left(t.last_error, 300), 'last_ms', t.last_ms,
               'last_run', case when lr.target_code is not null then jsonb_build_object('status', lr.status, 'tick_at', lr.tick_at, 'ms', lr.ms) end,
               'runs_24h', coalesce(agg.runs, 0), 'deferred_24h', coalesce(agg.deferred, 0), 'failed_24h', coalesce(agg.failed, 0),
               'rows_written_24h', w.rows_written)
             order by t.priority, t.target_code)
        from pipeline.rollup_targets t
        left join pipeline.rollup_target_controls tc on tc.target_code = t.target_code
        left join (select r.target_code, count(*) filter (where r.status in ('succeeded', 'failed', 'shadow_due', 'refused')) runs,
                          count(*) filter (where r.status = 'deferred') deferred, count(*) filter (where r.status = 'failed') failed
                     from pipeline.rollup_runs r where r.tick_at >= v_since group by r.target_code) agg on agg.target_code = t.target_code
        left join (select distinct on (r.target_code) r.target_code, r.status, r.tick_at, r.ms
                     from pipeline.rollup_runs r where r.tick_at >= v_since order by r.target_code, r.tick_at desc, r.id desc) lr on lr.target_code = t.target_code
        left join (select x.tick, sum(x.rows_written) rows_written from pipeline.d74_write_runs x where x.run_at >= v_since group by x.tick) w on w.tick = t.target_code),
      '[]'::jsonb),
    'providers', coalesce((
      select jsonb_agg(jsonb_build_object(
               'provider_id', p.id, 'name', coalesce(p.display_name, p.canonical_name), 'country', co.iso_alpha2,
               'paused', coalesce(c.paused, false), 'kick_requested_at', c.kick_requested_at, 'last_kick_finished_at', c.last_kick_finished_at,
               'last_kick_result', c.last_kick_result, 'last_batch_at', b.last_batch_at, 'in_d74', e.provider_id is not null)
             order by coalesce(p.display_name, p.canonical_name), p.id)
        from catalogue.providers p
        left join ref.countries co on co.id = p.country_id
        left join pipeline.engine_provider_controls c on c.provider_id = p.id
        left join (select p2.id provider_id from catalogue.providers p2
                     join ref.countries c2 on c2.id = p2.country_id and c2.iso_alpha2 = any (v_countries)
                     join ref.provider_types t2 on t2.id = p2.provider_type_id and t2.code in ('university', 'university_college')
                    where p2.lifecycle_status = 'active') e on e.provider_id = p.id
        left join (select x.provider_id, max(x.created_at) last_batch_at from pipeline.d74_field_batches x where x.reporting_year = v_year group by x.provider_id) b
               on b.provider_id = p.id
       where e.provider_id is not null or c.provider_id is not null),
      '[]'::jsonb),
    'reporting_year', v_year,
    'recent', coalesce((
      select jsonb_agg(jsonb_build_object('at', x.created_at, 'action', x.action, 'target', x.target, 'reason', x.detail->>'reason', 'by', x.detail->>'by',
                                          'before', x.detail->'before', 'after', x.detail->'after') order by x.id desc)
        from (select * from pipeline.admin_control_events e where e.area = 'engine' order by e.created_at desc, e.id desc
               limit 50) x),  -- fixed: the screen lists the last 50 engine changes
      '[]'::jsonb));
end $f$;
revoke all on function public.admin_engine_control_v1() from public, anon;
grant execute on function public.admin_engine_control_v1() to authenticated;
comment on function public.admin_engine_control_v1() is 'CF-247 s1888: Settings › Engine control read (Platform Admin only): the engine mode, every scheduler target with its last run, 24-hour runs, deferrals, failures and the rows written where the platform records them (pipeline.d74_write_runs), the D74 universities with pause and kick state, and the recent engine changes. Everything read live.';

-- 11. the kick target (G1): catalogued, no cron row (the rollup-scheduler job starts it)
insert into pipeline.rollup_targets(target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)
values ('engine-kick', null, 'select security.engine_kick_tick_v1()', md5('select security.engine_kick_tick_v1()'), '* * * * *', 'A', 2, true, 'live', 50000,
        interval '15 minutes', 's1888 Engine control: carries out queued university kicks (gap re-check and the D74 ticks for one university); returns at once when none is queued.')
on conflict do nothing;
insert into pipeline.automation_catalogue(jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('engine-kick', 'Platform upkeep', 33, 'Engine control: university kick',
        'Carries out a university kick queued on Settings › Engine control: the gap re-check for that university and the D74 intake, fee and English, closing-date and duration ticks focused on it. Returns at once when no kick is queued.', 6, true, null)
on conflict do nothing;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.rollup_target_controls', 'Platform', 'Engine control', 'Scheduler target pause and Run now', 'active', '{}'::text[], 's1888', 'Engine control screen'),
  ('table', 'pipeline.engine_provider_controls', 'Platform', 'Engine control', 'University pause (D74 pickers) and kick queue', 'active', '{}'::text[], 's1888', 'Engine control screen'),
  ('function', 'security.engine_control_v1', 'Platform', 'Engine control', 'Run now, pause, resume, priority, restart; university pause and kick', 'active', '{}'::text[], 's1888', 'Engine control screen'),
  ('function', 'security.engine_kick_tick_v1', 'Platform', 'Engine control', 'University kick step (rollup target engine-kick)', 'active', '{}'::text[], 's1888', 'Engine control screen'),
  ('function', 'security.engine_pick_ok_v1', 'Platform', 'Engine control', 'D74 picker filter: paused or not the kicked university', 'active', '{}'::text[], 's1888', 'Engine control screen'),
  ('function', 'security.gap_reevaluate_v2', 'Platform', 'Engine control', 'Gap re-check for one university (v1 delegates to it)', 'active', '{}'::text[], 's1888', 'Engine control screen'),
  ('function', 'public.admin_engine_control_v1', 'Admin', 'Engine control', 'Engine control screen read', 'active', '{}'::text[], 's1888', 'Engine control screen'),
  ('function', 'public.admin_engine_control_write_v1', 'Admin', 'Engine control', 'Engine control screen writes', 'active', '{}'::text[], 's1888', 'Engine control screen'),
  ('job', 'engine-kick', 'Platform', 'Engine control', 'Rollup target: university kicks, every minute (idle when none is queued)', 'active', '{}'::text[], 's1888', 'Engine control screen'),
  ('screen', 'Engine control', 'Admin', 'Engine control', 'Settings › Engine control', 'active', '{}'::text[], 's1888', 'Engine control screen')
on conflict do nothing;

-- read-back
do $rb$
declare d text;
begin
  d := pg_get_functiondef('security.rollup_tick_v1()'::regprocedure);
  if position('run_requested_at = null' in d) = 0 or position('not coalesce(tc.paused, false)' in d) = 0 or position('left join pipeline.rollup_target_controls tc' in d) = 0 or position('engine.catch_up_targets' in d) = 0 then
    raise exception 's1888 read-back: rollup_tick_v1 not edited'; end if;
  if position('engine_pick_ok_v1(p.id)' in pg_get_functiondef('security.d74_intake_candidates_v1(integer,integer)'::regprocedure)) = 0
     or position('engine_pick_ok_v1(p.id)' in pg_get_functiondef('security.d74_field_candidates_v1(integer,integer)'::regprocedure)) = 0
     or position('engine_pick_ok_v1(p.id)' in pg_get_functiondef('security.d74_extra_candidates_v1(integer,integer)'::regprocedure)) = 0 then
    raise exception 's1888 read-back: a D74 picker not edited'; end if;
  if position('yearly_refresh' in pg_get_functiondef('security.read_needed_v1(uuid,text)'::regprocedure)) = 0 then raise exception 's1888 read-back: read_needed_v1 not edited'; end if;
  if position('gap_reevaluate_v2(p_limit, null)' in pg_get_functiondef('security.gap_reevaluate_v1(integer)'::regprocedure)) = 0 then raise exception 's1888 read-back: gap_reevaluate_v1 not delegating'; end if;
  if (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key like 'engine.%') < 7 then raise exception 's1888 read-back: settings missing'; end if;
  if security.pipeline_num_v1('engine.mode', -1) <> 0 then raise exception 's1888 read-back: engine.mode is not Normal'; end if;
  if not exists (select from pipeline.rollup_targets where target_code = 'engine-kick' and call_md5 = md5(call_sql) and enabled) then raise exception 's1888 read-back: engine-kick target'; end if;
  if not exists (select from pipeline.automation_catalogue where jobname = 'engine-kick') then raise exception 's1888 read-back: engine-kick not catalogued'; end if;
  if exists (select from pipeline.rollup_target_controls) then raise exception 's1888 read-back: a target starts paused or asked'; end if;
  -- no university is held by this migration: every D74 picker answers as before
  if exists (select from pipeline.engine_provider_controls) then raise exception 's1888 read-back: a university control row exists'; end if;
end $rb$;

-- post-check: the screen read and every control, as a signed-in Platform Admin, always undone (nothing kept)
do $pc$
declare v_admin uuid; v_prov uuid; r jsonb; v_o text; v_n int; v_err text; v_before bigint;
begin
  begin
    select ur.user_id into v_admin from security.user_roles ur join security.roles ro on ro.code = ur.role_code
     where ro.status = 'active' and ro.rank >= 6 and (ur.expires_at is null or ur.expires_at > now()) order by ro.rank desc limit 1;
    if v_admin is null then raise exception 's1888 post-check: no active Platform Admin to sign in as'; end if;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', v_admin::text, 'role', 'authenticated')::text, true);
    select max(id) into v_before from pipeline.admin_control_events;
    r := public.admin_engine_control_v1();
    if jsonb_array_length(r->'targets') <> (select count(*) from pipeline.rollup_targets) then raise exception 's1888 post-check: the read misses targets'; end if;
    if (r->'mode'->>'value')::int <> 0 or jsonb_array_length(r->'modes') <> 3 then raise exception 's1888 post-check: mode read'; end if;
    v_o := format('read: %s targets, %s universities, mode %s, scheduler_on %s', jsonb_array_length(r->'targets'), jsonb_array_length(r->'providers'),
                  r->'mode'->>'value', r->>'scheduler_on');
    -- a reason is required
    begin
      perform public.admin_engine_control_write_v1('pause', jsonb_build_object('target', 'engine-kick', 'reason', 'short'));
      raise exception 's1888 post-check: a short reason was accepted';
    exception when raise_exception then
      if sqlerrm not like 'INVALID_INPUT:%' then raise; end if;
    end;
    perform public.admin_engine_control_write_v1('pause', jsonb_build_object('target', 'engine-kick', 'reason', 's1888 post-check (rolled back)'));
    if not (select paused from pipeline.rollup_target_controls where target_code = 'engine-kick') then raise exception 's1888 post-check: pause'; end if;
    perform public.admin_engine_control_write_v1('resume', jsonb_build_object('target', 'engine-kick', 'reason', 's1888 post-check (rolled back)'));
    perform public.admin_engine_control_write_v1('run_now', jsonb_build_object('target', 'engine-kick', 'reason', 's1888 post-check (rolled back)'));
    if (select run_requested_at from pipeline.rollup_target_controls where target_code = 'engine-kick') is null then raise exception 's1888 post-check: run now'; end if;
    perform public.admin_engine_control_write_v1('priority_down', jsonb_build_object('target', 'engine-kick', 'reason', 's1888 post-check (rolled back)'));
    perform public.admin_engine_control_write_v1('priority_up', jsonb_build_object('target', 'engine-kick', 'reason', 's1888 post-check (rolled back)'));
    if (select priority from pipeline.rollup_targets where target_code = 'engine-kick') <> 2 then raise exception 's1888 post-check: priority'; end if;
    -- a protected target never leaves the protected band
    v_err := null;
    for v_n in 1 .. security.pipeline_num_v1('rollup.protected_priority_max', 5)::int loop
      begin
        perform public.admin_engine_control_write_v1('priority_down', jsonb_build_object('target', 'engine-kick', 'reason', 's1888 post-check (rolled back)'));
      exception when raise_exception then v_err := sqlerrm; exit;
      end;
    end loop;
    if v_err is null or (select priority from pipeline.rollup_targets where target_code = 'engine-kick') <> security.pipeline_num_v1('rollup.protected_priority_max', 5)::int then
      raise exception 's1888 post-check: the protected band was crossed'; end if;
    r := public.admin_engine_control_write_v1('restart', jsonb_build_object('target', 'engine-kick', 'reason', 's1888 post-check (rolled back)'));
    if r->>'finding' <> 'not_running' then raise exception 's1888 post-check: restart found %', r->>'finding'; end if;
    -- a university: pause holds it in the pickers, resume frees it, kick queues it
    select (x->>'provider_id')::uuid into v_prov from jsonb_array_elements(public.admin_engine_control_v1()->'providers') x where (x->>'in_d74')::boolean limit 1;
    if v_prov is not null then
      perform public.admin_engine_control_write_v1('provider_pause', jsonb_build_object('provider_id', v_prov, 'reason', 's1888 post-check (rolled back)'));
      if security.engine_pick_ok_v1(v_prov) then raise exception 's1888 post-check: a paused university is still picked'; end if;
      begin
        perform public.admin_engine_control_write_v1('provider_kick', jsonb_build_object('provider_id', v_prov, 'reason', 's1888 post-check (rolled back)'));
        raise exception 's1888 post-check: a paused university was kicked';
      exception when raise_exception then if sqlerrm not like 'INVALID_INPUT:%' then raise; end if;
      end;
      perform public.admin_engine_control_write_v1('provider_resume', jsonb_build_object('provider_id', v_prov, 'reason', 's1888 post-check (rolled back)'));
      if not security.engine_pick_ok_v1(v_prov) then raise exception 's1888 post-check: a resumed university is not picked'; end if;
      perform public.admin_engine_control_write_v1('provider_kick', jsonb_build_object('provider_id', v_prov, 'reason', 's1888 post-check (rolled back)'));
      if (select kick_requested_at from pipeline.engine_provider_controls where provider_id = v_prov) is null then raise exception 's1888 post-check: kick not queued'; end if;
      perform set_config('cf.engine_focus_provider', gen_random_uuid()::text, true);
      if security.engine_pick_ok_v1(v_prov) then raise exception 's1888 post-check: focus does not hold other universities'; end if;
      perform set_config('cf.engine_focus_provider', '', true);
    end if;
    select count(*) into v_n from pipeline.admin_control_events where id > v_before and area = 'engine' and detail ? 'reason' and detail ? 'before' and detail ? 'after' and detail ? 'reverse';
    v_o := v_o || format(' | controls ok: %s engine events logged; university tried: %s', v_n, coalesce(v_prov::text, 'none'));
    raise exception 'cf-s1888-undo';
  exception when raise_exception then
    if sqlerrm <> 'cf-s1888-undo' then raise; end if;
  end;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('cf.diag', v_o, true);
end $pc$;
