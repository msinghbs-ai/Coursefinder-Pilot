-- CF-247 s1697, D68. Intake for plan-gate failures, overdue module drafts and E3 hold cohorts.
-- Replaces: security.brain_tick_v1.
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

insert into pipeline.release_records(release,migration_version,functions)
select 's1697','20261213138000',jsonb_object_agg(signature,md5(pg_get_functiondef(signature::regprocedure)))
from unnest(array['security.brain_d63_adopted_v1(bigint)','security.brain_module_inputs_v1()',
  'security.brain_module_ingest_v1(integer)','security.brain_tick_v1()']) as function_signatures(signature);
