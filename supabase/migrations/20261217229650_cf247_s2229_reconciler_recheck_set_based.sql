-- CF-247 s2229 Reconciler-RecheckSetBased (named by COORD-S1 under item 2 of 26 Dec 2026, release 377 §1, recorded in
-- V743-DECISION-AUTHORITY.md; S1-Build FINDING 29 Dec 00:52). General engine fix; no catalogue value (no university, address, code,
-- amount or date); no screen, no consumer object, table, index, job or schedule added or changed; one G2 setting added (reconciler.release_mismatch_reflag_hours, the existing once-a-day re-flag period of rule release_record_mismatch, default 24, so s32 passes on the copied live body).
--   * Cause: cron job 417 (group A, security.rollup_tick_v1) has failed on its statement timeout at every :03 and :33 firing since
--     28 Dec 22:03, always in target `reconciler`. Rule validator_consumer_stale_refresh rechecked every course it ever asked to refresh
--     (142) one at a time: each recheck counted pipeline.pilot_write_outcomes joined to pipeline.admin_control_events on
--     detail->>'course_id' (no index serves it) before testing whether the course was already flagged (121 of the 142 are). The rule's
--     budget (reconciler.tick_seconds_max) was checked only between rules, so the loop ran into the 120 s call limit.
--   * Now: the open requests (no raise_flag after the newest request_refresh) are read once, and their consumer_not_showing outcomes
--     since the oldest open request are read once (materialised); a course is flagged when it has at least flag_after_rechecks of them
--     after its newest request, exactly as before. Same filter, same threshold (from the rule row), same flag call and wording, same
--     recovery_actions row. The budget is also checked before the recheck and before each flag: past it, the rest waits for the next
--     firing and the answer lists the rule under `deferred`. Measured read-only on 29 Dec 01:2x: the recheck about 6 s (21 open
--     requests, 12,060 outcomes read once), the rule's unchanged refresh selection about 11 s.
--   * Not changed: the refresh selection and its request (s1680), the other four rules, the daily cycle call, the lock, the role check,
--     the answer's keys (one key, `deferred`, is added only when something was deferred). No row is written, withdrawn or moved here.
-- Live definition replaced (read 29 Dec 2026 01:2x AEDT; the migration stops if it differs):
--   security.reconciler_tick_v1()  prosrc md5 08da7bab78e36cc81a1f460a9bf39db8  (functiondef md5 d410b6e7; new body md5 f1d6fc4f4ef78fe58598a57d9e5a32c3)
-- G3 untouched (no consumer object). Nothing dropped or deleted. No temporary objects. No table.
-- Replaces: the per-course consumer refresh recheck loop of security.reconciler_tick_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2229-reconciler-recheck-set-based-contract.spec.mjs; rolled-back database test supabase/tests/s2229_reconciler_recheck_set_based.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function change

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.reconciler_tick_v1()'::regprocedure;
  if v is distinct from '08da7bab78e36cc81a1f460a9bf39db8' then raise exception 's2229: security.reconciler_tick_v1 is not the body read (%)', v; end if;
  perform set_config('s2229.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2229.build_key', security.d74_build_key_v1(), true);
  perform set_config('s2229.cron', (select count(*)::text from cron.job where active), true);
end $guard$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'reconciler.release_mismatch_reflag_hours', 'Reconciler: hours before a release mismatch is flagged again',
        'Rule release_record_mismatch raises its flag for a release at most once in this many hours.',
        'number', '24'::jsonb, '1', '168', 'hours', 1144, 'Job sizes', 'security.reconciler_tick_v1 rule release_record_mismatch (s1680, s2229)',
        'CF-247 s2229: the re-flag period moved out of the function body (G2, s32)')
on conflict do nothing;

CREATE OR REPLACE FUNCTION security.reconciler_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1680 (D62): job reconciler. Each rule that is on, inside reconciler.tick_seconds_max; every action is kept in pipeline.recovery_actions.
-- s2229 (Reconciler-RecheckSetBased): the consumer refresh recheck is read once for all open requests; the budget is also checked inside it.
declare t0 timestamptz := clock_timestamp(); v_max numeric := security.pipeline_num_v1('reconciler.tick_seconds_max', 45); v_reflag int := greatest(1, ceil(security.pipeline_num_v1('reconciler.release_mismatch_reflag_hours', 24))::int); rr record; q record; v_out jsonb := '{}'::jsonb;
        v_n int; v_ids uuid[]; v_cap int; v_age int; a jsonb; v_def jsonb := '[]'::jsonb;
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
      -- s2229: read once for every open request (one with no flag after it), not once a course; the budget is checked before the
      -- recheck and before each flag, so a recheck that would run past it waits for the next firing instead of the statement timeout
      if extract(epoch from clock_timestamp() - t0) >= v_max then
        v_def := v_def || to_jsonb(rr.rule_key);
      else
        for q in
          with req as (select a2.scope_key, max(a2.at) at from pipeline.recovery_actions a2 where a2.rule_key = rr.rule_key and a2.action = 'request_refresh' group by 1),
               opn as materialized (select r.scope_key, r.at from req r
                                     where not exists (select 1 from pipeline.recovery_actions a3 where a3.rule_key = rr.rule_key and a3.scope_key = r.scope_key and a3.action = 'raise_flag' and a3.at > r.at)),
               seen as materialized (select e.detail->>'course_id' scope_key, o.validated_at
                                       from pipeline.pilot_write_outcomes o join pipeline.admin_control_events e on e.id = o.receipt_event_id
                                      where o.reason = 'consumer_not_showing' and o.validated_at > (select min(p.at) from opn p))
          select p.scope_key, p.at from opn p left join seen s on s.scope_key = p.scope_key and s.validated_at > p.at
           group by p.scope_key, p.at
          having count(s.scope_key) >= coalesce((rr.action->>'flag_after_rechecks')::int, 2)
           order by p.scope_key
        loop
          if extract(epoch from clock_timestamp() - t0) >= v_max then v_def := v_def || to_jsonb(rr.rule_key); exit; end if;
          perform security.flag_raise_v1('course', q.scope_key, null, 'consumer', 'consumer_not_rebuilt_after_refresh', 'still not showing after the reconciler''s refresh and 2 rechecks',
                                         'hard', 'reconciler', 'auto', jsonb_build_object('rule', rr.rule_key, 'requested_at', q.at), null, null);
          insert into pipeline.recovery_actions (rule_key, scope_key, action) values (rr.rule_key, q.scope_key, 'raise_flag');
        end loop;
      end if;
    elsif rr.rule_key = 'rollup_target_overdue' then
      for q in select t.target_code, t.last_started_at, t.max_age from pipeline.rollup_targets t
                where t.enabled and t.max_age is not null and coalesce(t.last_started_at, t.created_at) < now() - t.max_age
                  and not exists (select 1 from pipeline.recovery_actions a2 where a2.rule_key = rr.rule_key and a2.scope_key = t.target_code and a2.at > now() - t.max_age) loop
        perform security.flag_raise_v1('job', q.target_code, null, 'schedule', 'job_overdue', 'not started within ' || q.max_age || ' (last ' || coalesce(q.last_started_at::text, 'never') || ')',
                                       'hard', 'reconciler', 'auto', jsonb_build_object('rule', rr.rule_key), null, null);
        insert into pipeline.recovery_actions (rule_key, scope_key, action) values (rr.rule_key, q.target_code, 'raise_flag');
        v_n := v_n + 1;
      end loop;
    elsif rr.rule_key = 'workflow_run_overdue' then
      v_age := ceil(security.pipeline_num_v1('reconciler.run_overdue_minutes', 30))::int;
      for q in select u.id, u.provider_id, u.next_at from pipeline.university_runs u
                where u.template_key is not null and u.state not in ('done', 'failed', 'refused') and u.next_at < now() - make_interval(mins => v_age)
                  and not exists (select 1 from pipeline.recovery_actions a2 where a2.rule_key = rr.rule_key and a2.scope_key = u.id::text and a2.at > u.next_at) loop
        perform security.flag_raise_v1('workflow_run', q.id::text, q.provider_id, 'dispatch', 'workflow_run_overdue', 'due since ' || q.next_at || ' and not advanced',
                                       'hard', 'reconciler', 'auto', jsonb_build_object('rule', rr.rule_key), null, null);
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
                                       'hard', 'reconciler', 'auto', jsonb_build_object('rule', rr.rule_key, 'max_age', q.max_age), null, null);
        insert into pipeline.recovery_actions (rule_key, scope_key, action) select rr.rule_key, q.id::text || ':' || u.stage_seq, 'raise_flag' from pipeline.university_runs u where u.id = q.id;
        v_n := v_n + 1;
      end loop;
    elsif rr.rule_key = 'release_record_mismatch' then
      for q in select x->>'release' release, x->'mismatches' mm from jsonb_array_elements(security.release_verify_v1(null)) x where not (x->>'ok')::boolean loop
        if not exists (select 1 from pipeline.recovery_actions a2 where a2.rule_key = rr.rule_key and a2.scope_key = q.release and a2.at > now() - make_interval(hours => v_reflag)) then
          perform security.flag_raise_v1('release', q.release, null, 'deploy', 'release_record_mismatch', left(q.mm::text, 500), 'hard', 'reconciler', 'auto', jsonb_build_object('rule', rr.rule_key, 'mismatches', q.mm), null, null);
          insert into pipeline.recovery_actions (rule_key, scope_key, action, result) values (rr.rule_key, q.release, 'raise_flag', jsonb_build_object('mismatches', q.mm));
          v_n := v_n + 1;
        end if;
      end loop;
    end if;
    v_out := v_out || jsonb_build_object(rr.rule_key, v_n);
  end loop;
  a := security.workflow_retire_daily_cycle_v1();
  return jsonb_build_object('ok', true, 'actions', v_out, 'daily_cycle', a, 'seconds', round(extract(epoch from clock_timestamp() - t0)::numeric, 1))
         || case when jsonb_array_length(v_def) > 0 then jsonb_build_object('deferred', v_def) else '{}'::jsonb end;
end $function$
;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.reconciler_tick_v1()'::regprocedure) is distinct from 'f1d6fc4f4ef78fe58598a57d9e5a32c3' then
    raise exception 's2229: security.reconciler_tick_v1 is not the body written'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2229.validator_md5', true) then
    raise exception 's2229: the validator qualified set moved'; end if;
  if security.d74_build_key_v1() is distinct from current_setting('s2229.build_key', true) then
    raise exception 's2229: the D74 build key moved'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2229.cron', true) then
    raise exception 's2229: the active jobs moved'; end if;
end $post$;
