-- CF-247 s1685 (D61/D62 E3). Reviewed specimens are configuration.
-- Replaces: security.workflow_stage_v1(uuid,text,jsonb), security.workflow_start_tick_v1(), security.university_run_start_v1(uuid,text), security.mdg_write_fence_trg_v1().
-- Retires: nothing.
do $pre$
declare f record;
begin
  for f in select * from (values
    ('security.workflow_stage_v1(uuid,text,jsonb)','4eb79d2ca7243a0fd392f1c968704d5f'),
    ('security.workflow_start_tick_v1()','8eb46be517180de7757c1711470faca1'),
    ('security.university_run_start_v1(uuid,text)','938f7ceeacf45fd1e0867a518ee7cb8c'),
    ('security.mdg_write_fence_trg_v1()','65c595fef67e869dbb704fe19fee63e4')) as v(sig,expected)
  loop
    if md5(pg_get_functiondef(f.sig::regprocedure)) <> f.expected then raise exception 's1685 baseline changed: %', f.sig; end if;
  end loop;
end $pre$;

alter table pipeline.module_registry add column canary_field text;
update pipeline.module_registry set canary_field = case module when 'fees' then 'fee' else 'intakes' end where module in ('fees','intakes');
create table pipeline.module_golden_pages (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references catalogue.providers(id),
  module text not null references pipeline.module_registry(module),
  evidence_id uuid not null references pipeline.evidence_artifacts(id),
  evidence_sha256 text not null check (evidence_sha256 ~ '^[0-9a-f]{64}$'),
  fee_year integer not null,
  expected jsonb not null check (jsonb_typeof(expected)='object' and expected ? 'value' and expected->'value' <> 'null'::jsonb and expected->>'status' is not distinct from 'read'),
  reason text not null check (btrim(reason) <> ''),
  held boolean not null default false,
  last_checked_at timestamptz,
  unique(provider_id,module,evidence_id,fee_year)
);
create table pipeline.module_canary_checks (
  run_id uuid primary key references pipeline.university_runs(id),
  specimen uuid not null references pipeline.module_golden_pages(id),
  expected jsonb not null, mapping_version integer, mapping_hash text,
  job_id uuid unique, actual jsonb, outcome text, checked_at timestamptz
);
create index module_canary_checks_specimen_idx on pipeline.module_canary_checks(specimen);
revoke all on pipeline.module_golden_pages, pipeline.module_canary_checks from public,anon,authenticated,service_role;
comment on table pipeline.module_golden_pages is 's1685: reviewed expected C2 field values on a fixed university-owned stored page and target year. Holds are scoped to its university and module.';
create function public.svc_module_golden_page_v1(p_provider uuid,p_module text,p_evidence uuid,p_year integer,p_expected jsonb,p_reason text)
returns uuid language plpgsql security definer set search_path='' as $fn$
declare e pipeline.evidence_artifacts; specimen uuid;
begin
  if p_year is null or p_year not between 2000 and 2200 or not exists(select from pipeline.module_registry m where m.module=p_module and m.canary_field is not null and m.state='active') then raise exception 'Unknown canary module or target year'; end if;
  select * into strict e from pipeline.evidence_artifacts where id=p_evidence and storage_path is not null;
  if pipeline.evidence_provider_v1(e.entity_id,e.metadata,e.id) is distinct from p_provider then raise exception 'Specimen evidence belongs to another provider'; end if;
  insert into pipeline.module_golden_pages(provider_id,module,evidence_id,evidence_sha256,fee_year,expected,reason)
  values(p_provider,p_module,p_evidence,e.content_hash,p_year,p_expected,p_reason)
  on conflict(provider_id,module,evidence_id,fee_year) do update set expected=excluded.expected,reason=excluded.reason
  returning id into specimen;
  return specimen;
end $fn$;
revoke all on function public.svc_module_golden_page_v1(uuid,text,uuid,integer,jsonb,text) from public,anon,authenticated;
grant execute on function public.svc_module_golden_page_v1(uuid,text,uuid,integer,jsonb,text) to service_role;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','canary.cadence_days','Golden page reread interval','Reread each reviewed specimen on this cadence.','number','7',1,90,'days',3532,'Job sizes','security.module_canary_start_v1','D62 drift canary'),
('pipeline','canary.max_open','Concurrent golden page rereads','Maximum unfinished canary runs, separate from ordinary university runs.','number','3',1,100,'runs',3533,'Job sizes','security.module_canary_start_v1','D62 drift canary');
insert into pipeline.workflow_templates(template_key,version,scope_kind,state,cadence_setting,label,reason)
values('module.canary',1,'university','active','canary.cadence_days','Weekly golden page reread','D62 scoped drift check');
insert into pipeline.workflow_stages(template_key,version,seq,stage_kind,max_age) values
('module.canary',1,1,'read','1 day'),('module.canary',1,2,'validate','1 day');
create function security.module_canary_start_v1() returns integer language plpgsql security definer set search_path='' as $fn$
declare tpl pipeline.workflow_templates; g record; run uuid; room integer; opened integer:=0;
begin
  if not pg_try_advisory_xact_lock(hashtext('module.canary.start')) then return 0; end if;
  select * into tpl from pipeline.workflow_templates where template_key='module.canary' and state='active' order by version desc limit 1;
  if not found then return 0; end if;
  select greatest(0,ceil(security.pipeline_num_v1('canary.max_open',3))::int-count(*)::int) into room from pipeline.university_runs
    where template_key=tpl.template_key and state not in ('done','failed','refused');
  for g in select p.* from pipeline.module_golden_pages p
    where not exists(select from pipeline.module_canary_checks c join pipeline.university_runs u on u.id=c.run_id where c.specimen=p.id and
        (u.state not in ('done','failed','refused') or u.started_at>now()-make_interval(days=>ceil(security.pipeline_num_v1(tpl.cadence_setting,7))::int)))
    order by p.last_checked_at nulls first,p.id limit room loop
    insert into pipeline.university_runs(provider_id,trigger,reason,requested_by,build,template_key,template_version,scope_kind,scope_id,stage_seq,next_at,sandbox)
    values(g.provider_id,'scheduled','Golden page reread','workflow-start',(select value#>>'{}' from pipeline.platform_toolset_settings where toolset_key='pipeline' and key='cycle.intended_reader_build'),
      tpl.template_key,tpl.version,'university',g.provider_id,1,now(),true) returning id into run;
    insert into pipeline.module_canary_checks(run_id,specimen,expected) values(run,g.id,g.expected);
    opened:=opened+1;
  end loop;
  return opened;
end $fn$;
revoke all on function security.module_canary_start_v1() from public,anon,authenticated,service_role;
comment on table pipeline.module_canary_checks is 's1685: saved specimen expectation, reader provenance and result for a single sandbox workflow, including operational refusals.';

create function security.module_canary_stage_v1(p_run uuid,p_kind text)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare r pipeline.university_runs; c pipeline.module_canary_checks; g pipeline.module_golden_pages; m pipeline.uni_adapter_mapping_versions;
        reg pipeline.module_registry; obs record; submitted jsonb; v_actual jsonb; verdict text; flag bigint; evidence jsonb; active_version integer;
begin
  select * into strict r from pipeline.university_runs where id=p_run and sandbox and template_key='module.canary';
  select * into strict c from pipeline.module_canary_checks where run_id=p_run for update;
  select * into strict g from pipeline.module_golden_pages where id=c.specimen and provider_id=r.provider_id for update;
  select * into strict reg from pipeline.module_registry where module=g.module;
  select s.active_version into active_version from pipeline.mapping_module_state s where s.provider_id=g.provider_id and s.module=g.module for share;
  if c.checked_at is not null then return jsonb_build_object('status','done','detail',c.outcome); end if;
  if p_kind not in ('read','validate') then raise exception 'Unexpected canary stage'; end if;
  if p_kind='read' and c.job_id is not null then return jsonb_build_object('status','done'); end if;
  if g.expected is distinct from c.expected then
    -- A reviewed correction supersedes this in-flight specimen. An older read cannot clear its hold.
    verdict:='SPECIMEN_REVISED';
  elsif r.build is null or reg.state<>'active' or active_version is null then
    verdict:='NO_ACTIVE_READER_OR_MAPPING';
  elsif not exists(select from pipeline.evidence_artifacts e where e.id=g.evidence_id and e.content_hash=g.evidence_sha256 and e.storage_path is not null
    and pipeline.evidence_provider_v1(e.entity_id,e.metadata,e.id)=g.provider_id) then verdict:='EVIDENCE_CHANGED';
  elsif p_kind='read' then
    select * into strict m from pipeline.uni_adapter_mapping_versions where (provider_id,version)=(g.provider_id,active_version);
    begin
      submitted:=public.svc_ondemand_submit_v1(g.provider_id,replace(reg.reader_route,'-','_'),array[g.evidence_id],'module-canary',m.mapping,g.fee_year,
        'D62 golden specimen '||g.id,'canary-'||p_run);
      if submitted->'jobs'->>0 is null then raise exception 'No golden reader job'; end if;
      update pipeline.module_canary_checks set job_id=(submitted->'jobs'->>0)::uuid,mapping_version=m.version,
        mapping_hash=encode(sha256(convert_to(m.mapping::text,'UTF8')),'hex') where run_id=p_run;
      return jsonb_build_object('status','done','n_in',1,'detail',submitted->'jobs');
    exception when others then verdict:='READER_SUBMISSION_FAILED'; end;
  else
    select c2.*,it.fenced,raw.stored_by_job into obs
      from pipeline.reader_job_c2_v1 c2 join pipeline.reader_job_items it using(job_id,evidence_id,route)
      join pipeline.reader_job_item_results raw using(job_id,evidence_id,route)
      where c2.job_id=c.job_id and c2.evidence_id=g.evidence_id;
    if not found then
      if not exists(select from pipeline.reader_jobs j where j.id=c.job_id and j.state in ('failed','refused','stopped','done'))
        and not exists(select from pipeline.reader_dispatch_queue q where q.job_id=c.job_id and q.state in ('failed','refused'))
        and now()-r.started_at < (select max_age from pipeline.workflow_stages where template_key=r.template_key and version=r.template_version and seq=r.stage_seq)
      then return jsonb_build_object('status','wait','reason','waiting for golden page reader'); end if;
      verdict:='READER_NO_RESULT';
    elsif active_version is distinct from c.mapping_version or r.build is distinct from (select value#>>'{}' from pipeline.platform_toolset_settings where toolset_key='pipeline' and key='cycle.intended_reader_build') then
      verdict:='CONFIGURATION_SUPERSEDED';
    elsif obs.status is distinct from 'ok' or obs.fenced is not true or obs.outcome is distinct from 'new' or obs.stored_by_job is distinct from c.job_id
      or obs.evidence_sha256 is distinct from g.evidence_sha256 or obs.reader_build is distinct from r.build
      or obs.route is distinct from replace(reg.reader_route,'-','_') or obs.mapping_sha256 is distinct from c.mapping_hash then
      verdict:='READER_PROVENANCE_FAILED';
    else
      v_actual:=obs.fields->reg.canary_field;
      -- All reviewed keys must match exactly, including complete arrays, year and basis when supplied.
      verdict:=case when v_actual is not null and not exists(select from jsonb_each(c.expected) k where v_actual->k.key is distinct from k.value)
        then 'PASS' else 'FIELD_DRIFT' end;
    end if;
  end if;
  evidence:=jsonb_build_object('run',p_run,'specimen',g.id,'job',c.job_id,'outcome',verdict);
  if verdict not in ('SPECIMEN_REVISED','CONFIGURATION_SUPERSEDED') then
    update pipeline.module_golden_pages set held=(verdict<>'PASS'),last_checked_at=now() where id=g.id;
    if verdict<>'PASS' then
      perform security.flag_raise_v1('module_canary',g.id::text,g.provider_id,g.module,'golden_page_failure',verdict,'hard','weekly golden page','auto',evidence,g.evidence_sha256,null);
    else
      select id into flag from pipeline.enrichment_flags where entity='module_canary' and entity_key=g.id::text and field=g.module and reason_code='golden_page_failure' and state='raised';
      if found then perform security.flag_release_v1(flag,'weekly golden page','auto','Current golden reread passed',evidence,false); end if;
    end if;
  end if;
  update pipeline.module_canary_checks set checked_at=now(),outcome=verdict,actual=v_actual where run_id=p_run;
  if verdict not in ('PASS','SPECIMEN_REVISED','CONFIGURATION_SUPERSEDED') then
    update pipeline.university_runs set state='failed',ended_at=now() where id=p_run;
    return jsonb_build_object('status','held','n_held',1,'reason',verdict,'detail',evidence);
  end if;
  return jsonb_build_object('status','done','n_out',(verdict='PASS')::int,'n_held',(verdict not in ('PASS','SPECIMEN_REVISED','CONFIGURATION_SUPERSEDED'))::int,'detail',evidence);
end $fn$;
revoke all on function security.module_canary_stage_v1(uuid,text) from public,anon,authenticated,service_role;

alter table pipeline.uni_adapter_mapping_versions add column site_fingerprint jsonb;
comment on column pipeline.uni_adapter_mapping_versions.site_fingerprint is 's1685: first-party platform and template markers from a checksum-verified, owned stored course page. Origin evidence is retained with the markers.';
create index mapping_site_fingerprint_idx on pipeline.uni_adapter_mapping_versions((site_fingerprint->>'platform'),(site_fingerprint->>'template')) where site_fingerprint is not null;
create table pipeline.recipe_trials (
  run_id uuid not null references pipeline.university_runs(id),module text not null references pipeline.module_registry(module),
  evidence_id uuid not null references pipeline.evidence_artifacts(id),source_provider uuid not null, source_version int not null,
  verdict text not null,draft_version int,primary key(run_id,module,source_provider,source_version),
  foreign key(source_provider,source_version) references pipeline.uni_adapter_mapping_versions(provider_id,version)
);
revoke all on pipeline.recipe_trials from public,anon,authenticated,service_role;
create function security.page_site_fingerprint_v1(p_url text,p_scripts jsonb)
returns jsonb language sql immutable set search_path='' as $fn$
  with assets as (
    select case when a ~ '^/[^/]' then a when lower(substring(a from '^https?://([^/?#]+)'))=lower(substring(p_url from '^https?://([^/?#]+)')) then regexp_replace(a,'^https?://[^/]+','') end path
    from jsonb_array_elements_text(case when jsonb_typeof(p_scripts)='array' then p_scripts else '[]'::jsonb end) a
  ), markers as (
    select distinct case when path ~ '^/wp-content/themes/' then 'wordpress' when path ~ '^/(sites/[^/]+/)?themes/custom/' then 'drupal'
      when path ~ '^/_next/static/chunks/pages/' then 'next-pages' end platform,
      coalesce(substring(path from '^/wp-content/themes/([A-Za-z0-9_-]+)/'),
        substring(path from '^/(?:sites/[^/]+/)?themes/custom/([A-Za-z0-9_-]+)/'),
        substring(path from '^/_next/static/chunks/pages/([a-zA-Z0-9/_-]+)\-[a-f0-9]{8,}\.js')) template
    from assets
  ) select case when count(*)=1 then jsonb_build_object('platform',min(platform),'template',min(template)) end
    from markers where platform is not null and template is not null and template not in ('_app','_error','index')
$fn$;
revoke all on function security.page_site_fingerprint_v1(text,jsonb) from public,anon,authenticated,service_role;

-- Resolve a single owned page from the run's bound course population. Only accepted module mappings can supply a recipe.
create function security.workflow_recipe_trial_v1(p_run uuid) returns jsonb language plpgsql security definer set search_path='' as $fn$
declare r pipeline.university_runs; e pipeline.evidence_artifacts; page pipeline.page_script_reads; src record; pattern record; own jsonb; fp jsonb;
        txt text; checks jsonb; v_result jsonb; v_tag text; v_year text; verdict text; saved integer; candidate jsonb;
begin
  select * into strict r from pipeline.university_runs where id=p_run and not sandbox;
  select art.* into e from pipeline.coverage_course_pages cp join catalogue.courses course on course.id=cp.course_id
    join pipeline.evidence_artifacts art on art.id=cp.evidence_id
    where course.provider_id=r.provider_id and course.lifecycle_status='active' and cp.status='bound'
      and art.storage_path is not null and art.mime_type='text/html' and pipeline.evidence_provider_v1(art.entity_id,art.metadata,art.id)=r.provider_id
    order by exists(select from pipeline.mapping_module_qualifications q join pipeline.mapping_module_state s
        on (s.provider_id,s.module,s.active_version)=(q.provider_id,q.module,q.version)
        join pipeline.reader_job_items i on i.job_id=q.job_id and i.evidence_id=art.id and i.status='ok' where s.provider_id=r.provider_id) desc,
      exists(select from pipeline.page_script_reads pr where pr.evidence_id=art.id and pr.state='done' and pr.sha256_matches) desc,
      exists(select from pipeline.reader_job_results rr where rr.evidence_id=art.id and rr.route='page_text_v1' and rr.status='ok') desc,art.id limit 1;
  if e.id is null then return jsonb_build_object('status','no owned sample'); end if;
  select * into page from pipeline.page_script_reads where evidence_id=e.id and storage_path=e.storage_path order by requested_at desc limit 1;
  if page.id is null or (page.state<>'done' and page.requested_at<r.started_at) then
    begin
      perform security.page_scripts_read_v1(e.id,'D62 recipe markers on a stored course page','workflow-plan');
    exception when others then return jsonb_build_object('status','stored script read unavailable','code',sqlstate); end;
    return jsonb_build_object('status','stored script read requested');
  end if;
  if page.state='starting' and now()-page.requested_at<make_interval(mins=>ceil(security.pipeline_num_v1('workflow.wait_minutes',5))::int) then
    return jsonb_build_object('status','stored script read requested');
  end if;
  if page.state<>'done' or page.sha256_matches is not true then return jsonb_build_object('status','no verified markers'); end if;
  fp:=security.page_site_fingerprint_v1(e.source_url,page.scripts);
  if fp is null then return jsonb_build_object('status','no distinctive first-party template'); end if;
  update pipeline.uni_adapter_mapping_versions v set site_fingerprint=fp||jsonb_build_object('evidence',e.id,'sha256',e.content_hash)
    where v.provider_id=r.provider_id and exists(select from pipeline.mapping_module_state s where (s.provider_id,s.active_version)=(v.provider_id,v.version))
      and exists(select from pipeline.mapping_module_qualifications q join pipeline.reader_job_items i on i.job_id=q.job_id
                 where (q.provider_id,q.version)=(v.provider_id,v.version) and i.evidence_id=e.id and i.status='ok')
      and v.site_fingerprint is distinct from fp||jsonb_build_object('evidence',e.id,'sha256',e.content_hash);
  select result.output->>'text' into txt from pipeline.reader_job_results result where result.evidence_id=e.id and result.evidence_sha256=e.content_hash
    and result.route='page_text_v1' and result.status='ok' order by recorded_at desc limit 1;
  if nullif(txt,'') is null then return jsonb_build_object('status','no cached text for a free trial'); end if;
  select v.mapping into own from pipeline.uni_adapter_mapping_versions v where v.provider_id=r.provider_id order by v.version desc limit 1;
  if own is null then return jsonb_build_object('status','no target mapping to extend'); end if;
  v_year:=(extract(year from now() at time zone 'Australia/Sydney')::integer+1)::text;
  for src in select s.module,s.provider_id,s.active_version,v.mapping from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v
    on (v.provider_id,v.version)=(s.provider_id,s.active_version) where s.provider_id<>r.provider_id and v.site_fingerprint @> fp
      and not exists(select from pipeline.mapping_module_state here where here.provider_id=r.provider_id and here.module=s.module and here.active_version is not null)
      and not exists(select from pipeline.recipe_trials t where t.run_id=p_run and t.module=s.module and (t.draft_version is not null or (t.source_provider,t.source_version)=(s.provider_id,s.active_version)))
    order by s.module,s.provider_id,s.active_version loop
    if exists(select from pipeline.recipe_trials t where t.run_id=p_run and t.module=src.module and t.draft_version is not null) then continue; end if;
    checks:='{}'; saved:=null; verdict:='no compatible pattern';
    -- Try only portable extraction expressions. All routing, identity, year policy and hosts stay target-owned.
    for pattern in select key,value from jsonb_each_text(src.mapping->'patterns') where
      (src.module='fees' and key='fee') or (src.module='intakes' and key='intake') loop
      if position('{year}' in pattern.value)=0 then continue; end if;
      begin
        if regexp_match(txt,replace(pattern.value,'{year}',v_year),'i') is not null then checks:=checks||jsonb_build_object(pattern.key,pattern.value); end if;
      exception when invalid_regular_expression then continue; end;
    end loop;
    if checks<>'{}'::jsonb then
      candidate:=jsonb_set(own,'{patterns}',coalesce(own->'patterns','{}')||checks);
      if candidate=own then verdict:='target already has pattern';
      elsif (security.uni_adapter_mapping_check_v1(candidate)->>'ok')::boolean then
        v_tag:='golden-recipe:'||src.provider_id||':'||src.active_version||':'||src.module;
        select version into saved from pipeline.uni_adapter_mapping_versions where provider_id=r.provider_id and source_ref=v_tag and mapping=candidate order by version desc limit 1;
        if saved is null then
          v_result:=security.uni_adapter_mapping_save_v1(r.provider_id,candidate,'draft',null,'D62 free comparison on owned stored evidence '||e.id,v_tag);
          saved:=(v_result->>'version')::integer;
        end if;
        update pipeline.uni_adapter_mapping_versions set site_fingerprint=fp||jsonb_build_object('evidence',e.id,'sha256',e.content_hash) where provider_id=r.provider_id and version=saved;
        verdict:='draft for qualification';
      else verdict:='target mapping validation refused'; end if;
    end if;
    insert into pipeline.recipe_trials values(p_run,src.module,e.id,src.provider_id,src.active_version,verdict,saved) on conflict do nothing;
  end loop;
  return jsonb_build_object('status','checked','trials',(select count(*) from pipeline.recipe_trials where run_id=p_run));
end $fn$;
revoke all on function security.workflow_recipe_trial_v1(uuid) from public,anon,authenticated,service_role;
comment on table pipeline.recipe_trials is 's1685: auditable result of each zero-credit trial of an active source mapping against a target university stored page, and its draft version when compatible.';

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
      a := security.mdg_cycle_c23_readback_v1(v_cycle);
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

CREATE OR REPLACE FUNCTION security.workflow_start_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1679 (D61, COORD-226): job workflow-start: a run per university with an active module whose last run is older than the cadence, at most the
-- open-run limit per country, the order staggered by the university id; the run follows the active university template
declare v_days numeric := security.pipeline_num_v1('workflow.university.cadence_days', 7); v_cap int := ceil(security.pipeline_num_v1('workflow.max_open_runs_per_country', 3))::int;
        v_open int; p record; a jsonb; v_out jsonb := '[]'::jsonb; v_tpl text := 'university.standard'; v_run uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247 workflow start')) then return jsonb_build_object('ok', true, 'skipped', 'another firing is running'); end if;
  perform security.module_canary_start_v1();
  if not exists (select 1 from pipeline.workflow_templates t where t.template_key = v_tpl and t.state = 'active') then return jsonb_build_object('ok', true, 'skipped', 'no active template'); end if;
  for p in select s.provider_id, pr.country_id from (select distinct m.provider_id from pipeline.mapping_module_state m where m.active_version is not null) s
             join catalogue.providers pr on pr.id = s.provider_id
            where not exists (select 1 from pipeline.university_runs u where u.provider_id = s.provider_id and not u.sandbox and u.state not in ('done', 'failed', 'refused'))
              and not exists (select 1 from pipeline.university_runs u where u.provider_id = s.provider_id and not u.sandbox and u.started_at > now() - make_interval(days => ceil(v_days)::int))
            order by md5(s.provider_id::text || to_char(now(), 'YYYYMMDD')) loop
    select count(*) into v_open from pipeline.university_runs u join catalogue.providers x on x.id = u.provider_id
     where not u.sandbox and x.country_id is not distinct from p.country_id and u.state not in ('done', 'failed', 'refused');
    continue when v_open >= v_cap;
    begin
      a := security.university_run_start_v1(p.provider_id, 'scheduled university run (workflow-start, s1679)');
      v_run := coalesce((a->>'run_id')::uuid, (a->>'run')::uuid, (a->>'id')::uuid);
      if v_run is not null then
        update pipeline.university_runs set trigger = 'scheduled' where id = v_run;
        perform security.workflow_attach_v1(v_run, v_tpl, 'scheduled (workflow-start)');
      end if;
      v_out := v_out || jsonb_build_object('provider', p.provider_id, 'run', v_run);
    exception when others then
      v_out := v_out || jsonb_build_object('provider', p.provider_id, 'refused', left(sqlerrm, 200));
    end;
  end loop;
  return jsonb_build_object('ok', true, 'started', v_out);
end $function$;

CREATE OR REPLACE FUNCTION security.university_run_start_v1(p_provider uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_run uuid := gen_random_uuid(); v_mods jsonb := '{}'::jsonb; m text; v int; v_build text; v_web text; v_pat text; v_disc jsonb;
        v_paths text[] := '{}'; v_hosts text[]; h text; pth text; v_maps jsonb := '[]'::jsonb; v_m jsonb; v_gate jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select lower(regexp_replace(regexp_replace(coalesce(p.website, ''), '^https?://', '', 'i'), '^www\.|[/:?#].*$', '', 'g')) into v_web from catalogue.providers p where p.id = p_provider;
  if v_web is null then raise exception 'INVALID_INPUT: no such provider' using errcode = '22023'; end if;
  -- s1658: a new run supersedes an open run that has fetched nothing yet ('mapping' or 'planned')
  update pipeline.university_runs r set state = 'failed', ended_at = now(), report = r.report || jsonb_build_object('stop', 'SUPERSEDED by run ' || v_run)
   where r.provider_id = p_provider and not r.sandbox and r.state in ('mapping', 'planned');
  if exists (select 1 from pipeline.university_runs r where r.provider_id = p_provider and not r.sandbox and r.state in ('fetching', 'reading', 'admitting')
               and r.started_at > now() - interval '1 day') then  -- fixed: a run older than a day no longer holds the university
    raise exception 'INVALID_INPUT: a run of this university is in progress' using errcode = '22023';
  end if;
  v_build := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
  foreach m in array array['link', 'fees', 'intakes', 'english', 'entry', 'description', 'scholarships'] loop
    v := null;
    select s.active_version into v from pipeline.mapping_module_state s where s.provider_id = p_provider and s.module = m;
    v_mods := v_mods || jsonb_build_object(m, coalesce(to_jsonb(v), to_jsonb('no mapping'::text)));
  end loop;
  -- s1657: the course area from the active fees or intakes mapping: discovery.include_paths, else the literal path prefix of url_pattern
  select x.mapping->>'url_pattern', x.mapping->'discovery' into v_pat, v_disc from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions x on x.provider_id = s.provider_id and x.version = s.active_version
   where s.provider_id = p_provider and s.module in ('fees', 'intakes') and s.active_version is not null order by s.module limit 1;
  if jsonb_typeof(v_disc->'include_paths') = 'array' then
    v_paths := array(select distinct p from jsonb_array_elements_text(v_disc->'include_paths') p where p ~ '^/[A-Za-z0-9/_.-]*$');
  elsif v_pat is not null then
    pth := substring(replace(v_pat, '\.', '.') from '^[^/]*(/[A-Za-z0-9_/-]*)');  -- the literal part after the host, up to the first pattern sign
    pth := substring(coalesce(pth, '') from '^(.*/)');
    if coalesce(pth, '/') <> '/' then v_paths := array[pth]; end if;
  end if;
  v_hosts := array[v_web] || array(select x.domain from pipeline.provider_extra_domains x where x.provider_id = p_provider and x.state = 'approved' order by x.domain);
  insert into pipeline.university_runs (id, provider_id, trigger, reason, build, mapping_versions, state, requested_by, report)
  values (v_run, p_provider, 'on_demand', btrim(p_reason), v_build, v_mods, 'mapping', coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user),
          jsonb_build_object('hosts', to_jsonb(v_hosts), 'course_paths', to_jsonb(v_paths)));
  -- s1659 (D58, COORD-198): each linked course's own bound address (proven by C53) is in the plan, on the provider's hosts and inside the pattern
  with b as (select distinct on (g.course_id) g.course_id, e.id evidence_id, regexp_replace(e.source_url, '#.*$', '') url, e.content_hash
               from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e on e.id = g.evidence_id join catalogue.courses c on c.id = g.course_id
              where c.provider_id = p_provider and c.lifecycle_status = 'active' and g.status = 'bound' and e.storage_path is not null
              order by g.course_id, g.bound_at desc nulls last),
       ok as (select b.* from b
               where exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) ph(v)
                              where lower(substring(b.url from '^https?://([^/?#:]+)')) = ph.v or lower(substring(b.url from '^https?://([^/?#:]+)')) like '%.' || ph.v)
                 and (v_pat is null or b.url ~* v_pat)),
       ins as (insert into pipeline.university_fetch_plans (provider_id, url, kind, course_id, match_by, evidence_id, last_sha256, state)
               select distinct on (ok.url) p_provider, ok.url, 'course', ok.course_id, null, ok.evidence_id, ok.content_hash, 'stored' from ok order by ok.url, ok.course_id  -- one row per address
               on conflict (provider_id, url) do update set course_id = coalesce(pipeline.university_fetch_plans.course_id, excluded.course_id),
                                                         evidence_id = coalesce(pipeline.university_fetch_plans.evidence_id, excluded.evidence_id), updated_at = now()
               returning 1)
  insert into pipeline.university_run_steps (run_id, step, n_in, n_out, detail)
  select v_run, 'plan', (select count(*) from b), (select count(*) from ins), jsonb_build_object('bound_links', true, 'method', 'plan_fetch_extract');
  -- every host from its root, and the website again from each course-area path (one credit each)
  foreach h in array v_hosts loop
    begin
      v_m := security.ondemand_site_map_v2(p_provider, h, null, 'university run ' || v_run || ': ' || btrim(p_reason), 'claude_session', v_run);
    exception when sqlstate '22023' then v_m := jsonb_build_object('state', 'refused', 'refused', sqlerrm, 'host', h); end;
    v_maps := v_maps || jsonb_build_array(v_m);
  end loop;
  foreach pth in array v_paths loop
    v_m := security.ondemand_site_map_v2(p_provider, v_web, array[pth], 'university run ' || v_run || ' course area ' || pth || ': ' || btrim(p_reason), 'claude_session', v_run);
    v_maps := v_maps || jsonb_build_array(v_m);
  end loop;
  -- a reused map belongs to its earlier run; this run records it and the gate decides when nothing is waiting
  update pipeline.university_runs set report = report || jsonb_build_object('maps', v_maps) where id = v_run;
  if not exists (select 1 from jsonb_array_elements(v_maps) x where x->>'state' = 'starting' and not coalesce((x->>'reused')::boolean, false)) then
    v_gate := security.university_run_plan_gate_v1(v_run);
  end if;
  return jsonb_build_object('run', v_run, 'modules', v_mods, 'build', v_build, 'hosts', to_jsonb(v_hosts), 'course_paths', to_jsonb(v_paths), 'maps', v_maps, 'gate', v_gate);
end $function$;

CREATE OR REPLACE FUNCTION security.mdg_write_fence_trg_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1538: one owner writes a course's intakes or fees at a time (s1533 generation fence)
-- s1564: in a governed transaction every write presents its course's claim (UNFENCED_GOVERNED_WRITE otherwise); other writes as before
declare v_course uuid := coalesce(new.course_id, old.course_id);
        v_key text := security.mdg_fence_key_v1(v_course, case tg_table_name when 'course_intakes' then 'intakes' else 'fees' end);
        v_claims jsonb := nullif(current_setting('mdg.claims', true), '')::jsonb; v_mine jsonb; r pipeline.work_resource_claims%rowtype;
        v_governed boolean := coalesce(current_setting('mdg.governed', true), '') = 'on';
        g record;
begin
  -- Serialise an enrolled specimen's drift decision with in-flight canonical writes.
  for g in select p.held from pipeline.module_golden_pages p
    join catalogue.courses c on c.provider_id=p.provider_id
    where c.id=any(array[old.course_id,new.course_id]) and p.module=(case tg_table_name when 'course_intakes' then 'intakes' else 'fees' end)
    order by p.id for share of p loop
    if g.held then raise exception 'GOLDEN_PAGE_HOLD: % %',tg_table_name,v_course using errcode='P0001'; end if;
  end loop;
  v_mine := v_claims -> v_key;
  select * into r from pipeline.work_resource_claims x where x.resource_key = v_key;
  if v_mine is not null then
    if r.resource_key is null or r.state <> 'active' or r.claim_id::text is distinct from v_mine->>'claim_id'
       or r.generation <> (v_mine->>'generation')::bigint or r.lease_until <= clock_timestamp() then
      insert into pipeline.mdg_fence_events (resource_key, event, holder_owner, holder_generation, presented, table_name, op)
      values (v_key, 'stale_claim', r.owner, r.generation, v_mine, tg_table_name, tg_op);
      raise exception 'STALE_CLAIM: % (generation %, held now at %)', v_key, v_mine->>'generation', r.generation using errcode = 'P0001';
    end if;
  elsif v_governed then
    raise exception 'UNFENCED_GOVERNED_WRITE: % (governed work writes only courses it claimed)', v_key using errcode = 'P0001';
  elsif r.resource_key is not null and r.state = 'active' and r.lease_until > clock_timestamp() then
    insert into pipeline.mdg_fence_events (resource_key, event, holder_owner, holder_generation, presented, table_name, op)
    values (v_key, 'fenced', r.owner, r.generation, null, tg_table_name, tg_op);
    return null;  -- not written while another owner holds it, as for a manual lock
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $function$;

insert into pipeline.release_records(release,migration_version,functions)
select 's1685','20261213117000',jsonb_object_agg(signature,md5(pg_get_functiondef(signature::regprocedure))) from unnest(array[
'public.svc_module_golden_page_v1(uuid,text,uuid,integer,jsonb,text)','security.module_canary_start_v1()','security.module_canary_stage_v1(uuid,text)',
'security.workflow_stage_v1(uuid,text,jsonb)','security.workflow_start_tick_v1()','security.university_run_start_v1(uuid,text)','security.mdg_write_fence_trg_v1()', 'security.page_site_fingerprint_v1(text,jsonb)', 'security.workflow_recipe_trial_v1(uuid)']) signature;
-- Run only in the rolled-back rehearsal. The callback fixture never submits a reader job or changes a catalogue record.
do $cases$
declare
  example record; v_specimen uuid; r uuid; j uuid:=gen_random_uuid(); answer jsonb; failed boolean:=false; n int;
  stamp text:='s1685-rollback-'||txid_current()::text; intended text; compare jsonb;
begin
  if security.page_site_fingerprint_v1('https://example.edu/course','["https://cdn.invalid/wp-content/themes/other/main.js","//cdn.invalid/theme.js"]') is not null
    or security.page_site_fingerprint_v1('https://example.edu/course','["/themes/custom/t/a.js","/themes/custom/u/b.js"]') is not null
    or security.page_site_fingerprint_v1('https://example.edu/course','["/wp-content/themes/study/main.js","https://example.edu/wp-content/themes/study/other.js"]') is distinct from '{"platform":"wordpress","template":"study"}'::jsonb
  then raise exception 'template markers did not isolate the first-party template'; end if;
  select s.provider_id,s.active_version,e.id eid,e.content_hash sha, c.id course_id, encode(sha256(convert_to(m.mapping::text,'UTF8')),'hex') mh into strict example
    from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions m on (s.provider_id,s.active_version)=(m.provider_id,m.version)
    join catalogue.courses c on c.provider_id=s.provider_id join pipeline.evidence_artifacts e on e.entity_id=c.id
    where s.module='fees' and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' limit 1;
  compare:='{"status":"read","value":12345}';
  v_specimen:=public.svc_module_golden_page_v1(example.provider_id,'fees',example.eid,2027,compare,'Rollback fixture');
  begin
    perform public.svc_module_golden_page_v1(gen_random_uuid(),'fees',example.eid,2027,compare,'Wrong university');
    raise exception 'foreign evidence accepted';
  exception when others then if sqlerrm<>'Specimen evidence belongs to another provider' then raise; end if; end;
  perform security.module_canary_start_v1();
  perform security.module_canary_start_v1();
  select count(*),min(run_id::text)::uuid into n,r from pipeline.module_canary_checks where module_canary_checks.specimen=v_specimen;
  if n<>1 then raise exception 'Expected one sandbox run, got %',n; end if;
  select build into intended from pipeline.university_runs where id=r and sandbox;
  insert into pipeline.reader_jobs(id,route,reader_version,slot,items_total,state,requested_by,reason) values(j,'fields_v1',stamp,'reader-01',1,'done',stamp,stamp);
  insert into pipeline.reader_job_manifests(job_id,route,domains,reader_version,mappings,items,items_count,settings_json_sha256)
   values(j,'fields_v1',array['fees'],stamp,jsonb_build_array(jsonb_build_object('provider_id',example.provider_id,'mapping_sha256',example.mh,'mapping_version',example.active_version)),
     jsonb_build_array(jsonb_build_object('evidence_id',example.eid,'sha256',example.sha)),1,repeat('1',64));
  insert into pipeline.reader_job_results(evidence_id,route,reader_version,job_id,status,output,evidence_sha256,reader_build)
    values(example.eid,'fields_v1',stamp,j,'ok','{"fee":{"amount":12000}}',example.sha,intended);
  insert into pipeline.reader_job_items(job_id,evidence_id,route,result_reader_version,outcome,status,fenced) values(j,example.eid,'fields_v1',stamp,'new','ok',true);
  update pipeline.module_canary_checks set job_id=j,mapping_version=example.active_version,mapping_hash=example.mh where run_id=r;
  answer:=security.module_canary_stage_v1(r,'validate');
  if answer->>'reason' is distinct from 'FIELD_DRIFT' or not exists(select from pipeline.module_golden_pages where id=v_specimen and held)
    or not exists(select from pipeline.enrichment_flags where entity_key=v_specimen::text and state='raised')
    or not exists(select from pipeline.university_runs where id=r and state='failed')
  then raise exception 'No scoped operational hold for a verified mismatch: %', answer; end if;
  create temporary table canary_fence_probe(course_id uuid);
  create trigger verify_golden_fence before insert on canary_fence_probe for each row execute function security.mdg_write_fence_trg_v1();
  begin
    insert into canary_fence_probe values(example.course_id);
  exception when others then if sqlerrm not like 'GOLDEN_PAGE_HOLD:%' then raise; end if; failed:=true; end;
  if not failed then raise exception 'In-flight writer missed the hold'; end if;
  -- A different university can still write.
  insert into canary_fence_probe select id from catalogue.courses where provider_id<>example.provider_id limit 1;
  if (select count(*) from canary_fence_probe)<>1 then raise exception 'Hold escaped its university'; end if;
  -- A successful subsequent specimen releases this hold only after a fresh matching result.
  update pipeline.module_canary_checks set checked_at=null,outcome=null where run_id=r;
  update pipeline.reader_job_results set output='{"fee":{"amount":12345}}' where job_id=j;
  update pipeline.university_runs set state='reading',ended_at=null where id=r;
  answer:=security.module_canary_stage_v1(r,'validate');
  if answer->'detail'->>'outcome' is distinct from 'PASS' or exists(select from pipeline.module_golden_pages where id=v_specimen and held)
    or exists(select from pipeline.enrichment_flags where entity_key=v_specimen::text and state='raised') then raise exception 'Passing reread did not release its specimen: %',answer; end if;
  update pipeline.module_canary_checks set checked_at=null,outcome=null where run_id=r;
  update pipeline.reader_job_items set outcome='reused' where job_id=j;
  answer:=security.module_canary_stage_v1(r,'validate');
  if answer->>'reason' is distinct from 'READER_PROVENANCE_FAILED' then raise exception 'A cached result was accepted: %',answer; end if;
end $cases$;
