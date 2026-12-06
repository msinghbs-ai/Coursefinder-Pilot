-- CF-247 s1697, D68 and COORD-291. Module detectors and signed Autonomy controls.
-- Replaces: security.brain_tick_v1(), public.admin_brain_overview_v1(), public.admin_brain_exceptions_v1(),
-- public.admin_lesson_rule_batch_v1(uuid,jsonb,text).
-- Retires: nothing.

create function security.brain_d63_adopted_v1(p_gap bigint) returns boolean
language sql stable security definer set search_path='' as $fn$
  select exists (
    select from pipeline.gap_register g
    join pipeline.engine_pilots e on e.gap_id=g.id and e.provider_id=g.provider_id
    where g.id=p_gap and g.gap_kind='bound_link_outside_url_pattern' and g.state='adopted'
      and e.qualified_version is not null and e.adoption->'activated'='true'::jsonb
  )
$fn$;
revoke all on function security.brain_d63_adopted_v1(bigint) from public,anon,authenticated,service_role;

insert into pipeline.brain_roadblock_classes(class_key,label,detector,scope_kind,escalation)
values ('plan_gate_failure','Plan gate rejected bound coverage','existing D63 plan-gate gap','module','exhausted');
insert into pipeline.brain_action_routes(action_kind,toolset_key,target,execution_mode,required_gate)
values ('observe_plan_gate','pipeline','security.brain_d63_adopted_v1(bigint)'::regprocedure,'observation',
  'Read the existing D63 qualified adoption for this exact plan-gate gap.');
insert into pipeline.brain_playbooks(class_key,version,active) values ('plan_gate_failure',1,false);
insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,success_test,max_attempts,enabled)
values ('plan_gate_failure',1,1,'observe_plan_gate','pipeline',0,'d63_qualified_adoption_receipt',1,false);

-- COORD-283. The small-provider stream uses the existing missing-website class.
-- Each additional draft keeps its proof and paid dispatch gates visible.
insert into pipeline.brain_roadblock_classes(class_key,label,detector,scope_kind,escalation) values
  ('fee_list_missing','Official fee list missing','scoped provider fee-source search receipt','provider','exhausted'),
  ('pdf_layout_unproven','PDF fee layout unproven','exact layout and code-column proof missing','provider','exhausted'),
  ('policy_level_unspecified','Policy level unspecified','official page with no stated scope','module','exhausted');

insert into pipeline.brain_action_routes(action_kind,toolset_key,target,execution_mode,required_gate) values
  ('registry_website_lookup','pipeline',null,'pending_gate',
    'Use the D67 provider-bound registry evidence with exact identity and country before considering external search.'),
  ('pdf_layout_check','pipeline',null,'pending_gate',
    'Pin the official PDF hash and prove the course-code, fee, year and basis columns in the same printed layout.'),
  ('policy_level_scope','pipeline',null,'pending_gate',
    'C91 requires an official policy quote stating all courses or an exact named level before any course-wide use.');

insert into pipeline.brain_playbooks(class_key,version,active) values
  ('missing_website',2,false),('fee_list_missing',1,false),('pdf_layout_unproven',1,false),
  ('policy_level_unspecified',1,false);

with steps(class_key,version,position,action_kind,success_test) as (values
  ('missing_website',2,1,'registry_website_lookup','d67_registry_website_proof'),
  ('missing_website',2,2,'search','d67_official_provider_website_proof'),
  ('fee_list_missing',1,1,'official_source_lookup','official_fee_source_verified'),
  ('fee_list_missing',1,2,'map','official_fee_list_identified'),
  ('fee_list_missing',1,3,'schedule_preview','official_cricos_schedule_previewed'),
  ('pdf_layout_unproven',1,1,'pdf_layout_check','pdf_code_year_amount_basis_proven'),
  ('pdf_layout_unproven',1,2,'schedule_preview','pdf_layout_accepted_by_preview'),
  ('policy_level_unspecified',1,1,'official_source_lookup','current_official_policy_verified'),
  ('policy_level_unspecified',1,2,'policy_level_scope','c91_all_courses_or_named_level_proven')
)
insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,success_test,max_attempts,enabled)
select s.class_key,s.version,s.position,s.action_kind,r.toolset_key,
  case s.action_kind
    when 'map' then security.pipeline_num_v1('ops_cost.fc_usd_per_credit',0.00099)
    when 'search' then coalesce((select value::text::numeric/1000
      from pipeline.platform_toolset_settings where toolset_key='serper' and key='usd_per_1k_credits'),0.001)
    else 0
  end,s.success_test,1,false
from steps s left join pipeline.brain_action_routes r using (action_kind);

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
  ('pipeline','brain.module_lookback_hours','Module and hold intake lookback','Hours of draft and E3 cohort evidence checked at each D68 firing.',
    'number','48',3,336,'hours',3546,'Job sizes','security.brain_module_inputs_v1','D68'),
  ('pipeline','brain.draft_wait_minutes','Minimum age for missing qualification','Minutes before the newest module draft can be opened as an overdue qualification.',
    'number','120',120,1440,'minutes',3547,'Job sizes','security.brain_module_inputs_v1','D68');

-- Reuse the D63 gap identity and E3 cohort observations. Draft intake requires a
-- changed module block and chooses the newest version before applying the age gate.
create function security.brain_module_inputs_v1()
returns table (class_key text,provider_id uuid,module text,source_key text,existing_gap bigint,
  entity text,reason_code text,observed_at timestamptz,evidence jsonb)
language sql stable security definer set search_path='' as $fn$
  with bounds as (
    select now()-make_interval(hours=>security.pipeline_num_v1('brain.module_lookback_hours',48)::integer) as recent_since,
      now()-make_interval(mins=>security.pipeline_num_v1('brain.draft_wait_minutes',120)::integer) as oldest_wait
  ), newest_modules as (
    select distinct on (m.provider_id,r.module) m.provider_id,r.module,m.version,m.state,m.created_at
    from pipeline.uni_adapter_mapping_versions m
    cross join bounds b
    join pipeline.module_registry r on r.state='active'
    cross join lateral (select security.mapping_module_field_v1(r.module) as block_key) field
    left join pipeline.mapping_module_state st on st.provider_id=m.provider_id and st.module=r.module
    left join pipeline.uni_adapter_mapping_versions current_mapping
      on (current_mapping.provider_id,current_mapping.version)=(st.provider_id,st.active_version)
    where m.created_at>=b.recent_since and m.state in ('draft','qualified','active')
      and jsonb_typeof(m.mapping->field.block_key)='object'
      and m.mapping->field.block_key is distinct from current_mapping.mapping->field.block_key
    order by m.provider_id,r.module,m.version desc
  ), latest_cohorts as (
    select distinct on (r.provider_id,r.area,r.reason_code) r.*
    from pipeline.rule_candidates r cross join bounds b
    where r.observed_at>=b.recent_since and r.provider_id is not null
      and nullif(btrim(r.area),'') is not null and nullif(btrim(r.reason_code),'') is not null
    order by r.provider_id,r.area,r.reason_code,r.observed_at desc,r.hold_event_id desc
  )
  select 'plan_gate_failure',g.provider_id,g.module,'plan-gate:'||g.id,g.id,
    'plan_gate_gap','bound_link_outside_url_pattern',g.opened_at,jsonb_build_object('gap_id',g.id)
  from pipeline.gap_register g
  where g.gap_kind='bound_link_outside_url_pattern' and g.opened_by='plan_gate' and g.provider_id is not null
    and g.state in ('open','planned','approved','piloting')

  union all

  select 'qualification_dispatch_blocked',m.provider_id,m.module,'draft:'||m.version,null::bigint,
    'module_draft','qualification_dispatch_blocked',m.created_at,
    jsonb_build_object('class_key','qualification_dispatch_blocked','version',m.version,'created_at',m.created_at)
  from newest_modules m cross join bounds b
  where m.state='draft' and m.created_at<=b.oldest_wait
    and not exists (
      select from pipeline.mapping_module_qualifications q
      where (q.provider_id,q.version,q.module)=(m.provider_id,m.version,m.module)
    )

  union all

  select 'hold_rate',h.provider_id,h.area,'hold:'||h.reason_code||':'||to_char(h.observed_at at time zone 'Australia/Sydney','YYYYMMDD'),
    null::bigint,'hold_cohort',h.reason_code,h.observed_at,
    jsonb_build_object('class_key','hold_rate','hold_event_id',h.hold_event_id,
      'cohort_holds',h.cohort_holds,'cohort_events',h.cohort_events)
  from latest_cohorts h
  where h.cohort_events>0 and h.cohort_holds::numeric*20>h.cohort_events
$fn$;
revoke all on function security.brain_module_inputs_v1() from public,anon,authenticated,service_role;

create function security.brain_module_ingest_v1(p_limit integer) returns integer
language plpgsql security definer set search_path='' as $fn$
declare
  work record;
  gap bigint;
  detector_flag bigint;
  opened integer := 0;
begin
  if p_limit is null or p_limit<1 then return 0; end if;

  for work in
    select i.*,p.version
    from security.brain_module_inputs_v1() i
    join lateral (
      select version from pipeline.brain_playbooks
      where class_key=i.class_key order by active desc,version desc limit 1
    ) p on true
    where not exists (
      select from pipeline.brain_gap_progress existing where existing.gap_id=i.existing_gap
    ) and not exists (
      select from pipeline.gap_register g where g.gap_kind='d68_roadblock' and g.scope_kind='university'
        and g.scope_key=i.provider_id::text and g.module=i.module and g.source_key=i.source_key
    )
    order by i.observed_at,i.provider_id,i.module,i.source_key
    limit least(p_limit,200)
  loop
    gap:=work.existing_gap;
    if gap is null then
      gap:=security.engine_gap_open_v1('d68_roadblock','university',work.provider_id::text,work.provider_id,
        work.module,work.evidence,'brain-detector',work.source_key);
    end if;

    insert into pipeline.enrichment_flags(entity,entity_key,provider_id,field,reason_code,reason,source,kind,evidence)
    values (work.entity,gap::text,work.provider_id,work.module,work.reason_code,'Typed D68 module signal',
      'brain-detector','soft',jsonb_build_object('gap_id',gap))
    on conflict(entity,entity_key,field,reason_code) do nothing
    returning id into detector_flag;
    if detector_flag is null then
      select id into strict detector_flag from pipeline.enrichment_flags
      where (entity,entity_key,field,reason_code)=(work.entity,gap::text,work.module,work.reason_code);
    end if;

    insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version)
    values(gap,detector_flag,work.class_key,work.version)
    on conflict(gap_id) do nothing;
    if found then opened:=opened+1; end if;
  end loop;
  return opened;
end $fn$;
revoke all on function security.brain_module_ingest_v1(integer) from public,anon,authenticated,service_role;

do $patch$
declare
  definition text := pg_get_functiondef('security.brain_tick_v1()'::regprocedure);
  anchor text := $old$  opened_count := opened_count + security.brain_crawl_ingest_v1(batch_size - opened_count);$old$;
begin
  if md5(definition)<>'7a89a8fc8192ea438869e35ee3f431e7' or strpos(definition,anchor)=0
    then raise exception 's1697: brain tick baseline changed'; end if;
  execute replace(definition,anchor,$new$  opened_count := opened_count
    + security.brain_module_ingest_v1(ceil((batch_size - opened_count) / 2.0)::integer);
$new$||anchor);
end $patch$;

-- D68 uses existing D63 and D56 receipts as proof, with no duplicate paid work.
create function security.brain_qualification_receipt_v1(p_gap bigint,p_require_activation boolean) returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare
  ticket pipeline.workflow_requalifications;
begin
  select q.* into ticket from pipeline.gap_register g
  join pipeline.workflow_requalifications q on q.provider_id=g.provider_id and q.module=g.module
    and q.draft_version=case when pg_input_is_valid(g.evidence->>'version','integer') then (g.evidence->>'version')::integer end
  where g.id=p_gap and g.evidence->>'class_key'='qualification_dispatch_blocked';
  if not found then return jsonb_build_object('status','wait','reason','D60_TICKET_PENDING'); end if;
  if p_require_activation and ticket.qualified_version is not null
    and ticket.result#>'{d56,activated}'='true'::jsonb
    and ticket.result#>>'{d56,version}'=ticket.qualified_version::text then
    return jsonb_build_object('status','solved','run_id',ticket.run_id,'version',ticket.qualified_version);
  end if;
  if not p_require_activation and ticket.qualified_version is not null then
    return jsonb_build_object('status','advance','run_id',ticket.run_id,'version',ticket.qualified_version);
  end if;
  if ticket.finished_at is not null then
    return jsonb_build_object('status','failed','run_id',ticket.run_id,
      'reason',coalesce(ticket.result->>'hold','D56_ACTIVATION_RECEIPT_MISSING'));
  end if;
  return jsonb_build_object('status','wait','run_id',ticket.run_id,'reason','D60_OR_D56_RECEIPT_PENDING');
end $fn$;
revoke all on function security.brain_qualification_receipt_v1(bigint,boolean) from public,anon,authenticated,service_role;

update pipeline.brain_action_routes set execution_mode='observation',
  target='security.brain_qualification_receipt_v1(bigint,boolean)'::regprocedure,
  required_gate='Use the exact D60 provider, module and draft ticket, then verify the recorded D56 outcome.'
where action_kind in ('requalify','mapping_activation_handoff');

-- These versions can read already-governed workflow outputs. Paid action gates stay intact.
update pipeline.brain_playbooks set active=true
where (class_key,version) in (('plan_gate_failure',1),('qualification_dispatch_blocked',1));
update pipeline.brain_playbook_steps set enabled=true
where (class_key,version) in (('plan_gate_failure',1),('qualification_dispatch_blocked',1));
update pipeline.brain_roadblock_classes set lesson_reason_codes=case class_key
  when 'plan_gate_failure' then array['bound_link_outside_url_pattern']
  when 'qualification_dispatch_blocked' then array['qualification_dispatch_blocked']
end where class_key in ('plan_gate_failure','qualification_dispatch_blocked');

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values('pipeline','brain.action_wait_minutes','Minutes to wait for a governed receipt',
  'How long a D68 observation can wait for an exact D63 or D56 receipt before escalating the typed reason.',
  'number','120',15,10080,'minutes',3555,'Job sizes','security.brain_governed_work_v1','D68');

create function security.brain_governed_work_v1(p_limit integer) returns integer
language plpgsql security definer set search_path='' as $fn$
declare
  item record;
  started timestamptz;
  observation jsonb;
  outcome text;
  step_attempt integer;
  handled integer:=0;
  wait_minutes integer:=security.pipeline_num_v1('brain.action_wait_minutes',120)::integer;
  retry_minutes integer:=security.pipeline_num_v1('brain.stall_retry_minutes',30)::integer;
begin
  if coalesce(p_limit,0)<1 then return 0; end if;
  for item in
    select a.gap_id,a.flag_id,a.opened_at,coalesce(s.position,0) position,
      coalesce(s.action_kind,'playbook_step_disabled') action_kind,coalesce(s.max_attempts,1) max_attempts
    from pipeline.brain_gap_progress a
    left join lateral (
      select step.position,step.action_kind,step.max_attempts
      from pipeline.brain_playbook_steps step
      join pipeline.brain_action_routes r using (action_kind,toolset_key)
      where (step.class_key,step.version)=(a.class_key,a.version) and step.enabled and r.execution_mode='observation'
        and (step.action_kind,step.success_test) in (
          ('observe_plan_gate','d63_qualified_adoption_receipt'),('stored_read','owned_course_artifact_read'),
          ('requalify','pinned_draft_passes_module_qualification'),('mapping_activation_handoff','d56_activation_gate_receipt'))
        and not exists(select from pipeline.recovery_actions e where e.rule_key='brain_stall_observe'
          and e.scope_key=a.gap_id::text and e.result->>'position'=step.position::text and e.result->>'outcome'='advance')
      order by step.position limit 1
    ) s on true
    where a.state='queued' and a.next_at<=now() and (s.position is not null
      or a.class_key in ('plan_gate_failure','qualification_dispatch_blocked')
      or (a.class_key='stall' and not exists (
        select from pipeline.brain_playbook_steps step where (step.class_key,step.version)=(a.class_key,a.version)
          and step.enabled and (step.action_kind,step.success_test)=('observe_dispatcher','dispatch_progress'))))
    order by a.next_at,a.gap_id limit least(p_limit,200) for update of a skip locked
  loop
    started:=clock_timestamp();
    if item.action_kind='playbook_step_disabled' then
      observation:=jsonb_build_object('status','failed','reason','PLAYBOOK_STEP_DISABLED_OR_EXHAUSTED');
    elsif item.action_kind='observe_plan_gate' then
      observation:=case when security.brain_d63_adopted_v1(item.gap_id) then jsonb_build_object('status','solved')
        else jsonb_build_object('status','wait','reason','D63_ADOPTION_RECEIPT_PENDING') end;
    elsif item.action_kind='stored_read' then
      observation:=security.brain_stored_read_v1(item.gap_id);
      outcome:=case when observation->>'status'='verified' then 'solved' else 'failed' end;
      observation:=jsonb_build_object('status',outcome,'stored_read',observation);
    else
      observation:=security.brain_qualification_receipt_v1(item.gap_id,item.action_kind='mapping_activation_handoff');
    end if;
    select count(*)+1 into step_attempt from pipeline.recovery_actions e
    where e.rule_key='brain_stall_observe' and e.scope_key=item.gap_id::text and e.result->>'position'=item.position::text;
    outcome:=case observation->>'status'
      when 'solved' then 'solved'
      when 'advance' then 'advance'
      when 'wait' then case when now()<item.opened_at+make_interval(mins=>wait_minutes) then 'wait' else 'exception' end
      else case when step_attempt<item.max_attempts then 'retry' else 'exception' end end;

    insert into pipeline.recovery_actions(rule_key,scope_key,action,result)
    values('brain_stall_observe',item.gap_id::text,item.action_kind,
      jsonb_build_object('gap_id',item.gap_id,'flag_id',item.flag_id,'position',item.position,'attempt',step_attempt,
        'actual_usd',0,'elapsed_ms',round(extract(epoch from clock_timestamp()-started)*1000)::bigint,
        'outcome',outcome,'observation',observation));
    update pipeline.brain_gap_progress set
      state=case when outcome in ('solved','exception') then outcome else 'queued' end,
      next_at=case when outcome='advance' then now() else now()+make_interval(mins=>retry_minutes) end,
      finished_at=case when outcome in ('solved','exception') then now() end
    where gap_id=item.gap_id;
    handled:=handled+1;
  end loop;
  return handled;
end $fn$;
revoke all on function security.brain_governed_work_v1(integer) from public,anon,authenticated,service_role;

do $work_patch$
declare
  definition text:=pg_get_functiondef('security.brain_tick_v1()'::regprocedure);
  anchor text:=$old$  insert into pipeline.brain_hourly_digest(hour,opened,solved,exceptions,actual_usd,observed_at)$old$;
begin
  if (length(definition)-length(replace(definition,anchor,'')))/length(anchor)<>1 then
    raise exception 's1697: brain digest baseline changed';
  end if;
  execute replace(definition,anchor,$new$  checked_count := checked_count + security.brain_governed_work_v1(batch_size-checked_count);

$new$||anchor);
end $work_patch$;

insert into pipeline.release_records(release,migration_version,functions)
select 's1697','20261213138000',jsonb_object_agg(signature,md5(pg_get_functiondef(signature::regprocedure)))
from unnest(array['security.brain_d63_adopted_v1(bigint)','security.brain_module_inputs_v1()',
  'security.brain_module_ingest_v1(integer)','security.brain_qualification_receipt_v1(bigint,boolean)',
  'security.brain_governed_work_v1(integer)','security.brain_tick_v1()']) as function_signatures(signature);
-- COORD-291. Reuse the signed role gate and E3 decision ledger for operator controls.

do $pre$
begin
  if to_regprocedure('public.admin_brain_streams_v1()') is null then
    raise exception 's1697 Admin controls require the live s1699 Streams snapshot';
  end if;
end $pre$;

create table pipeline.brain_exception_decisions (
  gap_id bigint primary key references pipeline.brain_gap_progress(gap_id),
  choice text not null check (choice in ('acknowledge','escalate','dismiss')),
  reason text not null check (length(reason) between 4 and 1000),
  actor uuid not null,
  decided_at timestamptz not null default now()
);
comment on table pipeline.brain_exception_decisions is 'Signed dispositions for D68 exceptions. Dismissal hides the exception from the decision queue and leaves the underlying flag and gap in place.';

create table pipeline.brain_digest_preferences (
  actor uuid primary key references auth.users(id) on delete cascade,
  channel text not null check (channel in ('push','email')),
  updated_at timestamptz not null default now()
);
comment on table pipeline.brain_digest_preferences is 'One signed Platform Admin digest delivery preference. The selected channel can be read by the governed sender.';
alter table pipeline.brain_exception_decisions enable row level security;
alter table pipeline.brain_digest_preferences enable row level security;
revoke all on pipeline.brain_exception_decisions,pipeline.brain_digest_preferences from public,anon,authenticated,service_role;

create function public.admin_brain_exception_decide_v1(p_gap_id bigint,p_choice text,p_reason text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  actor_id uuid:=auth.uid();
  explanation text:=btrim(coalesce(p_reason,''));
  progress pipeline.brain_gap_progress;
  current_decision pipeline.brain_exception_decisions;
begin
  if actor_id is null or coalesce(security.current_role_rank(),0)<6 then
    raise exception 'Signed Platform Admin required' using errcode='42501';
  end if;
  if coalesce(p_choice,'') not in ('acknowledge','escalate','dismiss') or length(explanation) not between 4 and 1000 then
    raise exception 'INVALID_INPUT: choose a disposition and give a reason';
  end if;
  select * into progress from pipeline.brain_gap_progress where gap_id=p_gap_id for update;
  if not found or progress.state<>'exception' then raise exception 'INVALID_INPUT: select a current exception'; end if;
  select * into current_decision from pipeline.brain_exception_decisions where gap_id=p_gap_id;
  if found then
    if (current_decision.choice,current_decision.reason,current_decision.actor) is distinct from (p_choice,explanation,actor_id) then
      raise exception 'INVALID_INPUT: the exception already has a decision';
    end if;
    return to_jsonb(current_decision);
  end if;
  insert into pipeline.brain_exception_decisions(gap_id,choice,reason,actor)
  values (p_gap_id,p_choice,explanation,actor_id) returning * into current_decision;
  insert into pipeline.admin_control_events(area,action,target,detail,actor)
  values ('brain','exception_decide',p_gap_id::text,to_jsonb(current_decision),actor_id);
  return to_jsonb(current_decision);
end $fn$;

create or replace function public.admin_brain_exceptions_v1() returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
begin
  if auth.uid() is null or coalesce(security.current_role_rank(),0)<6 then
    raise exception 'Signed Platform Admin required' using errcode='42501';
  end if;
  return (select coalesce(jsonb_agg(to_jsonb(q) order by q.opened_at desc,q.gap_id desc),'[]') from (
    select p.*,g.scope_kind,g.scope_key,g.provider_id,g.module,f.reason_code,
      d.choice as decision,d.reason as decision_reason,d.decided_at
    from pipeline.brain_gap_progress p join pipeline.gap_register g on g.id=p.gap_id
    join pipeline.enrichment_flags f on f.id=p.flag_id
    left join pipeline.brain_exception_decisions d on d.gap_id=p.gap_id
    where p.state='exception' and d.choice is distinct from 'dismiss'
    order by p.opened_at desc,p.gap_id desc limit security.pipeline_num_v1('brain.admin_page_size',50)::integer
  ) q);
end $fn$;

create function public.admin_brain_digest_delivery_v1(p_channel text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  actor_id uuid:=auth.uid();
  preference pipeline.brain_digest_preferences;
begin
  if actor_id is null or coalesce(security.current_role_rank(),0)<6 then
    raise exception 'Signed Platform Admin required' using errcode='42501';
  end if;
  if coalesce(p_channel,'') not in ('push','email') then raise exception 'INVALID_INPUT: choose push or email'; end if;
  insert into pipeline.brain_digest_preferences as p(actor,channel) values(actor_id,p_channel)
  on conflict(actor) do update set channel=excluded.channel,updated_at=now()
    where p.channel is distinct from excluded.channel returning * into preference;
  if found then
    insert into pipeline.admin_control_events(area,action,target,detail,actor)
    values('brain','digest_delivery',actor_id::text,jsonb_build_object('channel',p_channel),actor_id);
  else
    select * into strict preference from pipeline.brain_digest_preferences p where p.actor=actor_id;
  end if;
  return jsonb_build_object('channel',preference.channel,'updated_at',preference.updated_at);
end $fn$;

create function security.brain_adopt_step_switch_v1(p_class text,p_version integer,p_position integer,
  p_enabled boolean,p_candidate_reason text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  current_step pipeline.brain_playbook_steps;
  next_version integer;
begin
  perform 1 from pipeline.brain_roadblock_classes c
   where c.class_key=p_class and p_candidate_reason=any(c.lesson_reason_codes) for update;
  if not found then raise exception 'INVALID_INPUT: the evidenced reason does not match this roadblock class'; end if;
  select s.* into current_step from pipeline.brain_playbook_steps s
  join pipeline.brain_playbooks p using(class_key,version)
  where (s.class_key,s.version,s.position)=(p_class,p_version,p_position) and p.active;
  if not found or p_enabled is null or current_step.enabled=p_enabled then
    raise exception 'INVALID_INPUT: choose a changed step on the active version';
  end if;
  if p_enabled and not exists (
    select from pipeline.brain_action_routes r
    where (r.action_kind,r.toolset_key)=(current_step.action_kind,current_step.toolset_key)
      and r.execution_mode<>'pending_gate' and r.target is not null
      and (r.action_kind,current_step.success_test) in (
        ('observe_dispatcher','dispatch_progress'),('observe_plan_gate','d63_qualified_adoption_receipt'),
        ('stored_read','owned_course_artifact_read'),('requalify','pinned_draft_passes_module_qualification'),
        ('mapping_activation_handoff','d56_activation_gate_receipt'))
  ) then raise exception 'INVALID_INPUT: the step still needs its governed action gate'; end if;
  select max(version)+1 into next_version from pipeline.brain_playbooks where class_key=p_class;
  insert into pipeline.brain_playbooks(class_key,version) values(p_class,next_version);
  insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,
    success_test,max_attempts,enabled,success_value)
  select s.class_key,next_version,s.position,s.action_kind,s.toolset_key,s.estimated_usd,
    s.success_test,s.max_attempts,case when s.position=p_position then p_enabled else s.enabled end,s.success_value
  from pipeline.brain_playbook_steps s where (s.class_key,s.version)=(p_class,p_version);
  update pipeline.brain_playbooks set active=false where (class_key,version)=(p_class,p_version);
  update pipeline.brain_playbooks set active=true where (class_key,version)=(p_class,next_version);
  return jsonb_build_object('class_key',p_class,'previous_version',p_version,'version',next_version,
    'position',p_position,'enabled',p_enabled);
end $fn$;
revoke all on function security.brain_adopt_step_switch_v1(text,integer,integer,boolean,text) from public,anon,authenticated,service_role;

do $patch$
declare
  definition text:=pg_get_functiondef('public.admin_lesson_rule_batch_v1(uuid,jsonb,text)'::regprocedure);
  anchor text:=$old$        else raise exception 'INVALID_INPUT: unsupported rule configuration';$old$;
  extension text:=$new$        when 'brain_playbook_step' then
          if jsonb_typeof(spec->'enabled') is distinct from 'boolean' then
            raise exception 'INVALID_INPUT: step enabled must be boolean';
          end if;
          applied := security.brain_adopt_step_switch_v1(spec->>'class_key',(spec->>'version')::integer,
            (spec->>'position')::integer,(spec->>'enabled')::boolean,item.candidate_key->>'reason_code');
$new$;
begin
  if md5(definition)<>'4068e06af0f758dc00f61087c12dce69'
    or (length(definition)-length(replace(definition,anchor,'')))/length(anchor)<>1 then
    raise exception 's1697 Admin controls: the E3 review function baseline changed';
  end if;
  execute replace(definition,anchor,extension||anchor);
end $patch$;

create function public.admin_brain_playbook_step_switch_v1(p_job uuid,p_candidate_id bigint,p_class text,
  p_version integer,p_position integer,p_enabled boolean,p_reason text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  result jsonb;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(),0)<6 then
    raise exception 'Signed Platform Admin required' using errcode='42501';
  end if;
  if p_candidate_id is null or p_job is null or length(btrim(coalesce(p_reason,''))) not between 4 and 1000 then
    raise exception 'INVALID_INPUT: select an E3 candidate and give a reason';
  end if;
  result:=public.admin_lesson_rule_batch_v1(p_job,jsonb_build_array(jsonb_build_object('id',p_candidate_id,
    'decision','approved','configuration',jsonb_build_object('kind','brain_playbook_step','class_key',p_class,
    'version',p_version,'position',p_position,'enabled',p_enabled))),p_reason);
  return result||jsonb_build_object('step',(select d.result from pipeline.lesson_rule_decisions d
    where d.id=p_candidate_id and d.job_id=p_job));
end $fn$;

revoke all on function public.admin_brain_exception_decide_v1(bigint,text,text),public.admin_brain_digest_delivery_v1(text),
  public.admin_brain_playbook_step_switch_v1(uuid,bigint,text,integer,integer,boolean,text) from public,anon,authenticated,service_role;
grant execute on function public.admin_brain_exception_decide_v1(bigint,text,text),public.admin_brain_digest_delivery_v1(text),
  public.admin_brain_playbook_step_switch_v1(uuid,bigint,text,integer,integer,boolean,text) to authenticated;

create or replace function public.admin_brain_overview_v1() returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare
  overview jsonb:=security.brain_admin_read_v1('overview');
  day_start timestamptz:=date_trunc('day',now(),'Australia/Sydney');
  since timestamptz:=now()-interval '24 hours';
  budget jsonb:=security.fc_budget_status_v1();
  spend_by_source jsonb;
  country_rollup jsonb;
  field_rollup jsonb;
  run_rollup jsonb;
  engine_writes bigint;
  pilot_writes bigint;
  platform_stalls bigint;
  chat_reports bigint;
begin
  select coalesce(jsonb_agg(to_jsonb(x) order by x.credits_used desc,x.requested_via),'[]') into spend_by_source from (
    select coalesce(r.requested_via,'unattributed') requested_via,
      initcap(replace(coalesce(r.requested_via,'unattributed'),'_',' ')) source_label,
      sum(v.units) credits_used
    from pipeline.coverage_vendor_usage v left join pipeline.on_demand_requests r on r.id=v.on_demand_request
    where v.at>=security.fc_day_start_v1() group by 1,2
  ) x;
  with universities as (
    select p.id,c.iso_alpha2 country_code,c.name country_name
    from catalogue.providers p join ref.provider_types t on t.id=p.provider_type_id
    join ref.countries c on c.id=p.country_id
    where t.code in ('university','university_college') and p.lifecycle_status='active'
  ), active_modules as (
    select m.provider_id,r.module,r.label module_label from pipeline.mapping_module_state m
    join pipeline.module_registry r on r.module=m.module and r.state='active' where m.active_version is not null
  ), by_country as (
    select u.country_code,u.country_name,count(distinct u.id) universities_total,
      count(distinct m.provider_id) universities_on
    from universities u left join active_modules m on m.provider_id=u.id group by 1,2
  ), by_field as (
    select u.country_code,u.country_name,m.module,m.module_label,count(distinct u.id) universities_on
    from universities u join active_modules m on m.provider_id=u.id group by 1,2,3,4
  )
  select (select coalesce(jsonb_agg(to_jsonb(c) order by c.country_name),'[]') from by_country c),
    (select coalesce(jsonb_agg(to_jsonb(f) order by f.country_name,f.module),'[]') from by_field f)
  into country_rollup,field_rollup;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.state),'[]') into run_rollup from (
    select r.state,initcap(replace(r.state,'_',' ')) state_label,count(*) runs
    from pipeline.university_runs r where not r.sandbox and (r.ended_at is null or r.ended_at>=since) group by r.state
  ) x;

  -- Count current fee/intake row identities after admission in settled engine cycles.
  -- A pilot receipt that points at one of those same rows does not increase the denominator.
  with engine as materialized (
    select distinct a.domain,a.row_id from pipeline.mdg_cycles c
    join pipeline.mdg_cycle_admitted_rows_v1 a on a.cycle_id=c.id
    where c.state='ended' and c.requested_by like 'workflow:%' and c.admitted_at>=since
  )
  select (select count(*) from engine),(
    select count(*) from pipeline.admin_control_events e
    where e.created_at>=since and e.detail->>'contract'='pilot_write_v1'
      and jsonb_typeof(e.detail->'after')='object' and e.detail->'after'<>coalesce(e.detail->'before','null'::jsonb)
      and not exists(select from engine a
        where e.detail->>'table'=case a.domain when 'fees' then 'catalogue.course_fees' else 'catalogue.course_intakes' end
          and a.row_id::text=coalesce(e.detail->>'row_id',e.detail#>>'{target,row_id}'))
  ) into engine_writes,pilot_writes;
  select count(*) into platform_stalls from pipeline.enrichment_flags f
  where f.flagged_at>=since and f.raised_by_kind='auto'
    and f.reason_code in ('job_overdue','workflow_run_overdue','workflow_stage_too_old','workflow_stage_error');
  select count(*) into chat_reports from pipeline.chat_relays r
  where r.created_at>=since and r.type ilike 'ROADBLOCK%' and r.type ~* '\m(stall|stalled|stuck)\M';

  return overview||jsonb_build_object('as_of',now(),'coverage_au',public.admin_brain_streams_v1(),
    'admission_by_country',country_rollup,'admission_by_field',field_rollup,'runs_by_state',run_rollup,
    'open_exceptions',(select count(*) from pipeline.brain_gap_progress p where p.state='exception' and not exists(
      select from pipeline.brain_exception_decisions d where d.gap_id=p.gap_id and d.choice='dismiss')),
    'spend_today',jsonb_build_object('day_start',day_start,'credits_used',budget->'used_today',
      'credits_cap',case when budget->>'on'='true' then budget->'total' end,'by_request_source',spend_by_source,
      'ai_usd',(select coalesce(sum(l.cost_usd),0) from pipeline.ai_spend_ledger l where l.at>=day_start),
      'paid_daily_cap_usd',security.pipeline_num_v1('budgets.paid_daily_cap_usd',5)),
    'engine_writes',jsonb_build_object('engine',engine_writes,'total',engine_writes+pilot_writes,
      'basis','settled_engine_fee_and_intake_rows_plus_pilot_change_receipts','since',since),
    'stalls_found',jsonb_build_object('platform',platform_stalls,'chat',chat_reports,
      'basis','automatic_stall_flags_and_chat_stall_reports','since',since),
    'digest_delivery',(select p.channel from pipeline.brain_digest_preferences p where p.actor=auth.uid()));
end $fn$;

update pipeline.release_records set functions=functions||(
  select jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure))) from unnest(array[
    'public.admin_brain_overview_v1()','public.admin_brain_exceptions_v1()',
    'public.admin_brain_exception_decide_v1(bigint,text,text)','public.admin_brain_digest_delivery_v1(text)',
    'security.brain_adopt_step_switch_v1(text,integer,integer,boolean,text)',
    'public.admin_lesson_rule_batch_v1(uuid,jsonb,text)',
    'public.admin_brain_playbook_step_switch_v1(uuid,bigint,text,integer,integer,boolean,text)'
  ]) f
) where release='s1697';
