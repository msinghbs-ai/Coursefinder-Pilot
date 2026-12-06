-- CF-247 s1686, D63 and COORD-238. Typed, idempotent gaps and a no-AI candidate for the recurring plan-gate fault.
-- Replaces: nothing.
-- Retires: nothing.
create table pipeline.gap_register (
  id bigint generated always as identity primary key,
  gap_kind text not null, scope_kind text not null, scope_key text not null, provider_id uuid references catalogue.providers(id),
  module text not null, evidence jsonb not null, opened_by text not null, source_key text not null,
  state text not null default 'open' check(state in ('open','planned','approved','piloting','adopted','rejected','closed')),
  opened_at timestamptz not null default now(), last_seen timestamptz not null default now(),
  unique(gap_kind,scope_kind,scope_key,module,source_key)
);
create index gap_register_open_idx on pipeline.gap_register(opened_at,id) where state='open';
comment on table pipeline.gap_register is 'D63: scoped coverage, operational and source gaps with typed source evidence, stable identities and the approval-to-adoption state.';
revoke all on pipeline.gap_register from public,anon,authenticated,service_role;

create function security.engine_pattern_gap_v1(g jsonb) returns boolean language sql immutable set search_path='' as $fn$
  select coalesce(g->'passed'='false'::jsonb and jsonb_typeof(g->'linked_courses')='number'
    and jsonb_typeof(g->'planned_courses')='number' and jsonb_typeof(g#>'{unplanned_by_reason,bound_link_outside_url_pattern}')='number'
    and g#>'{unplanned_by_reason,bound_link_off_host}'='0'::jsonb and g#>'{unplanned_by_reason,on_host_in_pattern_not_planned}'='0'::jsonb
    and (g#>>'{unplanned_by_reason,bound_link_outside_url_pattern}')::numeric>0
    and (g->>'linked_courses')::numeric-(g->>'planned_courses')::numeric=(g#>>'{unplanned_by_reason,bound_link_outside_url_pattern}')::numeric,false)
$fn$;
revoke all on function security.engine_pattern_gap_v1(jsonb) from public,anon,authenticated,service_role;

create function security.engine_gap_open_v1(p_kind text,p_scope text,p_key text,p_provider uuid,p_module text,p_evidence jsonb,p_by text,p_source_key text)
returns bigint language plpgsql security definer set search_path='' as $fn$
declare found_id bigint;
begin
  if p_kind not in ('coverage','unresolved_hold','feedback','inbox_data_gap','new_country','new_source_class','canary_drift','recovery_exhausted','bound_link_outside_url_pattern','freshness','changed_page','new_course','regulator_change')
     or p_scope not in ('country','university','source','platform') or nullif(btrim(p_key),'') is null or nullif(btrim(p_source_key),'') is null
     or nullif(btrim(p_module),'') is null or nullif(btrim(p_by),'') is null or jsonb_typeof(p_evidence) is distinct from 'object'
     or p_evidence='{}'::jsonb or (p_scope='university' and p_key is distinct from p_provider::text)
  then raise exception 'Invalid typed gap or missing scoped evidence'; end if;
  insert into pipeline.gap_register as g(gap_kind,scope_kind,scope_key,provider_id,module,evidence,opened_by,source_key)
  values(p_kind,p_scope,p_key,p_provider,p_module,p_evidence,p_by,p_source_key)
  on conflict(gap_kind,scope_kind,scope_key,module,source_key) do update set evidence=excluded.evidence,last_seen=now()
    where g.state='open' and g.evidence is distinct from excluded.evidence
  returning id into found_id;
  if not found then select id into strict found_id from pipeline.gap_register where (gap_kind,scope_kind,scope_key,module,source_key)=(p_kind,p_scope,p_key,p_module,p_source_key); end if;
  return found_id;
end $fn$;
revoke all on function security.engine_gap_open_v1(text,text,text,uuid,text,jsonb,text,text) from public,anon,authenticated,service_role;

-- Intake only. Trusted service callers attach a source ID and use this for new source/coverage intelligence.
create function public.svc_engine_gap_record_v1(p_kind text,p_scope text,p_key text,p_provider uuid,p_module text,p_source_id text,p_evidence jsonb)
returns bigint language sql security definer set search_path='' as $fn$
  select security.engine_gap_open_v1(p_kind,p_scope,p_key,p_provider,p_module,p_evidence,'intelligence',p_source_id)
$fn$;
revoke all on function public.svc_engine_gap_record_v1(text,text,text,uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.svc_engine_gap_record_v1(text,text,text,uuid,text,text,jsonb) to service_role;

create function security.engine_url_pattern_candidate_v1(p_gap bigint) returns jsonb language plpgsql stable security definer set search_path='' as $fn$
declare g pipeline.gap_register; r pipeline.university_runs; m pipeline.uni_adapter_mapping_versions;
        base text; variants text[]; candidate text; outside integer; matched integer; hostnames text[]; sample uuid[];
begin
  select * into strict g from pipeline.gap_register where id=p_gap and gap_kind='bound_link_outside_url_pattern';
  select * into strict r from pipeline.university_runs where id=(g.evidence->>'run_id')::uuid and provider_id=g.provider_id and not sandbox;
  if not security.engine_pattern_gap_v1(r.report->'plan_gate') then return jsonb_build_object('refused','gate no longer matches'); end if;
  select v.* into m from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on (v.provider_id,v.version)=(s.provider_id,s.active_version)
    where s.provider_id=g.provider_id and s.module=g.module and r.mapping_versions->>s.module=s.active_version::text;
  base:=m.mapping->>'url_pattern';
  if nullif(base,'') is null then return jsonb_build_object('refused','active mapping changed or no URL pattern'); end if;
  hostnames:=security.provider_hosts_v1(g.provider_id);
  -- Fit literal directory prefixes only from the latest active course's bound URL on an owned host. Keep query-bearing addresses exact.
  with links as (
    select distinct on (c.id) c.id course_id,e.id eid,regexp_replace(e.source_url,'#.*$','') url
      from catalogue.courses c join pipeline.coverage_course_pages cp on cp.course_id=c.id and cp.status='bound'
      join pipeline.evidence_artifacts e on e.id=cp.evidence_id
      where c.provider_id=g.provider_id and c.lifecycle_status='active' order by c.id,cp.bound_at desc nulls last,e.id
  ), eligible as (
    select l.*,lower(substring(url from '^https?://([^/?#:]+)')) host from links l where url !~* base
  ), parts as (
    select eid,url,case when url ~ '^https?://[^/?#:]+/[^?#]+/[^/?#]+/?$' then regexp_replace(rtrim(url,'/'),'/[^/]+$','/')
      else url end prefix from eligible e where exists(select from unnest(hostnames) h where e.host=h or e.host like '%.'||h)
  ), escaped as (
    select eid,url,'^'||(select string_agg(case when position(ch in E'\\.^$|?*+()[]{}')>0 then chr(92)||ch else ch end,'' order by i)
      from regexp_split_to_table(prefix,'') with ordinality chars(ch,i))||
      case when prefix<>url then '[^/?#]+/?$' else '$' end expression from parts
  )
  select array_agg(distinct expression order by expression),count(*),array_agg(distinct eid order by eid) into variants,outside,sample from escaped;
  if outside=0 then return jsonb_build_object('refused','no current on-host bound evidence outside the pattern'); end if;
  candidate:='(?:'||base||')|(?:'||array_to_string(variants,'|')||')';
  -- PostgreSQL and the plan gate must accept the resulting expression and it must cover the entire intended delta.
  begin
    select count(*) into matched from pipeline.evidence_artifacts e where e.id=any(sample) and regexp_replace(e.source_url,'#.*$','') ~* candidate;
  exception when invalid_regular_expression then return jsonb_build_object('refused','incompatible expression'); end;
  if matched<>cardinality(sample) then return jsonb_build_object('refused','bound sample did not match'); end if;
  return jsonb_build_object('provider_id',g.provider_id,'module',g.module,'base_version',m.version,'pattern',candidate,
    'evidence_count',outside,'evidence_hash',encode(sha256(convert_to(sample::text,'UTF8')),'hex'),'method','bound course URLs','ai_usd',0,'firecrawl_usd',0);
end $fn$;
revoke all on function security.engine_url_pattern_candidate_v1(bigint) from public,anon,authenticated,service_role;

-- Source rows retain receipt identifiers. Counsellor notes and raw catalogue contents are never used to select an action.
create view pipeline.engine_gap_inputs with (security_invoker=true) as
with latest_run as (
  select distinct on (provider_id) * from pipeline.university_runs where not sandbox and report ? 'plan_gate' order by provider_id,started_at desc,id
), current_snapshot as (select max(at) as at from pipeline.gap_cause_snapshots),
candidates(kind,scope,key,provider,module,evidence,source,source_key,observed_at) as (
  select 'bound_link_outside_url_pattern','university',r.provider_id::text,r.provider_id,s.module,
    jsonb_build_object('run_id',r.id,'gate',r.report->'plan_gate','version',s.active_version),'plan_gate',s.active_version::text,r.started_at
    from latest_run r join pipeline.mapping_module_state s on s.provider_id=r.provider_id and r.mapping_versions->>s.module=s.active_version::text
    join pipeline.uni_adapter_mapping_versions v on (v.provider_id,v.version)=(s.provider_id,s.active_version)
    where r.state='failed' and security.engine_pattern_gap_v1(r.report->'plan_gate') and s.module in ('fees','intakes')
      and v.mapping->>'url_pattern'=(select base.mapping->>'url_pattern' from pipeline.mapping_module_state ms join pipeline.uni_adapter_mapping_versions base
        on (base.provider_id,base.version)=(ms.provider_id,ms.active_version) where ms.provider_id=r.provider_id and ms.module in ('fees','intakes')
        and ms.active_version is not null order by ms.module limit 1)
  union all
  select 'coverage','country',c.country_code,null,c.attribute,jsonb_build_object('at',c.at,'cause',c.cause,'courses',c.courses,'action',c.action),
    'coverage-snapshot',c.cause,c.at from pipeline.gap_cause_snapshots c join current_snapshot last on c.at=last.at where not c.automatic and c.courses>0
  union all
  select 'unresolved_hold','university',h.provider_id::text,h.provider_id,h.area,jsonb_build_object('receipt',max(h.hold_event_id),'cohort_holds',max(h.cohort_holds),'cohort_events',max(h.cohort_events)),
    'lessons-hold',h.reason_code,max(h.observed_at) from pipeline.rule_candidates h
    where h.provider_id is not null and not exists(select from pipeline.lesson_rule_proposals fixed where fixed.provider_id=h.provider_id and fixed.area=h.area and fixed.reason_code=h.reason_code)
    group by h.provider_id,h.area,h.reason_code
  union all
  select 'feedback',case when f.provider_id is null then 'platform' else 'university' end,coalesce(f.provider_id::text,'catalogue'),f.provider_id,coalesce(f.field_code,'catalogue'),
    jsonb_build_object('feedback_id',f.id,'categories',f.issue_categories,'course_id',f.course_id),'counsellor-feedback',f.id::text,f.created_at
    from pipeline.counsellor_feedback f where f.verified_at is null and f.status in ('open','new','investigating','awaiting_input')
  union all
  select 'inbox_data_gap',case when i.provider_id is null then 'platform' else 'university' end,coalesce(i.provider_id::text,'catalogue'),i.provider_id,coalesce(nullif(i.field,''),i.lane),
    jsonb_build_object('intervention_id',i.id,'missing_fact',i.missing_fact,'course_id',i.course_id),'intervention',i.id::text,i.created_at
    from pipeline.layer4_interventions i where i.status='awaiting_input' and i.missing_fact is not null
  union all
  select 'new_source_class','country',s.country_code,null,coalesce(nullif(s.payload->>'dataset_class',''),'source'),
    jsonb_build_object('induction_id',s.id,'source_id',s.source_id,'scheme_kind',s.payload->>'scheme_kind'),'source-induction',s.id::text,s.activated_at
    from pipeline.layer1_source_inductions s where s.activated_at is not null and s.country_code is not null
  union all
  select 'new_country','country',s.country_code,null,'source',jsonb_build_object('country_code',s.country_code,'first_source',min(s.activated_at)),
    'source-induction',s.country_code,min(s.activated_at) from pipeline.layer1_source_inductions s where s.activated_at is not null and s.country_code is not null group by s.country_code
  union all
  select case when f.entity='module_canary' then 'canary_drift' else 'recovery_exhausted' end,
    case when f.provider_id is null then 'platform' else 'university' end,coalesce(f.provider_id::text,'reconciler'),f.provider_id,coalesce(nullif(f.field,''),'engine'),
    jsonb_build_object('flag_id',f.id,'entity',f.entity,'entity_key',f.entity_key,'reason_code',f.reason_code),'enrichment-flag',f.id::text,f.flagged_at
    from pipeline.enrichment_flags f where f.state='raised' and (f.reason_code='golden_page_failure' or (f.source='reconciler' and f.kind='hard'))
) select * from candidates;
revoke all on pipeline.engine_gap_inputs from public,anon,authenticated,service_role;
insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values('pipeline','engine_pilot.gap_batch','Pilot gaps per reconciliation','Maximum distinct source gaps recorded per tick.','number','50',1,1000,'gaps',3534,'Job sizes','security.engine_gap_tick_v1','D63 typed gap intake');
create function security.engine_gap_tick_v1() returns jsonb language plpgsql security definer set search_path='' as $fn$
declare item record; n integer:=0;
begin
  if not pg_try_advisory_xact_lock(hashtext('engine_gap_tick_v1')) then return jsonb_build_object('busy',true); end if;
  for item in select i.* from pipeline.engine_gap_inputs i
    where not exists(select from pipeline.gap_register g where (g.gap_kind,g.scope_kind,g.scope_key,g.module,g.source_key)=(i.kind,i.scope,i.key,i.module,i.source_key)
      and (g.state<>'open' or g.evidence=i.evidence))
    order by (i.kind='bound_link_outside_url_pattern') desc,i.observed_at,i.kind,i.key,i.module,i.source_key
    limit ceil(security.pipeline_num_v1('engine_pilot.gap_batch',50))::integer loop
    perform security.engine_gap_open_v1(item.kind,item.scope,item.key,item.provider,item.module,item.evidence,item.source,item.source_key);
    n:=n+1;
  end loop;
  return jsonb_build_object('recorded',n);
end $fn$;
revoke all on function security.engine_gap_tick_v1() from public,anon,authenticated,service_role;
insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values ('engine-pilot-gaps',null,'select security.engine_gap_tick_v1()',md5('select security.engine_gap_tick_v1()'),
        '23 * * * *','A',4,true,'live',30000,interval '3 hours','Collect typed gaps for D63 pilots.');
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values ('engine-pilot-gaps','Platform upkeep',22,'Collect engine pilot gaps','Registers unresolved coverage, source, inbox and operational gaps for controlled engine pilots.',6,true,null);

insert into pipeline.release_records(release,migration_version,functions)
select 's1686','20261213118000',jsonb_object_agg(s,md5(pg_get_functiondef(s::regprocedure))) from unnest(array[
'security.engine_pattern_gap_v1(jsonb)','security.engine_gap_open_v1(text,text,text,uuid,text,jsonb,text,text)',
'public.svc_engine_gap_record_v1(text,text,text,uuid,text,text,jsonb)','security.engine_url_pattern_candidate_v1(bigint)','security.engine_gap_tick_v1()']) s;
-- Rehearsal only. Exercises the real plan-gate selector on the current mapping and stored bound evidence.
do $cases$
declare gate jsonb:='{"passed":false,"linked_courses":92,"planned_courses":70,"unplanned_by_reason":{"bound_link_outside_url_pattern":22,"bound_link_off_host":0,"on_host_in_pattern_not_planned":0,"active_courses_without_bound_link":12}}';
        sample record; gap bigint; same bigint; trial jsonb; mark text:='rollback-'||txid_current()::text;
begin
  if not security.engine_pattern_gap_v1(gate) or security.engine_pattern_gap_v1(jsonb_set(gate,'{unplanned_by_reason,bound_link_off_host}','1'))
    or security.engine_pattern_gap_v1(jsonb_set(gate,'{planned_courses}','69')) or security.engine_pattern_gap_v1(gate-'linked_courses')
    then raise exception 'Reported reason did not reconcile to the linked denominator'; end if;
  gap:=security.engine_gap_open_v1('coverage','country','ZZ',null,'fees','{"count":1}','rollback',mark);
  same:=security.engine_gap_open_v1('coverage','country','ZZ',null,'fees','{"count":2}','rollback',mark);
  if gap is distinct from same or not exists(select from pipeline.gap_register where id=gap and evidence='{"count":2}') then raise exception 'Duplicates were not coalesced'; end if;
  update pipeline.gap_register set state='rejected' where id=gap;
  perform security.engine_gap_open_v1('coverage','country','ZZ',null,'fees','{"count":3}','rollback',mark);
  if not exists(select from pipeline.gap_register where id=gap and state='rejected' and evidence='{"count":2}') then raise exception 'A repeated observation reopened or modified a reviewed gap'; end if;
  select * into strict sample from pipeline.engine_gap_inputs where kind='bound_link_outside_url_pattern' order by observed_at desc limit 1;
  gap:=security.engine_gap_open_v1(sample.kind,sample.scope,sample.key,sample.provider,sample.module,sample.evidence,sample.source,sample.source_key);
  trial:=security.engine_url_pattern_candidate_v1(gap);
  if trial->>'pattern' is null or (trial->>'evidence_count')::integer <1 or trial->'ai_usd'<>'0' or trial->'firecrawl_usd'<>'0' then raise exception 'No deterministic candidate: %',trial; end if;
  if not exists(select from pipeline.mapping_module_state where provider_id=sample.provider and module=sample.module and active_version=(trial->>'base_version')::integer) then raise exception 'A trial changed the active mapping'; end if;
end $cases$;
