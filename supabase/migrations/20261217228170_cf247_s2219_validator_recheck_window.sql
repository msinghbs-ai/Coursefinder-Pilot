-- CF-247 s2219 Engine-ValidatorBatchBound: the daily recheck reads only the receipts inside the validator's window (COORD-S1 release 310 §3, with
-- release 307 §2 (d); a fix inside the approved Engine-ValidatorBatchBound, s1951, Platform Admin 14 Dec 2026 12:11, and PR-A A12; mandate §4).
-- Generic D74 check machinery; no catalogue value; no setting value changed.
-- The cause: job validator-recheck (security.pilot_write_validator_tick_v1('recheck')) has failed at its 120 s statement limit on every firing
--   since 24 Dec, at security.pilot_write_validator_run_v1 line 37 (the candidate read). That read takes the latest outcome per receipt from the
--   view pipeline.pilot_write_outcomes_latest_v1, which walks every outcome row (859,807 on 27 Dec; 31.8 s for one read), and it reads it twice.
-- What changes, in security.pilot_write_validator_run_v1 only:
--   - a recheck takes the latest outcome only of the receipts inside validator.lookback_days (read from the setting; the batch's own window on
--     admin_control_events.created_at), one receipt at a time through pilot_write_outcomes_receipt_idx (1.3 s on 27 Dec), and reads it once;
--   - inside that window, which receipts qualify (the s1742 resumed and ordinary conditions), their limits and their order are unchanged;
--   - the candidates are read once into an array before the loop; the loop, the outcomes it writes and the reconciliation are unchanged;
--   - a recover reads the view as before, with the same condition, order and limit.
-- Not changed: the view (kept, not dropped); the validator's qualified set (security.pilot_write_validator_md5_v1: pilot_write_validate_v1 and the
--   rest keep their bodies, so the current qualification still counts); the tick (s2217 body, s2218 setting); the D74 build key. All checked below.
-- No job, schedule, setting value, consumer object, spend or writer is added or changed; the setting's used_by line names its new reader. Nothing
-- dropped or deleted. No temporary objects.
-- Replaces: the candidate read of security.pilot_write_validator_run_v1 (s1742; prosrc md5 d6fece1a2fde7f6951c2d79e1a6ec7c1)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2219-validator-recheck-window-contract.spec.mjs; rolled-back database test supabase/tests/s2219_validator_recheck_window.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function change

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.pilot_write_validator_run_v1(text,integer)'::regprocedure;
  if v is distinct from 'd6fece1a2fde7f6951c2d79e1a6ec7c1' then raise exception 's2219: security.pilot_write_validator_run_v1 is not the s1742 body (%)', v; end if;
  perform set_config('s2219.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2219.build_key', security.d74_build_key_v1(), true);
  perform set_config('s2219.tick', (select md5(prosrc) || array_to_string(proconfig, ',') from pg_proc where oid = 'security.pilot_write_validator_tick_v1(text)'::regprocedure), true);
  perform set_config('s2219.view', md5(pg_get_viewdef('pipeline.pilot_write_outcomes_latest_v1'::regclass, true)), true);
end $guard$;

CREATE OR REPLACE FUNCTION security.pilot_write_validator_run_v1(p_kind text, p_limit integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_run bigint; v_md5 text; v_q bigint; v jsonb := '{}'::jsonb; v_validated int := 0; v_err int := 0; v_out int; v_rcpt int; v_by jsonb; v_ok boolean;
  v_limit int; v_minutes int; r record; w jsonb; v_restored int := 0;
  v_days int := security.pipeline_num_v1('validator.lookback_days', 14)::int; v_ids bigint[];  -- s2219: the recheck's window, and the run's candidates
  v_def int := 0; v_cons_left int := security.pipeline_num_v1('validator.consumer_readbacks_per_run', 40)::int;  -- s1662: the batch's read-back budget
begin
  if p_kind is null or p_kind not in ('batch', 'recheck', 'recover', 'qualify') then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_KIND'); end if;
  -- R1: one run at a time; a second run is refused at once, never queued
  if not pg_try_advisory_xact_lock(hashtext('cf247_s1621_validator_run')) then  -- fixed: the run lock key
    insert into pipeline.pilot_write_validator_runs (kind, state, refused_code, requested_limit, finished_at)
    values (p_kind, 'refused', 'RUN_IN_PROGRESS', p_limit, now()) returning id into v_run;
    return jsonb_build_object('ok', false, 'code', 'RUN_IN_PROGRESS', 'run', v_run);
  end if;
  v_md5 := security.pilot_write_validator_md5_v1();
  -- R5: batch, recheck and recover need a passing qualification of the validator as it is now
  if p_kind <> 'qualify' then
    select q.id into v_q from pipeline.pilot_write_validator_qualifications q
     where q.validator_md5 = v_md5 and q.verdict = 'pass' order by q.id desc limit 1;
    if v_q is null and security.pipeline_num_v1('validator.require_qualification', 1) >= 1 then
      insert into pipeline.pilot_write_validator_runs (kind, state, refused_code, requested_limit, validator_md5, finished_at)
      values (p_kind, 'refused', 'NOT_QUALIFIED', p_limit, v_md5, now()) returning id into v_run;
      return jsonb_build_object('ok', false, 'code', 'NOT_QUALIFIED', 'run', v_run, 'validator_md5', v_md5);
    end if;
  end if;

  insert into pipeline.pilot_write_validator_runs (kind, state, requested_limit, validator_md5, qualification_id)
  values (p_kind, 'running', p_limit, v_md5, v_q) returning id into v_run;
  perform set_config('cf.validator_run', v_run::text, true);  -- R3: outcomes written now carry this run

  if p_kind = 'batch' then
    v := security.pilot_write_validate_batch_v1(p_limit);
    v_validated := coalesce((v->>'validated')::int, 0); v_err := coalesce((v->>'errors')::int, 0);
  elsif p_kind in ('recheck', 'recover') then
    v_limit := least(greatest(coalesce(p_limit, security.pipeline_num_v1(case p_kind when 'recheck' then 'validator.recheck_batch' else 'validator.recover_batch' end, 200)::int), 1),
                     security.pipeline_num_v1('validator.batch_size_max', 2000)::int);
    v_minutes := security.pipeline_num_v1('validator.recheck_minutes', 60)::int;
    -- s2219 (COORD-S1 release 310 §3): the candidates are read once, before the loop. A recheck reads the latest outcome only of the receipts
    -- inside validator.lookback_days (the batch's own window, admin_control_events.created_at), one receipt at a time through
    -- pilot_write_outcomes_receipt_idx, instead of the view pipeline.pilot_write_outcomes_latest_v1, which sorts every outcome row and ran past
    -- the firing's statement limit. Which receipts qualify inside the window, and their order, are unchanged. A recover reads the view as before.
    if p_kind = 'recheck' then
      with win as materialized (
        select e.id from pipeline.admin_control_events e
         where e.created_at >= now() - make_interval(days => v_days)
      ), latest as materialized (
        select w.id receipt_event_id, l.state, l.reason, l.validated_at
          from win w
         cross join lateral (select o.state, o.reason, o.validated_at from pipeline.pilot_write_outcomes o
                              where o.receipt_event_id = w.id order by o.id desc limit 1) l
      ), resumed as materialized (
        select l.receipt_event_id id,l.validated_at
        from latest l
        join pipeline.admin_control_events e on e.id=l.receipt_event_id
        cross join lateral (select case when pg_input_is_valid(e.detail->>'course_id','uuid')
            then (e.detail->>'course_id')::uuid end id) scope
        where l.state='cannot_validate'
          and l.reason in ('consumer_not_showing','refresh_not_acknowledged')
          and l.validated_at<now()-make_interval(mins=>v_minutes)
          and exists(select from pipeline.recovery_actions a
            where a.rule_key='validator_consumer_stale_refresh' and a.action='request_refresh'
              and a.scope_key=scope.id::text and a.at>=e.created_at)
          and exists(select from pipeline.refresh_revisions revision
            where revision.course_id=scope.id and revision.projection_contract='courses' and revision.state='acknowledged'
              and revision.acknowledged_at>l.validated_at)
        order by l.validated_at,l.receipt_event_id
        limit least(v_limit,greatest(v_cons_left,0))
      ), ordinary as (
        select l.receipt_event_id id,l.validated_at
        from latest l
        where (l.state = 'invalid' or (l.state = 'cannot_validate' and l.reason = 'validator_error'))
          and l.validated_at < now() - make_interval(mins => v_minutes)
        order by l.receipt_event_id desc
        limit greatest(v_limit-(select count(*) from resumed),0)
      )
      select coalesce(array_agg(work.id order by work.priority,work.validated_at,work.id desc), '{}'::bigint[]) into v_ids from (
        select ack.id,ack.validated_at,0 priority from resumed ack
        union all
        select o.id,null::timestamptz,1 priority from ordinary o
      ) work;
    else
      select coalesce(array_agg(c.id order by c.id desc), '{}'::bigint[]) into v_ids from (
        select l.receipt_event_id id
        from pipeline.pilot_write_outcomes_latest_v1 l
        where l.state = 'invalid'
          and l.reason in ('evidence_missing', 'evidence_sha256_differs', 'evidence_storage_path_differs', 'source_missing', 'course_differs', 'machine_check_failed')
        order by l.receipt_event_id desc
        limit v_limit
      ) c;
    end if;
    for r in select u.id from unnest(v_ids) with ordinality u(id, n) order by u.n
    loop
      begin
        w := case p_kind when 'recheck' then security.pilot_write_validate_v1(r.id, 0, v_cons_left > 0) else security.pilot_write_recover_v1(r.id) end;
        -- s1662: a deferred answer wrote no outcome: it is deferred, not validated; a read-back spends the budget
        if coalesce((w->>'deferred')::boolean, false) then
          v_def := v_def + 1;
          continue;
        end if;
        if p_kind = 'recheck' and jsonb_typeof(w->'consumer') = 'object' then v_cons_left := v_cons_left - 1; end if;
        v_validated := v_validated + 1;
        if coalesce((w->>'restored')::boolean, false) then v_restored := v_restored + 1; end if;
      exception when others then
        v_err := v_err + 1;
        insert into pipeline.pilot_write_outcomes (receipt_event_id, state, reason, area, action, detail, validator_version)
        select x.id, 'cannot_validate', 'validator_error', x.area, x.action, jsonb_build_object('sqlstate', sqlstate, 'message', left(sqlerrm, 300), 'kind', p_kind), 'pilot-write-validator-v2 (s1620, C58)'
          from pipeline.admin_control_events x where x.id = r.id;
      end;
    end loop;
    v := jsonb_build_object('validated', v_validated, 'deferred', v_def, 'errors', v_err, 'restored', v_restored, 'limit', v_limit);
  else
    v := security.pilot_write_validator_qualify_v1(v_run);
    v_q := (v->>'qualification_id')::bigint;
  end if;
  perform set_config('cf.validator_run', '', true);

  -- R4: reconciliation from the outcome rows
  select count(*), count(distinct o.receipt_event_id) into v_out, v_rcpt from pipeline.pilot_write_outcomes o where o.run_id = v_run;
  select coalesce(jsonb_object_agg(y.state, y.n), '{}'::jsonb) into v_by from (select x.state, count(*) n from pipeline.pilot_write_outcomes x where x.run_id = v_run group by 1) y;
  v_ok := case p_kind when 'batch' then v_out = v_rcpt and v_out = v_validated + v_err
                      when 'recheck' then v_out = v_rcpt and v_out >= v_validated + v_err
                      when 'recover' then v_out >= v_validated + v_err
                      else v_out = 0 end;
  update pipeline.pilot_write_validator_runs
     set state = case when v_ok then 'done' else 'unreconciled' end, validated = v_validated, errors = v_err, outcomes = v_out, receipts = v_rcpt,
         by_state = v_by, reconciled = v_ok, result = v, qualification_id = coalesce(v_q, qualification_id), finished_at = now()
   where id = v_run;
  return jsonb_build_object('ok', true, 'run', v_run, 'kind', p_kind, 'state', case when v_ok then 'done' else 'unreconciled' end, 'reconciled', v_ok,
                            'validated', v_validated, 'errors', v_err, 'outcomes', v_out, 'by_state', v_by, 'result', v);
end $function$;


update pipeline.platform_toolset_settings
   set used_by = used_by || ', security.pilot_write_validator_run_v1 recheck window (s2219)'
 where toolset_key = 'pipeline' and key = 'validator.lookback_days' and used_by not like '%pilot_write_validator_run_v1%';

-- checks: the new read is in place, the settings of the function are kept, and the qualified set, the tick, the view and the D74 build key did not move
do $post$
begin
  if not exists (select 1 from pg_proc p where p.oid = 'security.pilot_write_validator_run_v1(text,integer)'::regprocedure
                    and p.proconfig = array['search_path=""'] and p.prosecdef
                    and p.prosrc like '%with win as materialized%' and p.prosrc like '%pilot_write_outcomes_receipt_idx%'
                    and p.prosrc like '%validator.lookback_days%') then
    raise exception 's2219: the recheck window read is not in place'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2219.validator_md5', true) then
    raise exception 's2219: the validator qualified set moved'; end if;
  if not exists (select 1 from pipeline.pilot_write_validator_qualifications q where q.validator_md5 = security.pilot_write_validator_md5_v1() and q.verdict = 'pass') then
    raise exception 's2219: the current qualification no longer counts'; end if;
  if (select md5(prosrc) || array_to_string(proconfig, ',') from pg_proc where oid = 'security.pilot_write_validator_tick_v1(text)'::regprocedure) is distinct from current_setting('s2219.tick', true) then
    raise exception 's2219: the tick moved'; end if;
  if md5(pg_get_viewdef('pipeline.pilot_write_outcomes_latest_v1'::regclass, true)) is distinct from current_setting('s2219.view', true) then
    raise exception 's2219: the view moved'; end if;
  if security.d74_build_key_v1() is distinct from current_setting('s2219.build_key', true) then
    raise exception 's2219: the D74 build key moved'; end if;
end $post$;
