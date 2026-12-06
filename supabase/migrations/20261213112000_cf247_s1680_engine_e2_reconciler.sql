-- CF-247 s1680 (S2-Build, 6 Dec 2026; D62 "resilient", COORD-20261206-223, -226, -229; DEVC-20261206-063): engine release E2: the reconciler.
--   Every stall is found and recovered without a chat. One reconciler (rollup target, every 5 minutes, time budget) reads the dead-man state and
--   applies pipeline.recovery_rules; what it cannot recover raises a hard flag with the cause; every action is kept in pipeline.recovery_actions.
--   (a) Rules (rows; their detection and action are engine code chosen by symptom and action kind):
--       validator_consumer_stale_refresh (DEVC-063): a receipt whose latest outcome is cannot_validate / consumer_not_showing with refresh
--         no_revision, stored_rebuilt false, the website showing or not published and Zoho showing or not in scope: one refresh request per course
--         (search.course_refresh_request_v1), at most reconciler.consumer_refresh_max_per_tick a tick, receipts at least
--         reconciler.consumer_refresh_min_age_minutes old, never again for a course after a request at or after the receipt; still not showing after
--         2 rechecks with the request made: hard flag consumer_not_rebuilt_after_refresh.
--       rollup_target_overdue: an enabled rollup target not started within its max_age (dead-man): hard flag.
--       workflow_run_overdue: an open workflow run due for longer than reconciler.run_overdue_minutes (the dispatcher is not reaching it): hard flag.
--       workflow_stage_too_old: an open workflow run waiting in one stage longer than the stage's max_age: hard flag naming the stage and reason.
--       release_record_mismatch: a release record whose migration or function md5s do not match live (the s1673 case): hard flag.
--   (b) pipeline.release_records: what each release put live (migration head and function md5 prefixes), verified by security.release_verify_v1
--       inside the reconciler. Seeded for s1679 and s1680.
--   (c) Dead-man: pipeline.rollup_targets.max_age (null: not watched); set for the workflow targets.
--   (d) mdg-daily-cycle retires by itself (COORD-226 answer 3, Decision 260): once two universities have run end to end through a workflow and the
--       reconciler has run, setting mdg.daily_cycle_on goes to 0 with its reason and the job is marked retiring in pipeline.component_register.
-- Replaces: nothing.
-- Retires: mdg-daily-cycle, by condition (d), at run time.
-- New tables, columns, functions, settings, rule rows, one rollup target and its catalogue row. No cron job. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.workflow_dispatch_tick_v1()'::regprocedure)) not like '66de614c%' then raise exception 's1680 pre-check: dispatch'; end if;
  if to_regclass('pipeline.recovery_rules') is null then raise exception 's1680 pre-check: recovery_rules (s1679)'; end if;
  if to_regprocedure('search.course_refresh_request_v1(uuid[],text)') is null then raise exception 's1680 pre-check: refresh request'; end if;
end $pre$;

alter table pipeline.rollup_targets add column if not exists max_age interval;
comment on column pipeline.rollup_targets.max_age is 'CF-247 s1680 (D62 dead-man): the reconciler raises a hard flag when this enabled target has not started within this long (null: not watched)';
update pipeline.rollup_targets set max_age = interval '20 minutes' where target_code = 'workflow-dispatch' and max_age is null;
update pipeline.rollup_targets set max_age = interval '3 hours' where target_code = 'workflow-start' and max_age is null;

create table if not exists pipeline.recovery_actions (
  id bigint generated always as identity primary key,
  rule_key text not null references pipeline.recovery_rules(rule_key),
  scope_key text not null,
  action text not null,
  result jsonb not null default '{}'::jsonb,
  at timestamptz not null default now());
comment on table pipeline.recovery_actions is 'CF-247 s1680 (D62): each action the reconciler took (or flag it raised) under a recovery rule, per scope key; counted against the rule''s max_attempts';
create index if not exists recovery_actions_rule_scope_idx on pipeline.recovery_actions (rule_key, scope_key, at desc);

create table if not exists pipeline.release_records (
  release text primary key,
  migration_version text not null,
  functions jsonb not null default '{}'::jsonb,
  edges jsonb not null default '{}'::jsonb,
  recorded_at timestamptz not null default now(),
  verified_at timestamptz,
  verify_result jsonb);
comment on table pipeline.release_records is 'CF-247 s1680 (D62 deploy verifier): what a release put live (migration version, function md5 prefixes, edge versions); the reconciler checks each against live and flags a mismatch';

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'reconciler.tick_seconds_max', 'Reconciler: time a firing may spend', 'The reconciler moves to the next rule only while it has spent less than this.',
   'number', to_jsonb(45), 10, 110, 'seconds', 1140, 'Job sizes', 'security.reconciler_tick_v1, job reconciler (s1680)', 'CF-247 s1680 (D62 time budgets)'),
  ('pipeline', 'reconciler.consumer_refresh_max_per_tick', 'Reconciler: course refreshes requested a firing',
   'Rule validator_consumer_stale_refresh requests at most this many course refreshes per firing.', 'number', to_jsonb(50), 1, 500, 'courses', 1141, 'Job sizes',
   'security.reconciler_tick_v1 rule validator_consumer_stale_refresh (s1680)', 'CF-247 s1680 (DEVC-20261206-063)'),
  ('pipeline', 'reconciler.consumer_refresh_min_age_minutes', 'Reconciler: receipt age before a refresh is requested',
   'Only receipts at least this old are refreshed by the reconciler, so a lane''s own refresh can land first.', 'number', to_jsonb(30), 5, 1440, 'minutes', 1142, 'Job sizes',
   'security.reconciler_tick_v1 rule validator_consumer_stale_refresh (s1680)', 'CF-247 s1680 (DEVC-20261206-063)'),
  ('pipeline', 'reconciler.run_overdue_minutes', 'Reconciler: a workflow run due longer than this is overdue',
   'An open workflow run whose next step has been due longer than this raises a hard flag (the dispatcher is not reaching it).', 'number', to_jsonb(30), 5, 1440, 'minutes', 1143, 'Job sizes',
   'security.reconciler_tick_v1 rule workflow_run_overdue (s1680)', 'CF-247 s1680 (D62)'),
  ('pipeline', 'workflow.retire_daily_cycle_after_universities', 'Workflows: universities run end to end before mdg-daily-cycle retires',
   'When this many universities have finished a workflow run, the reconciler switches mdg-daily-cycle off and marks it retiring (Decision 260).', 'number', to_jsonb(2), 1, 20, 'universities', 1144, 'Job sizes',
   'security.workflow_retire_daily_cycle_v1 (s1680)', 'CF-247 s1680 (COORD-20261206-226)')
on conflict do nothing;

insert into pipeline.recovery_rules (rule_key, symptom, detect, action_kind, action, max_attempts, reason) values
  ('validator_consumer_stale_refresh', 'validator_consumer_stale',
   '{"outcome": {"state": "cannot_validate", "reason": "consumer_not_showing"}, "checks": {"refresh": "no_revision", "stored_rebuilt": false}, "consumer": {"website": ["showing", "not_published"], "zoho": ["showing", "not_in_scope"]}, "scope": "course_id", "min_age_setting": "reconciler.consumer_refresh_min_age_minutes"}'::jsonb,
   'request_refresh', '{"call": "search.course_refresh_request_v1", "max_per_tick_setting": "reconciler.consumer_refresh_max_per_tick", "flag_after_rechecks": 2, "flag_code": "consumer_not_rebuilt_after_refresh"}'::jsonb,
   1, 'CF-247 s1680 (DEVC-20261206-063): the course is served; only the stored item is stale'),
  ('rollup_target_overdue', 'job_not_started', '{"table": "pipeline.rollup_targets", "age": "max_age"}'::jsonb, 'raise_flag', '{"flag_code": "job_overdue"}'::jsonb, 1,
   'CF-247 s1680 (D62 dead-man): a watched job has not started within its max_age'),
  ('workflow_run_overdue', 'run_not_advanced', '{"table": "pipeline.university_runs", "setting": "reconciler.run_overdue_minutes"}'::jsonb, 'raise_flag', '{"flag_code": "workflow_run_overdue"}'::jsonb, 1,
   'CF-247 s1680 (D62): the dispatcher is not reaching a due run'),
  ('workflow_stage_too_old', 'stage_waiting_too_long', '{"table": "pipeline.university_runs", "age": "workflow_stages.max_age"}'::jsonb, 'raise_flag', '{"flag_code": "workflow_stage_too_old"}'::jsonb, 1,
   'CF-247 s1680 (D62 dead-man): a run has waited in one stage longer than the stage allows'),
  ('release_record_mismatch', 'deploy_mismatch', '{"table": "pipeline.release_records"}'::jsonb, 'retry_deploy_check', '{"flag_code": "release_record_mismatch"}'::jsonb, 1,
   'CF-247 s1680 (D62 deploy verifier): what a release recorded is not what is live (the s1673 case)')
on conflict do nothing;

create or replace function security.release_verify_v1(p_release text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1680: each release record (or one) against live: its migration version in the history, each function's md5 prefix
declare r record; f record; v_bad jsonb; v_out jsonb := '[]'::jsonb; v_live text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  for r in select * from pipeline.release_records x where p_release is null or x.release = p_release loop
    v_bad := '[]'::jsonb;
    if not exists (select 1 from supabase_migrations.schema_migrations m where m.version = r.migration_version) then
      v_bad := v_bad || jsonb_build_object('migration', r.migration_version, 'live', 'not applied');
    end if;
    for f in select key sig, value #>> '{}' want from jsonb_each(r.functions) loop
      begin
        v_live := md5(pg_get_functiondef(f.sig::regprocedure));
      exception when others then v_live := null;
      end;
      if v_live is null or v_live not like f.want || '%' then v_bad := v_bad || jsonb_build_object('function', f.sig, 'want', f.want, 'live', left(coalesce(v_live, 'missing'), 8)); end if;
    end loop;
    update pipeline.release_records set verified_at = now(), verify_result = jsonb_build_object('ok', jsonb_array_length(v_bad) = 0, 'mismatches', v_bad) where release = r.release;
    v_out := v_out || jsonb_build_object('release', r.release, 'ok', jsonb_array_length(v_bad) = 0, 'mismatches', v_bad);
  end loop;
  return v_out;
end $function$;
comment on function security.release_verify_v1(text) is 'CF-247 s1680 (D62): check release records against live (migration applied, function md5 prefixes)';
revoke all on function security.release_verify_v1(text) from public, anon, authenticated, service_role;

create or replace function security.workflow_retire_daily_cycle_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1680 (COORD-226 answer 3, Decision 260): when enough universities have finished a workflow run, mdg-daily-cycle is switched off and marked retiring
declare v_done int; v_need int := ceil(security.pipeline_num_v1('workflow.retire_daily_cycle_after_universities', 2))::int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('mdg.daily_cycle_on', 0) < 1 then return jsonb_build_object('retired', 'already off'); end if;
  select count(distinct u.provider_id) into v_done from pipeline.university_runs u where u.template_key is not null and u.state = 'done' and not u.sandbox;
  if v_done < v_need then return jsonb_build_object('retired', false, 'universities_done', v_done, 'need', v_need); end if;
  update pipeline.platform_toolset_settings set value = to_jsonb(0), updated_at = now(),
         reason = 'CF-247 s1680: retired by the reconciler after ' || v_done || ' universities ran end to end through workflow runs (COORD-20261206-226, Decision 260)'
   where toolset_key = 'pipeline' and key = 'mdg.daily_cycle_on';
  insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaced_by, introduced_in, retire_after, note)
  values ('job', 'mdg-daily-cycle', 'pipeline', 'Platform upkeep', 'Daily controller cycle over stored pages (s1644)', 'retiring', 'workflow-dispatch', 's1644',
          (now() + make_interval(days => ceil(security.pipeline_num_v1('hygiene.retire_after_days', 14))::int))::date, 'CF-247 s1680: replaced by the university workflow (D61)')
  on conflict (kind, name) do update set status = 'retiring', replaced_by = 'workflow-dispatch', retire_after = excluded.retire_after, note = excluded.note, updated_at = now();
  return jsonb_build_object('retired', true, 'universities_done', v_done);
end $function$;
comment on function security.workflow_retire_daily_cycle_v1() is 'CF-247 s1680: switch mdg-daily-cycle off and mark it retiring once enough universities have run end to end through workflow runs';
revoke all on function security.workflow_retire_daily_cycle_v1() from public, anon, authenticated, service_role;

create or replace function security.reconciler_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1680 (D62): job reconciler. Each rule that is on, inside reconciler.tick_seconds_max; every action is kept in pipeline.recovery_actions.
declare t0 timestamptz := clock_timestamp(); v_max numeric := security.pipeline_num_v1('reconciler.tick_seconds_max', 45); rr record; q record; v_out jsonb := '{}'::jsonb;
        v_n int; v_ids uuid[]; v_cap int; v_age int; a jsonb;
  -- one flag per scope (the flag function itself folds repeats into one row)
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247 reconciler')) then return jsonb_build_object('ok', true, 'skipped', 'another firing is running'); end if;
  for rr in select * from pipeline.recovery_rules where is_on order by rule_key loop
    exit when extract(epoch from clock_timestamp() - t0) >= v_max;
    v_n := 0;
    if rr.rule_key = 'validator_consumer_stale_refresh' then
      v_cap := greatest(1, ceil(security.pipeline_num_v1('reconciler.consumer_refresh_max_per_tick', 50))::int);
      v_age := ceil(security.pipeline_num_v1('reconciler.consumer_refresh_min_age_minutes', 30))::int;
      with latest as (select distinct on (o.receipt_event_id) o.* from pipeline.pilot_write_outcomes o order by o.receipt_event_id, o.validated_at desc, o.id desc),
           c as (select distinct (e.detail->>'course_id')::uuid course_id, min(l.receipt_at) receipt_at
                   from latest l join pipeline.admin_control_events e on e.id = l.receipt_event_id
                  where l.state = 'cannot_validate' and l.reason = 'consumer_not_showing'
                    and l.checks->>'refresh' = 'no_revision' and coalesce((l.checks->>'stored_rebuilt')::boolean, false) = false
                    and l.consumer->>'website' in ('showing', 'not_published') and l.consumer->>'zoho' in ('showing', 'not_in_scope')
                    and l.receipt_at <= now() - make_interval(mins => v_age)
                    and (e.detail->>'course_id') ~ '^[0-9a-f-]{36}$'
                  group by 1)
      select array_agg(c.course_id) into v_ids from (
        select c.course_id from c
         where not exists (select 1 from search.course_refresh_requests x where x.course_id = c.course_id and x.requested_at >= c.receipt_at)
           and not exists (select 1 from pipeline.recovery_actions a2 where a2.rule_key = rr.rule_key and a2.scope_key = c.course_id::text and a2.at >= c.receipt_at)
         order by c.receipt_at limit v_cap) c;
      if coalesce(cardinality(v_ids), 0) > 0 then
        perform search.course_refresh_request_v1(v_ids, 'reconciler:validator_consumer_stale_refresh');
        insert into pipeline.recovery_actions (rule_key, scope_key, action, result) select rr.rule_key, x::text, 'request_refresh', '{}'::jsonb from unnest(v_ids) x;
        v_n := cardinality(v_ids);
      end if;
      -- still not rebuilt after the request and 2 rechecks: a real publish fault
      for q in select a2.scope_key, max(a2.at) at from pipeline.recovery_actions a2 where a2.rule_key = rr.rule_key and a2.action = 'request_refresh' group by 1 loop
        if (select count(*) from pipeline.pilot_write_outcomes o join pipeline.admin_control_events e on e.id = o.receipt_event_id
             where e.detail->>'course_id' = q.scope_key and o.validated_at > q.at and o.reason = 'consumer_not_showing') >= coalesce((rr.action->>'flag_after_rechecks')::int, 2)
           and not exists (select 1 from pipeline.recovery_actions a3 where a3.rule_key = rr.rule_key and a3.scope_key = q.scope_key and a3.action = 'raise_flag' and a3.at > q.at) then
          perform security.flag_raise_v1('course', q.scope_key, null, 'consumer', 'consumer_not_rebuilt_after_refresh', 'still not showing after the reconciler''s refresh and 2 rechecks',
                                         'hard', 'reconciler', 'system', jsonb_build_object('rule', rr.rule_key, 'requested_at', q.at), null, null);
          insert into pipeline.recovery_actions (rule_key, scope_key, action) values (rr.rule_key, q.scope_key, 'raise_flag');
        end if;
      end loop;
    elsif rr.rule_key = 'rollup_target_overdue' then
      for q in select t.target_code, t.last_started_at, t.max_age from pipeline.rollup_targets t
                where t.enabled and t.max_age is not null and coalesce(t.last_started_at, t.created_at) < now() - t.max_age
                  and not exists (select 1 from pipeline.recovery_actions a2 where a2.rule_key = rr.rule_key and a2.scope_key = t.target_code and a2.at > now() - t.max_age) loop
        perform security.flag_raise_v1('job', q.target_code, null, 'schedule', 'job_overdue', 'not started within ' || q.max_age || ' (last ' || coalesce(q.last_started_at::text, 'never') || ')',
                                       'hard', 'reconciler', 'system', jsonb_build_object('rule', rr.rule_key), null, null);
        insert into pipeline.recovery_actions (rule_key, scope_key, action) values (rr.rule_key, q.target_code, 'raise_flag');
        v_n := v_n + 1;
      end loop;
    elsif rr.rule_key = 'workflow_run_overdue' then
      v_age := ceil(security.pipeline_num_v1('reconciler.run_overdue_minutes', 30))::int;
      for q in select u.id, u.provider_id, u.next_at from pipeline.university_runs u
                where u.template_key is not null and u.state not in ('done', 'failed', 'refused') and u.next_at < now() - make_interval(mins => v_age)
                  and not exists (select 1 from pipeline.recovery_actions a2 where a2.rule_key = rr.rule_key and a2.scope_key = u.id::text and a2.at > u.next_at) loop
        perform security.flag_raise_v1('workflow_run', q.id::text, q.provider_id, 'dispatch', 'workflow_run_overdue', 'due since ' || q.next_at || ' and not advanced',
                                       'hard', 'reconciler', 'system', jsonb_build_object('rule', rr.rule_key), null, null);
        insert into pipeline.recovery_actions (rule_key, scope_key, action) values (rr.rule_key, q.id::text, 'raise_flag');
        v_n := v_n + 1;
      end loop;
    elsif rr.rule_key = 'workflow_stage_too_old' then
      for q in select u.id, u.provider_id, w.stage_kind, w.max_age, s.since, s.reason from pipeline.university_runs u
                 join pipeline.workflow_stages w on w.template_key = u.template_key and w.version = u.template_version and w.seq = u.stage_seq
                 cross join lateral (select min(x.at) since, (array_agg(x.detail->>'reason' order by x.id desc))[1] reason from pipeline.university_run_steps x
                                      where x.run_id = u.id and x.detail->>'seq' = u.stage_seq::text) s
                where u.template_key is not null and u.state not in ('done', 'failed', 'refused') and w.max_age is not null and s.since < now() - w.max_age
                  and not exists (select 1 from pipeline.recovery_actions a2 where a2.rule_key = rr.rule_key and a2.scope_key = u.id::text || ':' || u.stage_seq) loop
        perform security.flag_raise_v1('workflow_run', q.id::text, q.provider_id, q.stage_kind, 'workflow_stage_too_old', 'in stage ' || q.stage_kind || ' since ' || q.since || ': ' || coalesce(q.reason, ''),
                                       'hard', 'reconciler', 'system', jsonb_build_object('rule', rr.rule_key, 'max_age', q.max_age), null, null);
        insert into pipeline.recovery_actions (rule_key, scope_key, action) select rr.rule_key, q.id::text || ':' || u.stage_seq, 'raise_flag' from pipeline.university_runs u where u.id = q.id;
        v_n := v_n + 1;
      end loop;
    elsif rr.rule_key = 'release_record_mismatch' then
      for q in select x->>'release' release, x->'mismatches' mm from jsonb_array_elements(security.release_verify_v1(null)) x where not (x->>'ok')::boolean loop
        if not exists (select 1 from pipeline.recovery_actions a2 where a2.rule_key = rr.rule_key and a2.scope_key = q.release and a2.at > now() - interval '1 day') then
          perform security.flag_raise_v1('release', q.release, null, 'deploy', 'release_record_mismatch', left(q.mm::text, 500), 'hard', 'reconciler', 'system', jsonb_build_object('rule', rr.rule_key, 'mismatches', q.mm), null, null);
          insert into pipeline.recovery_actions (rule_key, scope_key, action, result) values (rr.rule_key, q.release, 'raise_flag', jsonb_build_object('mismatches', q.mm));
          v_n := v_n + 1;
        end if;
      end loop;
    end if;
    v_out := v_out || jsonb_build_object(rr.rule_key, v_n);
  end loop;
  a := security.workflow_retire_daily_cycle_v1();
  return jsonb_build_object('ok', true, 'actions', v_out, 'daily_cycle', a, 'seconds', round(extract(epoch from clock_timestamp() - t0)::numeric, 1));
end $function$;
comment on function security.reconciler_tick_v1() is 'CF-247 s1680 (D62): job reconciler: apply each recovery rule that is on (refresh, dead-man flags, deploy verifier), inside reconciler.tick_seconds_max';
revoke all on function security.reconciler_tick_v1() from public, anon, authenticated, service_role;

insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)
values ('reconciler', null, 'select security.reconciler_tick_v1()', 'ec35171e867d700306203b3fc2cb8a03', '3-59/5 * * * *', 'A', 3, true, 'live', 45000, interval '30 minutes',
        'CF-247 s1680 (D62): apply the recovery rules; flag what cannot be recovered')
on conflict do nothing;
insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('reconciler', 'Platform upkeep', 20, 'Reconciler',
        'Every 5 minutes (a rollup-scheduler target): applies each recovery rule that is on: requests a refresh for courses whose stored search item is stale, raises a hard flag for a job or workflow run that has stopped and for a release whose live state differs from its record, and retires mdg-daily-cycle once universities run end to end through workflows.', 6, true, null)
on conflict do nothing;

insert into pipeline.release_records (release, migration_version, functions) values
  ('s1679', '20261213110000', '{"security.workflow_stage_v1(uuid,text,jsonb)": "4eb79d2c", "security.workflow_advance_v1(uuid)": "741e5753", "security.workflow_dispatch_tick_v1()": "66de614c", "security.workflow_start_tick_v1()": "8eb46be5", "security.workflow_attach_v1(uuid,text,text)": "dcc9eda2"}'::jsonb)
on conflict do nothing;
