-- CF-247 s1714. Isolate an invalid fetch-plan address and resume matching standard runs.
-- Replaces: security.workflow_stage_v1(uuid,text,jsonb).
-- Retires: nothing.
do $pre$ begin
 if md5(pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure)) is distinct from 'ca76de1bde5967eca1eb63f0e34825b7'
  then raise exception 's1714: live stage implementation changed'; end if;
end $pre$;

alter table pipeline.university_fetch_plans add column fetch_refusal text;
comment on column pipeline.university_fetch_plans.fetch_refusal is 'The typed reason an individual plan address was refused before a capture could start. Its source URL remains available to mapping and recovery.';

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
      begin
        v_res := security.ondemand_page_capture_v2(r.provider_id, q.url, 'workflow run ' || p_run || ' fetch', 'claude_session', coalesce(p_config->>'read', 'direct_first'), null);
      exception when invalid_parameter_value then
        declare why text; begin
          why:=case sqlerrm when 'INVALID_INPUT: the address must be one https address' then 'FETCH_URL_NOT_HTTPS_OR_MALFORMED'
             when 'INVALID_INPUT: the address is longer than 1,000 characters' then 'FETCH_URL_TOO_LONG'
             else case when sqlerrm like 'INVALID_INPUT: % is not one of the provider''s hosts (%)' then 'FETCH_URL_OFF_HOST' end end;
          if why is null then raise; end if;
          update pipeline.university_fetch_plans set state='failed',fetch_refusal=why,updated_at=now()
           where id=q.id and provider_id=r.provider_id and state='planned' and crawl_id is null;
          v_n:=v_n+1; v_held:=v_held+1;
          v_why:=jsonb_set(v_why,array[why],to_jsonb(coalesce((v_why->>why)::int,0)+1));
          continue;
        end;
      end;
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

-- Requeue only matching address errors with still-planned inputs at the same active fetch stage.
update pipeline.university_runs u set next_at=now()
where u.next_at is null and u.ended_at is null and not u.sandbox and u.template_key='university.standard'
 and u.report#>>'{held,stage}'='fetch'
 and (u.report#>>'{held,reason}' in ('STAGE_ERROR: INVALID_INPUT: the address must be one https address',
      'STAGE_ERROR: INVALID_INPUT: the address is longer than 1,000 characters')
   or u.report#>>'{held,reason}' like 'STAGE_ERROR: INVALID_INPUT: % is not one of the provider''s hosts (%')
 and exists(select from pipeline.workflow_stages s where (s.template_key,s.version,s.seq)=(u.template_key,u.template_version,u.stage_seq)
   and s.stage_kind='fetch' and s.engine_kind is null and s.is_on)
 and exists(select from pipeline.university_fetch_plans f where f.provider_id=u.provider_id and f.state='planned' and f.crawl_id is null);

insert into pipeline.release_records(release,migration_version,functions)
values('s1714','20261213135500',jsonb_build_object('security.workflow_stage_v1(uuid,text,jsonb)',
 md5(pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure))));
