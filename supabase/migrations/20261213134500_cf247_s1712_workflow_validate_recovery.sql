-- CF-247 s1712. COORD-285 P0: restore C23 read-back dispatch and detect held stage errors.
-- Replaces: security.workflow_stage_v1(uuid,text,jsonb), security.workflow_dispatch_tick_v1().
-- Retires: scalar JSON assignment of the C23 row set.
do $pre$ begin
 if md5(pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure)) is distinct from 'a2995c734a73e2a7e5c10fce0d7d59c2'
 or md5(pg_get_functiondef('security.workflow_dispatch_tick_v1()'::regprocedure)) is distinct from '66de614c3e35c9c6f1b2f40a0b346e17'
 then raise exception 'Workflow predecessor changed; rehearse against the current engine'; end if;
end $pre$;

CREATE OR REPLACE FUNCTION security.workflow_stage_v1(p_run uuid, p_kind text, p_config jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1679 (D61): the engine's stage kinds. Answers {status: done | wait | held, reason, n_in, n_out, n_unchanged, n_held, credits, detail, state}.
declare r pipeline.university_runs%rowtype; a jsonb; v_cycle uuid; v_state text; v_n int := 0; v_out int := 0; v_held int := 0; v_unch int := 0;
        v_cap int; v_credits numeric; q record; v_res jsonb; v_why jsonb := '{}'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into r from pipeline.university_runs where id = p_run;
  if r.id is null then return jsonb_build_object('status', 'held', 'reason', 'UNKNOWN_RUN'); end if;

  if p_kind<>'report' and r.trigger='changed_pages' and exists(select from pipeline.monitor_refresh_runs where run_id=r.id) then
   return security.monitor_scoped_stage_v1(r,p_kind);
  end if;
  if r.template_key = 'module.canary' then
    return security.module_canary_stage_v1(p_run,p_kind);
  end if;
  if p_kind = 'plan' then
    a := security.workflow_recipe_trial_v1(p_run);
    if a->>'status'='stored script read requested' then return jsonb_build_object('status','wait','reason','reading stored template markers'); end if;
    a := security.university_run_plan_gate_v1(p_run);
    if coalesce((a->>'waiting')::boolean, false) then return jsonb_build_object('status', 'wait', 'reason', 'site map running', 'detail', a); end if;
    -- the gate records its own plan step (no_step) and closes a run below the minimum
    if coalesce((a->>'passed')::boolean, false) then
      return jsonb_build_object('status', 'done', 'no_step', true, 'n_in', a->'linked_courses', 'n_out', a->'planned_courses', 'detail', a);
    end if;
    return jsonb_build_object('status', 'held', 'no_step', true, 'reason', 'PLAN_GATE_BELOW', 'detail', a);
  elsif p_kind = 'fetch' then
    -- settle the captures already started
    for q in select f.id, c.state, c.refused, c.pages_stored, p.evidence_id, p.sha256, f.last_sha256 from pipeline.university_fetch_plans f
               join pipeline.ondemand_crawls c on c.id = f.crawl_id
               left join lateral (select x.evidence_id, x.sha256 from pipeline.ondemand_crawl_pages x where x.crawl_id = c.id order by x.stored_at desc limit 1) p on true
              where f.provider_id = r.provider_id and f.state = 'planned' and f.crawl_id is not null and c.state not in ('starting', 'running') loop
      if q.pages_stored > 0 then
        update pipeline.university_fetch_plans set state = case when q.sha256 = q.last_sha256 then 'unchanged' else 'fetched' end, evidence_id = q.evidence_id,
               last_sha256 = q.sha256, last_fetched_at = now(), updated_at = now() where id = q.id;
        if q.sha256 = q.last_sha256 then v_unch := v_unch + 1; else v_out := v_out + 1; end if;
      elsif q.refused like 'HELD:%' or q.refused like 'spend %' then
        update pipeline.university_fetch_plans set crawl_id = null, updated_at = now() where id = q.id;  -- held before reading: planned again
      else
        update pipeline.university_fetch_plans set state = 'failed', updated_at = now() where id = q.id;
        v_held := v_held + 1; v_why := v_why || jsonb_build_object(coalesce(left(q.refused, 60), 'failed'), coalesce((v_why->>coalesce(left(q.refused, 60), 'failed'))::int, 0) + 1);
      end if;
    end loop;
    -- the Tier 2 gate: today's page-capture Firecrawl credits
    select coalesce(sum(c.credits_used), 0) into v_credits from pipeline.ondemand_crawls c
     where c.page_url is not null and c.created_at >= date_trunc('day', now() at time zone 'Australia/Sydney') at time zone 'Australia/Sydney';
    if v_credits >= security.pipeline_num_v1('fetch.daily_firecrawl_credits_max', 1000) then
      return jsonb_build_object('status', 'held', 'reason', 'HELD:BUDGET_GATE', 'credits', v_credits, 'n_out', v_out, 'n_unchanged', v_unch, 'n_held', v_held, 'held_by_reason', v_why);
    end if;
    v_cap := greatest(1, ceil(security.pipeline_num_v1('fetch.batch_per_tick', 10))::int);
    for q in select f.id, f.url from pipeline.university_fetch_plans f
              where f.provider_id = r.provider_id and f.state = 'planned' and f.crawl_id is null order by f.kind, f.id limit v_cap loop
      v_res := security.ondemand_page_capture_v2(r.provider_id, q.url, 'workflow run ' || p_run || ' fetch', 'claude_session', coalesce(p_config->>'read', 'direct_first'), null);
      update pipeline.university_fetch_plans set crawl_id = (v_res->>'crawl_id')::uuid, updated_at = now() where id = q.id;
      v_n := v_n + 1;
      exit when v_res->>'state' = 'refused' and coalesce(v_res->>'refused', '') like 'HELD:%';
    end loop;
    if exists (select 1 from pipeline.university_fetch_plans f where f.provider_id = r.provider_id and f.state = 'planned') then
      return jsonb_build_object('status', 'wait', 'reason', 'captures running or planned', 'n_in', v_n, 'n_out', v_out, 'n_unchanged', v_unch, 'n_held', v_held, 'held_by_reason', v_why);
    end if;
    return jsonb_build_object('status', 'done', 'n_in', v_n, 'n_out', v_out, 'n_unchanged', v_unch, 'n_held', v_held, 'held_by_reason', v_why,
                              'detail', (select jsonb_object_agg(state, n) from (select f.state, count(*) n from pipeline.university_fetch_plans f where f.provider_id = r.provider_id group by 1) s));
  elsif p_kind = 'read' then
    if exists (select 1 from pipeline.mdg_cycles y where r.provider_id = any (y.provider_ids) and y.state not in ('ended')) then
      return jsonb_build_object('status', 'wait', 'reason', 'another controller cycle holds this university');
    end if;
    begin
      a := security.mdg_cycle_start_v1(array[r.provider_id], 'workflow run ' || p_run || ' read (s1679, D61)', 'fields-v1@' || r.build, null);
    exception when others then
      return jsonb_build_object('status', 'held', 'reason', 'READ_START_REFUSED: ' || left(sqlerrm, 200));
    end;
    v_cycle := (a->>'cycle')::uuid;
    update pipeline.mdg_cycles set requested_by = 'workflow:' || p_run where id = v_cycle;
    return jsonb_build_object('status', 'done', 'state', jsonb_build_object('cycle', v_cycle), 'detail', a);
  elsif p_kind in ('admit', 'validate', 'publish') then
    v_cycle := (r.stage_state->>'cycle')::uuid;
    if v_cycle is null then return jsonb_build_object('status', 'held', 'reason', 'NO_CYCLE'); end if;
    select y.state into v_state from pipeline.mdg_cycles y where y.id = v_cycle;
    if p_kind = 'admit' then
      if v_state = 'reading' then a := security.mdg_cycle_admit_v1(v_cycle); return jsonb_build_object('status', 'wait', 'reason', 'admitting', 'detail', a);
      elsif v_state = 'admitted' then a := security.mdg_cycle_step_v1(v_cycle); return jsonb_build_object('status', 'wait', 'reason', 'stepping', 'detail', a);
      elsif v_state = 'ended' then return jsonb_build_object('status', 'done', 'detail', (select y.report from pipeline.mdg_cycles y where y.id = v_cycle));
      else return jsonb_build_object('status', 'wait', 'reason', 'cycle ' || coalesce(v_state, 'missing')); end if;
    elsif p_kind = 'validate' then
      -- mdg_cycle_step_v1 already performed the consumer read-back and persisted its
      -- decision on this cycle. Repeating all consumer lookups can exceed a dispatch tick.
      select y.report->'c23' into a from pipeline.mdg_cycles y where y.id=v_cycle;
      if v_state is distinct from 'ended' or a->'passed' is distinct from 'true'::jsonb then
        return jsonb_build_object('status','held','reason','C23_RECEIPT_NOT_PASSED','detail',
          jsonb_build_object('cycle',v_cycle,'cycle_state',v_state,'c23',a));
      end if;
      a:=jsonb_build_object('cycle',v_cycle,'c23',a);
      return jsonb_build_object('status', 'done', 'detail', a);
    else
      a := security.mdg_cycle_revision_recheck_v1(v_cycle);
      return jsonb_build_object('status', 'done', 'detail', a);
    end if;
  elsif p_kind = 'report' then
    return jsonb_build_object('status', 'done', 'detail', (select jsonb_agg(jsonb_build_object('step', s.step, 'module', s.module, 'n_in', s.n_in, 'n_out', s.n_out, 'n_unchanged', s.n_unchanged,
                                                                                         'n_held', s.n_held, 'held_by_reason', s.held_by_reason, 'credits', s.credits, 'at', s.at) order by s.id)
                                                            from pipeline.university_run_steps s where s.run_id = p_run));
  end if;
  return jsonb_build_object('status', 'held', 'reason', 'STAGE_KIND_NOT_BUILT: ' || p_kind);
end $function$;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values('pipeline','workflow.stage_error_minutes','Stage error alert age','Open a hard flag and a D68 stall roadblock when a workflow is still held after a stage exception.',
'number','10',1,1440,'minutes',3550,'Workflow','security.workflow_stage_error_watch_v1','COORD-285: surface swallowed stage exceptions');

create function security.workflow_stage_error_watch_v1() returns int language plpgsql security definer set search_path='' as $fn$
declare r record; f jsonb; g bigint; ev jsonb; n integer:=0;
begin
 for r in select u.id,u.provider_id,u.stage_seq,u.report->'held' held from pipeline.university_runs u
   where u.template_key is not null and u.ended_at is null and u.state not in ('done','failed','refused') and u.next_at is null
     and left(u.report#>>'{held,reason}',12)='STAGE_ERROR:'
     and case when pg_input_is_valid(u.report#>>'{held,at}','timestamp with time zone')
       then (u.report#>>'{held,at}')::timestamptz end < now()-make_interval(mins=>ceil(security.pipeline_num_v1('workflow.stage_error_minutes',10))::int)
     and not exists(select from pipeline.gap_register q where q.opened_by='workflow-stage-error' and q.source_key=u.id::text||'/'||(u.report#>>'{held,at}'))
   order by u.id limit greatest(1,security.pipeline_num_v1('brain.batch_size',20)::int) for update of u skip locked loop
   ev:=jsonb_build_object('run_id',r.id,'seq',r.stage_seq,'held',r.held);
   f:=security.flag_raise_v1('workflow_run',r.id::text,r.provider_id,r.held->>'stage','workflow_stage_error',r.held->>'reason',
      'hard','reconciler','auto',ev,r.held->>'at',null);
   g:=security.engine_gap_open_v1('unresolved_hold','university',r.provider_id::text,r.provider_id,r.held->>'stage',
      ev||jsonb_build_object('flag_id',f->'id'),'workflow-stage-error',r.id::text||'/'||(r.held->>'at'));
   insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version)
     select g,(f->>'id')::bigint,p.class_key,p.version from pipeline.brain_playbooks p where p.class_key='stall' and p.active
     on conflict(gap_id) do nothing;
   if not exists(select from pipeline.brain_gap_progress b where b.gap_id=g) then raise exception 'No active D68 stall playbook'; end if;
   n:=n+1;
 end loop;
 return n;
end $fn$;
revoke all on function security.workflow_stage_error_watch_v1() from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION security.workflow_dispatch_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1679 (D61): one dispatcher for every open workflow run, inside the tick budget (D62, the s1666 pattern)
declare t0 timestamptz := clock_timestamp(); v_max numeric := security.pipeline_num_v1('workflow.dispatch_tick_seconds_max', 60); r record; v_out jsonb := '[]'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247 workflow dispatch')) then return jsonb_build_object('ok', true, 'skipped', 'another firing is running'); end if;
  perform security.workflow_stage_error_watch_v1();
  for r in select u.id from pipeline.university_runs u
            where u.template_key is not null and u.state not in ('done', 'failed', 'refused') and u.next_at is not null and u.next_at <= now()
              and (u.lease_until is null or u.lease_until < now())
            order by u.next_at, u.id loop
    exit when extract(epoch from clock_timestamp() - t0) >= v_max;
    v_out := v_out || security.workflow_advance_v1(r.id);
  end loop;
  return jsonb_build_object('ok', true, 'advanced', v_out, 'seconds', round(extract(epoch from clock_timestamp() - t0)::numeric, 1));
end $function$;

-- Resume only the signature repaired above, and only on the same ended C23-passed cycle.
-- The existing dispatcher leases the work and executes validate, publish and report normally.
select security.workflow_stage_error_watch_v1();
update pipeline.university_runs u set next_at=now()
where u.next_at is null and u.ended_at is null and not u.sandbox and u.state='admitting'
 and u.report#>>'{held,stage}'='validate' and u.report#>>'{held,reason}'='STAGE_ERROR: invalid input syntax for type json'
 and exists(select from pipeline.workflow_stages w where (w.template_key,w.version,w.seq)=(u.template_key,u.template_version,u.stage_seq)
   and w.is_on and w.stage_kind='validate' and w.engine_kind is null)
 and exists(select from pipeline.mdg_cycles c where c.id::text=u.stage_state->>'cycle' and c.state='ended' and c.report#>'{c23,passed}'='true'::jsonb);

insert into pipeline.release_records(release,migration_version,functions)
select 's1712','20261213134500',jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure))) from unnest(array[
 'security.workflow_stage_v1(uuid,text,jsonb)','security.workflow_stage_error_watch_v1()','security.workflow_dispatch_tick_v1()']) f;
