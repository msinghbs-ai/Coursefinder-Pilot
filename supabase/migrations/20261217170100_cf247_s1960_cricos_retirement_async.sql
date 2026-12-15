-- CF-247 s1960: Engine-CRICOSRetirementTimeout (Platform Admin, 15 Dec 2026 13:33 AEDT, named): register retirement approval runs in the background.
-- The Platform Admin's two approvals of run 93dd62bd (1,041 courses) failed on the 8 s authenticated statement time-out: the synchronous approval
-- ran security.layer1_plan_finish_v1 inside the request (two consumer API snapshots, and 1,041 course updates each recomputing the description
-- index courses_description_norm_md5_idx through security.cdesc_norm_v1). Nothing was retired; the plan stayed held.
-- 1. pipeline.layer1_departure_approvals: one row per approved run: approver, reason, status approved -> processing -> applied | failed, times,
--    attempts, error and the finish result. Audit events record each change.
-- 2. security.admin_layer1_approve_departures_v1 (the button, public.layer1_approve_departures): same authorisation (signed-in Platform Admin,
--    rank 6, reason of 5+ characters), and now: the run must be held, must be the NEWEST plan of its source (an older held plan, such as the
--    17 Nov plan, can never be approved), and no other approval of the source may be approved or processing. It records the approval and returns
--    at once; the plan shows 'approved'. Re-approving after a failure is allowed (the failed attempt is kept in the audit).
-- 2a. The approval records the course set (count and md5 of security.layer1_departure_targets_v1); before applying, the worker refuses
--    (failed, plan back to held) if a newer plan exists for the source or the course set changed (SUPERSEDED, TARGET_CHANGED).
-- 3. security.layer1_departures_worker_v1, run by its own cron job (layer1-departures-worker, each minute, catalogued): an approved run is
--    marked processing (visible on the screen) on one tick and executed on the next: the UNCHANGED security.layer1_plan_finish_v1(run, true,
--    approver) inside one subtransaction (all or nothing; before/after consumer snapshots, retirements, registrations, provider departures,
--    search refresh), then applied with its result, or failed with the error and the plan back to held. One run at a time (row lock, skip locked).
--    The job's session time-out is the setting layer1.departures_apply_timeout_ms (that job only); no global, role or database time-out changes.
-- 4. security.sync_priority_enqueue_v1 (statement trigger on catalogue.courses): the old/new comparison groups the rows by id in place of a join.
--    Measured live (rolled back): the retirement's verification update of 22,114 courses ran past 4 minutes in this trigger, on a join plan made
--    for the earlier small statements of the same routine; every other step took under 6 s. Same rows enqueued; other branches unchanged.
-- Worker justification (PC-V74-20261215-06, Platform Admin 15:06 AEDT: "existing dispatcher or a justified registered worker within the cron cap"):
--    the rollup dispatchers (rollup-scheduler, rollup-scheduler-b) run every due target inside one tick, and group B's longest tick in the last
--    day already reached its 120 s statement limit. A retirement takes about 55 s (measured, rolled back) and must run all or nothing under its
--    own limit, so inside a shared tick it would delay every other target and could exhaust the tick. One dedicated job: active cron jobs 22 -> 23
--    (cap 140). Its limit is layer1.departures_apply_timeout_ms, set transaction-local by the job only. It does nothing on an idle tick.
--    Rollback (paste PASTE-S1960-CRICOS-RETIREMENT-ROLLBACK.sql in the admin repository): switch the job off and restore the reviewed synchronous
--    approval body; the approvals table and audit stay as history.
-- No course is retired by this migration. No catalogue value, consumer object or spend changes. The 17 Nov plan is untouched.
-- Replaces: security.admin_layer1_approve_departures_v1 (synchronous finish inside the request); the catalogue.courses join in security.sync_priority_enqueue_v1
-- Retires: synchronous retirement inside the authenticated approval request
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $guard$
declare v text;
begin
  select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc where oid = 'security.admin_layer1_approve_departures_v1(uuid,text)'::regprocedure;
  if v is distinct from 'b60ee0763bfcb1e2263ae3176334d4db' then raise exception 's1960: security.admin_layer1_approve_departures_v1 is not the reviewed synchronous body (%)', v; end if;
  select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc where oid = 'security.layer1_plan_finish_v1(uuid,boolean,uuid)'::regprocedure;
  if v is distinct from '1ef1c4afec46d8f1d9c1954b379b7742' then raise exception 's1960: security.layer1_plan_finish_v1 is not the reviewed body (%)', v; end if;
  select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc where oid = 'security.sync_priority_enqueue_v1()'::regprocedure;
  if v is distinct from '1108a434712fb0fce113af89ccc5962a' then raise exception 's1960: security.sync_priority_enqueue_v1 is not the reviewed body (%)', v; end if;
end $guard$;

create or replace function security.sync_priority_enqueue_v1()
 returns trigger language plpgsql security definer set search_path to ''
as $function$
-- s1625: statement-level, append-only; never fails the write that fired it
-- s1960: the catalogue.courses comparison groups the old and new rows by id (one hash or sort pass) in place of a join whose cached plan could loop over every
--        pair: a 22,114-row verification update ran for over 4 minutes on a plan made for a small statement. Same rows are enqueued.
begin
  begin
    if tg_table_schema = 'pipeline' and tg_table_name = 'admin_control_events' then
      insert into pipeline.sync_priority_events (course_id, lane, reason)
      select distinct (n.detail->>'course_id')::uuid, 0, left('receipt:' || coalesce(n.action, ''), 120)
        from new_rows n
       where (n.detail->>'contract' = 'pilot_write_v1' or n.action = 'pilot_write_v1') and n.detail->>'course_id' ~ '^[0-9a-f-]{36}$';
    elsif tg_table_schema = 'catalogue' and tg_table_name = 'courses' then
      insert into pipeline.sync_priority_events (course_id, lane, reason)
      select u.id, 1, 'catalogue'
        from (select n.id, md5((to_jsonb(n) - 'updated_at' - 'last_verified_at')::text) h from new_rows n
              union all
              select o.id, md5((to_jsonb(o) - 'updated_at' - 'last_verified_at')::text) h from old_rows o) u
       group by u.id
      having count(*) = 2 and min(u.h) <> max(u.h);
    elsif tg_table_schema = 'search' and tg_table_name = 'course_documents' and tg_op = 'INSERT' then
      insert into pipeline.sync_priority_events (course_id, lane, reason) select n.course_id, 1, 'projection_added' from new_rows n where n.course_id is not null;
    elsif tg_table_schema = 'search' and tg_table_name = 'course_documents' and tg_op = 'UPDATE' then
      insert into pipeline.sync_priority_events (course_id, lane, reason)
      select n.course_id, 1, 'projection_changed'
        from new_rows n join old_rows o on o.course_id = n.course_id
       where (to_jsonb(n) - 'updated_at' - 'generated_at' - 'source_updated_at' - 'catalogue_generation' - 'search_tsv')
             is distinct from (to_jsonb(o) - 'updated_at' - 'generated_at' - 'source_updated_at' - 'catalogue_generation' - 'search_tsv');
    elsif tg_table_schema = 'search' and tg_table_name = 'course_documents' and tg_op = 'DELETE' then
      insert into pipeline.sync_priority_events (course_id, lane, reason) select o.course_id, 1, 'projection_removed' from old_rows o where o.course_id is not null;
    end if;
  exception when others then
    raise warning 's1625 sync priority enqueue skipped (%): %', tg_table_name, sqlerrm;
  end;
  return null;
end $function$;


create table pipeline.layer1_departure_approvals (
  run_id uuid primary key references pipeline.layer1_run_plans(run_id),
  source_id uuid not null,
  approved_by uuid not null,
  reason text not null,
  approved_at timestamptz not null default now(),
  status text not null check (status in ('approved', 'processing', 'applied', 'failed')),
  started_at timestamptz,
  finished_at timestamptz,
  attempts integer not null default 0,
  last_error text,
  result jsonb,
  target_count integer not null,
  target_md5 text not null,
  updated_at timestamptz not null default now()
);
comment on table pipeline.layer1_departure_approvals is 'CF-247 s1960 Engine-CRICOSRetirementTimeout: Platform Admin approvals of held register departures, executed in the background by security.layer1_departures_worker_v1 (approved -> processing -> applied | failed).';
create unique index layer1_departure_approvals_one_open_per_source on pipeline.layer1_departure_approvals (source_id) where status in ('approved', 'processing');
alter table pipeline.layer1_departure_approvals enable row level security;
revoke all on pipeline.layer1_departure_approvals from anon, authenticated;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
 ('pipeline', 'layer1.departures_apply_timeout_ms', 'Layer 1: time allowed to apply an approved retirement', 'Statement time-out of the layer1-departures-worker job session only, for one approved register retirement (consumer snapshots and the course updates). No other job, role or request is affected.',
  'number', to_jsonb(600000), 60000, 1800000, 'milliseconds', 4100, 'Layer 1', 'cron layer1-departures-worker, security.layer1_departures_worker_v1 (s1960)', 'CF-247 s1960 Engine-CRICOSRetirementTimeout (Platform Admin, 15 Dec 2026 13:33)');

create or replace function security.layer1_departure_targets_v1(p_run_id uuid)
 returns uuid[] language sql stable security definer set search_path to ''
as $function$
  -- the courses security.layer1_plan_finish_v1 retires for this plan (same rule: active courses of the source's country whose register code departed)
  select coalesce(array_agg(distinct c.id order by c.id), '{}'::uuid[])
    from pipeline.layer1_run_plans p join pipeline.sources s on s.id = p.source_id
    join catalogue.course_registrations cr on lower(cr.scheme) = 'cricos' and upper(cr.registration_code) = any (select upper(k) from unnest(p.departed_keys) k)
    join catalogue.courses c on c.id = cr.course_id and c.lifecycle_status = 'active'
    join catalogue.providers pv on pv.id = c.provider_id and pv.country_id = s.country_id
   where p.run_id = p_run_id
$function$;
comment on function security.layer1_departure_targets_v1(uuid) is 'CF-247 s1960: the course set a held register departure would retire; recorded at approval and re-checked before the background apply.';
revoke all on function security.layer1_departure_targets_v1(uuid) from public, anon, authenticated;

create or replace function security.admin_layer1_approve_departures_v1(p_run_id uuid, p_reason text)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare v_rank int; p pipeline.layer1_run_plans; v_newer uuid; v_open uuid; v_result jsonb; v_now timestamptz := now(); v_ids uuid[];
begin
  if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
  select security.current_role_rank() into v_rank; if coalesce(v_rank,0)<6 then raise exception 'platform_admin role required' using errcode='42501'; end if;
  if length(trim(coalesce(p_reason,'')))<5 then raise exception 'reason required' using errcode='22023'; end if;
  select * into p from pipeline.layer1_run_plans where run_id=p_run_id for update;
  if not found or p.departures_status <> 'held' then raise exception 'no held departures for this run' using errcode='55000'; end if;
  -- s1960: only the newest plan of the source can be approved (an older held plan is superseded, never applied)
  select r.run_id into v_newer from pipeline.layer1_run_plans r where r.source_id=p.source_id and r.created_at>p.created_at order by r.created_at desc limit 1;
  if v_newer is not null then raise exception 'a newer plan (%) exists for this source; an older held plan is never approved', v_newer using errcode='55000'; end if;
  select a.run_id into v_open from pipeline.layer1_departure_approvals a where a.source_id=p.source_id and a.status in ('approved','processing');
  if v_open is not null then raise exception 'an approval for this source is already %', (select status from pipeline.layer1_departure_approvals where run_id=v_open) using errcode='55000'; end if;
  v_ids := security.layer1_departure_targets_v1(p_run_id);
  insert into pipeline.layer1_departure_approvals(run_id, source_id, approved_by, reason, approved_at, status, target_count, target_md5, updated_at)
  values (p_run_id, p.source_id, auth.uid(), left(trim(p_reason),300), v_now, 'approved', cardinality(v_ids), md5(array_to_string(v_ids, ',')), v_now)
  on conflict (run_id) do update set approved_by=excluded.approved_by, reason=excluded.reason, approved_at=excluded.approved_at, status='approved',
                                     started_at=null, finished_at=null, last_error=null, target_count=excluded.target_count, target_md5=excluded.target_md5, updated_at=excluded.updated_at
    where pipeline.layer1_departure_approvals.status='failed';
  if not found then raise exception 'this run already has an approval that is not failed' using errcode='55000'; end if;
  update pipeline.layer1_run_plans set departures_status='approved' where run_id=p_run_id;
  v_result := coalesce(p.departures_result,'{}'::jsonb) || jsonb_build_object('status','approved','approved_by',auth.uid(),'approved_at',v_now,'reason',left(trim(p_reason),300),'approved_count',cardinality(v_ids));
  update pipeline.layer1_run_queue set result=coalesce(result,'{}'::jsonb)||jsonb_build_object('departures',v_result),updated_at=now() where id=p_run_id;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('layer1', 'layer1_departures_approved', p_run_id::text, jsonb_build_object('run_id',p_run_id,'source_id',p.source_id,'to_retire',p.departures_result->'to_retire','reason',left(trim(p_reason),300)), auth.uid());
  return v_result;
end $function$;

create or replace function security.layer1_departures_worker_v1()
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare a pipeline.layer1_departure_approvals; v_res jsonb; v_t0 timestamptz := clock_timestamp(); v_err text; v_state text; v_ids uuid[];
begin
  -- execute an approval claimed (processing) on an earlier tick
  select * into a from pipeline.layer1_departure_approvals where status='processing' and started_at < date_trunc('minute', now()) order by approved_at limit 1 for update skip locked;
  if found then
    begin
      -- the approved plan must still be the newest of its source, and its course set unchanged since approval
      if exists (select 1 from pipeline.layer1_run_plans p join pipeline.layer1_run_plans r on r.source_id = p.source_id and r.created_at > p.created_at where p.run_id = a.run_id) then
        raise exception 'SUPERSEDED: a newer plan exists for this source; nothing retired';
      end if;
      v_ids := security.layer1_departure_targets_v1(a.run_id);
      if md5(array_to_string(v_ids, ',')) is distinct from a.target_md5 then
        raise exception 'TARGET_CHANGED: % courses now, % approved; nothing retired', cardinality(v_ids), a.target_count;
      end if;
      v_res := security.layer1_plan_finish_v1(a.run_id, true, a.approved_by);
      if coalesce(v_res->>'status','') <> 'applied' then raise exception 'finish returned %', coalesce(v_res->>'status','nothing'); end if;
      update pipeline.layer1_departure_approvals set status='applied', finished_at=clock_timestamp(), result=v_res, last_error=null, updated_at=now() where run_id=a.run_id;
      update pipeline.layer1_run_queue set result=coalesce(result,'{}'::jsonb)||jsonb_build_object('departures',v_res||jsonb_build_object('reason',a.reason,'approved_at',a.approved_at,'finished_at',clock_timestamp())),updated_at=now() where id=a.run_id;
      insert into pipeline.admin_control_events(area, action, target, detail, actor)
      values ('layer1','layer1_departures_applied',a.run_id::text, v_res||jsonb_build_object('ms',(extract(epoch from clock_timestamp()-v_t0)*1000)::int), a.approved_by);
      return jsonb_build_object('run_id',a.run_id,'status','applied','result',v_res,'ms',(extract(epoch from clock_timestamp()-v_t0)*1000)::int);
    exception when others or query_canceled then
      get stacked diagnostics v_err = message_text, v_state = returned_sqlstate;
    end;
    -- the subtransaction rolled back every retirement; record the failure and put the plan back to held
    update pipeline.layer1_departure_approvals set status='failed', finished_at=clock_timestamp(), last_error=left(v_state||': '||v_err,500), updated_at=now() where run_id=a.run_id;
    update pipeline.layer1_run_plans set departures_status='held' where run_id=a.run_id and departures_status in ('approved','processing');
    update pipeline.layer1_run_queue set result=coalesce(result,'{}'::jsonb)||jsonb_build_object('departures',
      coalesce((select departures_result from pipeline.layer1_run_plans where run_id=a.run_id),'{}'::jsonb)||jsonb_build_object('status','failed','error',left(v_state||': '||v_err,300),'failed_at',clock_timestamp())),updated_at=now() where id=a.run_id;
    insert into pipeline.admin_control_events(area, action, target, detail, actor)
    values ('layer1','layer1_departures_failed',a.run_id::text, jsonb_build_object('error',left(v_state||': '||v_err,500),'attempt',a.attempts), a.approved_by);
    return jsonb_build_object('run_id',a.run_id,'status','failed','error',left(v_err,300));
  end if;
  -- claim a newly approved run: show processing now, execute on the next tick
  select * into a from pipeline.layer1_departure_approvals where status='approved' order by approved_at limit 1 for update skip locked;
  if found then
    update pipeline.layer1_departure_approvals set status='processing', started_at=now(), attempts=attempts+1, updated_at=now() where run_id=a.run_id;
    update pipeline.layer1_run_plans set departures_status='processing' where run_id=a.run_id and departures_status='approved';
    update pipeline.layer1_run_queue set result=coalesce(result,'{}'::jsonb)||jsonb_build_object('departures',
      coalesce(result->'departures','{}'::jsonb)||jsonb_build_object('status','processing','started_at',now())),updated_at=now() where id=a.run_id;
    return jsonb_build_object('run_id',a.run_id,'status','processing');
  end if;
  return jsonb_build_object('status','idle');
end $function$;
comment on function security.layer1_departures_worker_v1() is
  'CF-247 s1960 Engine-CRICOSRetirementTimeout: runs Platform Admin-approved register retirements in the background (cron layer1-departures-worker): claim (processing) on one tick, execute security.layer1_plan_finish_v1 all-or-nothing on the next, record applied or failed.';
revoke all on function security.layer1_departures_worker_v1() from public, anon, authenticated;

-- the finish must accept the new intermediate states (it already proceeds when forced; applied stays idempotent)
do $chk$
begin
  if position('if p.departures_status=''applied'' then return p.departures_result; end if;' in (select prosrc from pg_proc where oid='security.layer1_plan_finish_v1(uuid,boolean,uuid)'::regprocedure)) = 0 then
    raise exception 's1960: security.layer1_plan_finish_v1 is not the reviewed body (idempotent applied return missing)';
  end if;
end $chk$;

insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('layer1-departures-worker', 'Layer 1 register', 46, 'Apply approved register retirements',
  'Each minute: a register retirement the Platform Admin approved (Layer 1 Register, Approve retirement) is marked processing, then applied all-or-nothing on the next minute, or recorded as failed with the plan back to held. Its session time-out is layer1.departures_apply_timeout_ms.', 6, false, null);
select cron.schedule('layer1-departures-worker', '* * * * *',
  $cmd$select set_config('statement_timeout', security.pipeline_num_v1('layer1.departures_apply_timeout_ms', 600000)::bigint::text, true); select security.layer1_departures_worker_v1();$cmd$);

do $rb$
begin
  if not exists (select 1 from cron.job where jobname='layer1-departures-worker' and active) then raise exception 's1960: worker job not scheduled'; end if;
  if position('layer1_plan_finish_v1' in (select prosrc from pg_proc where oid='security.admin_layer1_approve_departures_v1(uuid,text)'::regprocedure)) > 0 then
    raise exception 's1960: the approval still runs the finish inside the request';
  end if;
end $rb$;
