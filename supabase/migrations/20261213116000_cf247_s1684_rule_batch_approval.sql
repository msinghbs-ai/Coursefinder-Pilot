-- CF-247 s1684 (E3, PA-013, PA-015, COORD-237): review distinct, evidenced fixes in a batch.
-- A signed Platform Admin supplies the exact configuration and reason. Receipt text is evidence only.
-- Replaces: nothing.
-- Retires: nothing.
do $pre$
begin
  if to_regclass('pipeline.lesson_rule_proposals') is null then raise exception 's1684 requires the s1682 proposal view'; end if;
end $pre$;
create table pipeline.lesson_rule_decisions (
  id bigint generated always as identity primary key,
  candidate_key jsonb not null,
  candidate_digest text not null unique,
  evidence jsonb not null,
  job_id uuid not null references pipeline.admin_jobs(id),
  decision text not null default 'pending' check (decision in ('pending','approved','rejected')),
  configuration jsonb,
  result jsonb,
  actor uuid,
  reason text,
  decided_at timestamptz
);
comment on table pipeline.lesson_rule_decisions is 'CF-247 s1684: candidate identity and the frozen evidence put to a Platform Admin, with the exact approved configuration and versioned audit result.';
revoke all on pipeline.lesson_rule_decisions from public, anon, authenticated, service_role;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values ('pipeline','rules.review_batch_max','Fixes per rule approval batch','Maximum distinct methods in one Platform Admin review.',
  'number','20',1,200,'methods',3531,'Job sizes','security.lesson_rule_batch_tick_v1','D62 E3 batch review');

insert into pipeline.admin_job_kinds(kind,label,what,can_pause,added_in) values
  ('lesson_rule_approval','Approve repeated fixes','Platform Admin review of evidenced fixes and their proposed configuration.', false,'s1684');

create or replace function security.lesson_rule_batch_tick_v1()
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare
  job uuid;
  candidate record;
  proposal jsonb;
  identity_key jsonb;
  count_added int := 0;
begin
  if not pg_try_advisory_xact_lock(hashtext('s1684 lesson review batch')) then return jsonb_build_object('busy', true); end if;
  for candidate in select v.* from pipeline.lesson_rule_proposals v where not exists (
      select from pipeline.lesson_rule_decisions d where d.candidate_digest = encode(sha256(convert_to(
        (to_jsonb(v) - array['resolved_holds','hold_events','fix_events'])::text,'UTF8')),'hex'))
    order by provider_id, area, reason_code, method limit ceil(security.pipeline_num_v1('rules.review_batch_max',20))::int loop
    proposal := to_jsonb(candidate);
    identity_key := proposal - array['resolved_holds','hold_events','fix_events'];
    if job is null then
      insert into pipeline.admin_jobs(kind,lane,state,title,requested_by,reason)
      values ('lesson_rule_approval','lessons','paused','Review repeated fixes',security.system_actor_id(),'D62 threshold met. Waiting for a Platform Admin decision.')
      returning id into job;
    end if;
    insert into pipeline.lesson_rule_decisions(candidate_key,candidate_digest,evidence,job_id)
    values (identity_key,encode(sha256(convert_to(identity_key::text,'UTF8')),'hex'),jsonb_build_object('resolved_holds',candidate.resolved_holds,'hold_events',candidate.hold_events,'fix_events',candidate.fix_events),job);
    count_added := count_added + 1;
  end loop;
  if job is not null then
    update pipeline.admin_jobs set args=jsonb_build_object('candidates',count_added) where id=job;
  end if;
  return jsonb_build_object('job',job,'candidates',count_added);
end $function$;
revoke all on function security.lesson_rule_batch_tick_v1() from public, anon, authenticated, service_role;
insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values ('lesson-rule-review',null,'select security.lesson_rule_batch_tick_v1()',md5('select security.lesson_rule_batch_tick_v1()'),
        '47 * * * *','A',4,true,'live',30000,interval '3 hours','Collect distinct resolved holds for human review after lessons-hold.');
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values ('lesson-rule-review','Platform upkeep',21,'Review repeated fixes','Collects evidenced fixes above rules.promote_after for Platform Admin batch approval.',6,true,null);

-- Return candidate evidence to the decision maker through the existing task detail.
create or replace function public.admin_lesson_rule_batch_v1(p_job uuid, p_decisions jsonb default null, p_reason text default null)
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare
  job pipeline.admin_jobs%rowtype;
  item pipeline.lesson_rule_decisions%rowtype;
  choice jsonb;
  spec jsonb;
  applied jsonb;
  subject uuid;
  version_number int;
  active_number int;
  live_value jsonb;
  rr pipeline.recovery_rules%rowtype;
  remaining int;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(),0) < 6 then
    raise exception 'Platform Admin required' using errcode='42501';
  end if;
  select * into job from pipeline.admin_jobs where id=p_job and kind='lesson_rule_approval' for update;
  if not found then raise exception 'INVALID_INPUT: unknown approval batch'; end if;
  if p_decisions is null then
    return jsonb_build_object(
      'items', coalesce((select jsonb_agg(to_jsonb(d) || jsonb_build_object('provider',p.display_name,'receipts',(
          select jsonb_agg(jsonb_build_object('id',e.id,'action',e.action,'evidence',e.detail->'evidence',
            'before',e.detail->'before','after',e.detail->'after') order by e.id)
          from jsonb_array_elements_text(d.evidence->'fix_events') fix(id)
          join pipeline.admin_control_events e on e.id=fix.id::bigint)) order by d.id)
        from pipeline.lesson_rule_decisions d join catalogue.providers p on p.id=(d.candidate_key->>'provider_id')::uuid
        where d.job_id=p_job),'[]'),
      'settings', coalesce((select jsonb_agg(jsonb_build_object('toolset',s.toolset_key,'key',s.key,'label',s.label,
        'kind',s.kind,'value',s.value,'min',s.min_value,'max',s.max_value,'unit',s.unit) order by s.toolset_key,s.key)
        from pipeline.platform_toolset_settings s where security.settings_hub_group_v1(s.toolset_key,s.section) is distinct from 'Consumer APIs'),'[]'),
      'recovery', coalesce((select jsonb_agg(jsonb_build_object('key',r.rule_key,'action',r.action_kind,'enabled',r.is_on,
        'updated_at',r.updated_at) order by r.rule_key) from pipeline.recovery_rules r),'[]'),
      'versions', coalesce((select jsonb_agg(jsonb_build_object('provider',v.provider_id,'version',v.version,'state',v.state)
        order by v.provider_id,v.version desc) from pipeline.uni_adapter_mapping_versions v where exists
        (select from pipeline.lesson_rule_decisions d where d.job_id=p_job and d.candidate_key->>'provider_id'=v.provider_id::text)),'[]'),
      'modules', coalesce((select jsonb_agg(jsonb_build_object('module',m.module,'label',m.label) order by m.module)
        from pipeline.module_registry m where m.state='active'),'[]'),
      'active', coalesce((select jsonb_agg(to_jsonb(a)) from pipeline.mapping_module_state a where exists
        (select from pipeline.lesson_rule_decisions d where d.job_id=p_job and d.candidate_key->>'provider_id'=a.provider_id::text)),'[]'));
  end if;
  if jsonb_typeof(p_decisions) <> 'array' or jsonb_array_length(p_decisions)=0 or length(btrim(coalesce(p_reason,'')))<4 then
    raise exception 'INVALID_INPUT: select candidates and give a reason';
  end if;
  for choice in select value from jsonb_array_elements(p_decisions) order by (value->>'id')::bigint loop
    select * into item from pipeline.lesson_rule_decisions where job_id=p_job and id=(choice->>'id')::bigint for update;
    if not found or coalesce(choice->>'decision','') not in ('approved','rejected') then raise exception 'INVALID_INPUT: candidate or decision'; end if;
    spec := choice->'configuration';
    if item.decision <> 'pending' then
      if item.decision = choice->>'decision' and item.configuration is not distinct from spec and item.reason=btrim(p_reason) then continue; end if;
      raise exception 'INVALID_INPUT: candidate has already been decided';
    end if;
    if job.state <> 'paused' then raise exception 'INVALID_INPUT: batch is no longer awaiting approval'; end if;
    applied := null;
    if choice->>'decision' = 'approved' then
      -- The operator selects the target. Recheck the evidence threshold at approval.
      if not exists (select from pipeline.lesson_rule_proposals v
        where to_jsonb(v) - array['resolved_holds','hold_events','fix_events'] = item.candidate_key
          and v.hold_events @> array(select jsonb_array_elements_text(item.evidence->'hold_events')::bigint)) then
        raise exception 'INVALID_INPUT: candidate no longer qualifies';
      end if;
      subject := (item.candidate_key->>'provider_id')::uuid;
      case spec->>'kind'
        when 'mapping' then
          -- Stage a new spec, or activate the selected, already-qualified version through D56.
          if spec ? 'mapping' then
            perform pg_advisory_xact_lock(hashtext('uni_mapping:' || subject::text));
            select coalesce(max(version),0) into version_number from pipeline.uni_adapter_mapping_versions where provider_id=subject;
            if version_number is distinct from (spec->>'expected_latest')::int then raise exception 'INVALID_INPUT: mapping versions changed'; end if;
            if (security.uni_adapter_mapping_check_v1(spec->'mapping')->>'ok')::boolean is not true then raise exception 'INVALID_INPUT: mapping failed its checks'; end if;
            applied := security.uni_adapter_mapping_save_v1(subject,spec->'mapping','draft','{}',p_reason,'lesson-rule:'||item.id);
          else
            select active_version into active_number from pipeline.mapping_module_state where provider_id=subject and module=spec->>'module' for update;
            if not (spec ? 'expected_active') or active_number is distinct from (spec->>'expected_active')::int then raise exception 'INVALID_INPUT: active mapping changed'; end if;
            applied := security.mapping_module_activate_service_v1(subject,spec->>'module',(spec->>'version')::int,p_reason);
            if (applied->>'activated')::boolean is not true then raise exception 'INVALID_INPUT: D56 refused activation: %',applied->>'refused'; end if;
          end if;
        when 'setting' then
          select value into live_value from pipeline.platform_toolset_settings where toolset_key=spec->>'toolset' and key=spec->>'key' for update;
          if not found or not (spec ? 'value') or spec->'value' = 'null'::jsonb or live_value is distinct from spec->'expected' then raise exception 'INVALID_INPUT: unknown or changed setting'; end if;
          applied := public.admin_toolsets_write('setting',jsonb_build_object('toolset',spec->>'toolset','key',spec->>'key','value',spec->'value','reason',p_reason));
          if (applied->>'ok')::boolean is not true then raise exception 'INVALID_INPUT: setting change refused'; end if;
        when 'recovery_rule' then
          -- E2 dispatches by rule_key. Configure the existing, executable recovery row with its fixed action.
          select * into rr from pipeline.recovery_rules where rule_key=spec->>'rule_key' for update;
          if not found or rr.updated_at is distinct from (spec->>'expected_updated_at')::timestamptz
            or rr.action_kind is distinct from spec->>'action_kind' or jsonb_typeof(spec->'enabled') is distinct from 'boolean' then
            raise exception 'INVALID_INPUT: unknown or changed recovery action';
          end if;
          update pipeline.recovery_rules set is_on=(spec->>'enabled')::boolean, reason=p_reason,updated_at=now() where rule_key=rr.rule_key;
          applied := jsonb_build_object('key',rr.rule_key,'action_kind',rr.action_kind,'was_enabled',rr.is_on,'enabled',spec->'enabled');
        else raise exception 'INVALID_INPUT: unsupported rule configuration';
      end case;
    elsif spec is not null then raise exception 'INVALID_INPUT: rejection takes no configuration';
    end if;
    update pipeline.lesson_rule_decisions set decision=choice->>'decision',configuration=spec,result=applied,
      actor=auth.uid(),reason=btrim(p_reason),decided_at=now() where id=item.id;
    insert into pipeline.admin_job_events(job_id,note,detail) values(p_job,'Rule candidate '||(choice->>'decision'),jsonb_build_object('candidate',item.id,'actor',auth.uid(),'reason',p_reason));
  end loop;
  select count(*) into remaining from pipeline.lesson_rule_decisions where job_id=p_job and decision='pending';
  if remaining=0 then
    update pipeline.admin_jobs set state='done',finished_at=coalesce(finished_at,now()),updated_at=now() where id=p_job and state='paused';
  end if;
  return jsonb_build_object('job',p_job,'remaining',remaining);
end $function$;
revoke all on function public.admin_lesson_rule_batch_v1(uuid,jsonb,text) from public, anon, service_role;
grant execute on function public.admin_lesson_rule_batch_v1(uuid,jsonb,text) to authenticated;
-- An approval task waits for a decision. Generic resume/cancel must not enqueue it in the worker dispatcher.
create function security.lesson_rule_job_state_v1() returns trigger
language plpgsql set search_path to '' as $function$
begin
  if new.state <> 'done' or exists (
    select from pipeline.lesson_rule_decisions d where d.job_id=old.id and d.decision='pending'
  ) then raise exception 'INVALID_INPUT: decide the pending rule candidates in Task manager'; end if;
  return new;
end $function$;
revoke all on function security.lesson_rule_job_state_v1() from public,anon,authenticated,service_role;
create trigger lesson_rule_job_state before update of state on pipeline.admin_jobs
  for each row when (old.kind='lesson_rule_approval' and old.state is distinct from new.state)
  execute function security.lesson_rule_job_state_v1();

insert into pipeline.release_records(release,migration_version,functions)
values ('s1684','20261213116000',jsonb_build_object(
  'security.lesson_rule_job_state_v1()',md5(pg_get_functiondef('security.lesson_rule_job_state_v1()'::regprocedure)),
  'security.lesson_rule_batch_tick_v1()',md5(pg_get_functiondef('security.lesson_rule_batch_tick_v1()'::regprocedure)),
  'public.admin_lesson_rule_batch_v1(uuid,jsonb,text)',md5(pg_get_functiondef('public.admin_lesson_rule_batch_v1(uuid,jsonb,text)'::regprocedure))));
