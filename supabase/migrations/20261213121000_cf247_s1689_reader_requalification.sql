-- CF-247 s1689. D60 reader requalification and verified evidence for C79, C83, FIB-028 and FIB-037.
-- Replaces: security.uni_adapter_mapping_check_v1(jsonb), security.reader_build_confirm_v1(text,text).
-- Retires: nothing.
do $pre$
declare old text:=pg_get_functiondef('security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure);
        clause text:=$needle$if coalesce(x->>'source', '') not in ('text', 'url', 'page_label') then v_err := v_err || 'year_context: source is text, url or page_label'::text;$needle$;
begin
  if md5(old)<>'b47580e1168088a4cecbb2754b935605' or position(clause in old)=0 then raise exception 's1689 mapping validator baseline changed'; end if;
  execute replace(old,clause,$new$if coalesce(x->>'source','') not in ('text','url','page_label','site_page') then v_err:=v_err || 'year_context: unknown source'::text;
        elsif x->>'source'='site_page' and (coalesce(x->>'evidence_id','') !~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'
          or coalesce(x->>'sha256','') !~ '^[a-f0-9]{64}$' or length(btrim(coalesce(x->>'quote',''))) = 0)
          then v_err:=v_err || 'site_page requires stored evidence ID, sha256 and exact printed fee-year context'::text;$new$);
end $pre$;

-- The nonce-authenticated dispatcher supplies the provider and mapping for each owned item. It requests one bundle per provider.
create function public.svc_reader_provider_context_v1(p_provider uuid,p_mapping jsonb) returns jsonb
language sql stable security definer set search_path='' as $fn$
  with hosts as (select security.provider_hosts_v1(p_provider) as names), proofs as (
    select distinct jsonb_build_object('evidence_id',e.id,'sha256',e.content_hash,'source_url',e.source_url,'quote',spec->>'quote') proof
    from hosts cross join lateral jsonb_array_elements(case when jsonb_typeof(p_mapping->'year_context')='array' then p_mapping->'year_context' else '[]'::jsonb end) spec
    join pipeline.evidence_artifacts e on e.id=case when spec->>'evidence_id' ~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$' then (spec->>'evidence_id')::uuid end
    cross join lateral (select lower(substring(e.source_url from '^https?://([a-zA-Z0-9.-]+)(?::[0-9]+)?(?:/|[?#]|$)')) name) host
    where spec->>'source'='site_page' and e.storage_path is not null and e.content_hash=spec->>'sha256'
      and pipeline.evidence_provider_v1(e.entity_id,e.metadata,e.id)=p_provider and exists(select from unnest(hosts.names) h where host.name=h or host.name like '%.'||h)
      and nullif(btrim(spec->>'quote'),'') is not null and exists(select from pipeline.reader_job_results rr where rr.evidence_id=e.id and rr.evidence_sha256=e.content_hash
        and rr.route='page_text_v1' and rr.status='ok' and strpos(rr.output->>'text',spec->>'quote')>0))
  select jsonb_build_object('provider_hosts',to_jsonb(h.names),'site_years',coalesce((select jsonb_agg(proof) from proofs),'[]')) from hosts h;
$fn$;
revoke all on function public.svc_reader_provider_context_v1(uuid,jsonb) from public,anon,authenticated;
grant execute on function public.svc_reader_provider_context_v1(uuid,jsonb) to service_role;
-- Keep the evidence and diagnostic results for every active module, including failed and superseded trials.
create table pipeline.reader_build_trials (
  id uuid primary key default gen_random_uuid(),run_id uuid unique references pipeline.university_runs(id), candidate text not null check(candidate~'^[0-9a-f]{12}$'),
  prior_build text not null,year integer not null,reason text not null,requested_by text not null,
  state text not null default 'running' check(state in ('running','held','switched')),started_at timestamptz not null default now(),ended_at timestamptz,summary jsonb
);
create unique index reader_build_one_running on pipeline.reader_build_trials(state) where state='running';
create table pipeline.reader_build_trial_modules (
  trial_id uuid not null references pipeline.reader_build_trials(id),provider_id uuid not null,module text not null,version integer not null,
  mapping_sha256 text not null,baseline_year integer not null,baseline jsonb not null,job_id uuid unique,result jsonb,
  primary key(trial_id,provider_id,module),foreign key(provider_id,version) references pipeline.uni_adapter_mapping_versions(provider_id,version)
);
create table pipeline.reader_job_transports (job_id uuid primary key, versioned_build text check(versioned_build~'^[0-9a-f]{12}$'),bound_at timestamptz not null default now());
comment on table pipeline.reader_build_trials is 'D60 candidate builds, the prior intended build and the outcome of the complete requalification workflow.';
comment on table pipeline.reader_build_trial_modules is 'D60 snapshot of the active module version, admitted evidence cohort, comparison year, candidate job and result.';
comment on table pipeline.reader_job_transports is 'Immutable pool selection for each dispatched job, used again on probes and restarts after a build change.';
revoke all on pipeline.reader_build_trials,pipeline.reader_build_trial_modules,pipeline.reader_job_transports from public,anon,authenticated,service_role;

create function public.svc_reader_transport_v1(p_job uuid,p_action text) returns jsonb language plpgsql security definer set search_path='' as $fn$
declare build text; label text;
begin
  if p_action not in ('dispatch','restart','probe') or p_job is null then raise exception 'Unknown reader transport request'; end if;
  if p_action='dispatch' then
    select coalesce((select reader_version from pipeline.reader_submissions where job_id=p_job),
                    (select reader_version from pipeline.reader_jobs where id=p_job)) into label;
    select t.candidate into build from pipeline.reader_build_trial_modules m join pipeline.reader_build_trials t on t.id=m.trial_id where m.job_id=p_job;
    if build is null then
      -- An ordinary explicit pin stays on its previously released pool. Unpinned jobs take the current intended build.
      select t.candidate into build from pipeline.reader_build_trials t where t.state='switched'
        and t.candidate=coalesce(substring(label from '@([a-f0-9]{12})$'),(security.reader_build_intended_v1()->>'build')) order by ended_at desc limit 1;
    end if;
    insert into pipeline.reader_job_transports(job_id,versioned_build) values(p_job,build) on conflict do nothing;
  end if;
  select versioned_build into build from pipeline.reader_job_transports where job_id=p_job;
  return jsonb_build_object('versioned_build',build);
end $fn$;
revoke all on function public.svc_reader_transport_v1(uuid,text) from public,anon,authenticated;
grant execute on function public.svc_reader_transport_v1(uuid,text) to service_role;

create function security.reader_build_baseline_v1(provider uuid,mod text,yr int) returns jsonb language sql stable set search_path='' as $fn$
  with baseline as (
    select f.id::text as key,f.evidence_id eid,jsonb_build_array(f.course_id,f.amount,f.currency_code,f.basis,f.load_basis,f.fee_year) vals from catalogue.course_fees f
      join catalogue.courses c on c.id=f.course_id where mod='fees' and c.provider_id=provider and c.lifecycle_status='active' and f.status='active' and f.fee_year=yr
      and f.audience='international' and f.fee_type='provider_current_tuition' and f.basis is distinct from 'registered_total_course'
    union all select i.id::text,i.evidence_id,jsonb_build_array(i.course_id,i.intake_year,i.intake_label,i.start_date,i.campus_id) from catalogue.course_intakes i join catalogue.courses c on c.id=i.course_id
      where mod='intakes' and c.provider_id=provider and c.lifecycle_status='active' and i.status='active' and i.intake_year=yr
    union all select b.subject_key,b.evidence_id,b.expected||jsonb_build_object('receipt',b.receipt_id)
      from pipeline.english_comparison_baselines b where mod='english' and b.provider_id=provider
    union all select distinct_cases.id::text,distinct_cases.evidence_id,distinct_cases.expected||jsonb_build_object('receipt',distinct_cases.receipt_id,'entry_run',distinct_cases.expected->'run_id') from (
      select distinct on (subject_key,evidence_id) * from pipeline.module_comparison_cases where provider_id=provider and module=mod
       and mod in ('entry','scholarships') order by subject_key,evidence_id,id desc) distinct_cases)
  select jsonb_build_object('rows',count(*),'missing',count(*) filter(where e.storage_path is null or e.content_hash is null or e.content_hash !~ '^[0-9a-f]{64}$'),
    'ids',coalesce(jsonb_agg(distinct eid order by eid) filter(where eid is not null),'[]'),
    'sha256',encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(b.key,eid,e.content_hash,vals) order by b.key)::text,'[]'),'UTF8')),'hex'))
   from baseline b left join pipeline.evidence_artifacts e on e.id=b.eid;
$fn$;
revoke all on function security.reader_build_baseline_v1(uuid,text,int) from public,anon,authenticated,service_role;

-- A nominated build runs in a dedicated Worker. Initiation records the service or signed operator, and does not change production.
create function public.svc_reader_build_trial_v1(p_build text,p_reason text) returns jsonb language plpgsql security definer set search_path='' as $fn$
declare t pipeline.reader_build_trials; provider uuid; work uuid; yr int; prior text; who text;
begin
  if (coalesce(auth.role(),'')<>'service_role' and (auth.uid() is null or coalesce(security.current_role_rank(),0)<6)) then raise exception 'Signed Platform Admin or deployment service required' using errcode='42501'; end if;
  if p_build is null or p_build !~ '^[0-9a-f]{12}$' or nullif(btrim(p_reason),'') is null then raise exception 'Candidate hash and reason required'; end if;
  perform pg_advisory_xact_lock(hashtext('reader-build-trial'));
  select * into t from pipeline.reader_build_trials where candidate=p_build and reason=p_reason order by started_at desc limit 1;
  if found then return jsonb_build_object('run',t.run_id,'candidate',t.candidate,'state',t.state,'existing',true); end if;
  update pipeline.reader_build_trials t0 set state='held',ended_at=now(),summary=jsonb_build_object('reason','Workflow ended before the complete roster passed')
    from pipeline.university_runs u where t0.state='running' and u.id=t0.run_id and u.state in ('failed','refused','done');
  prior:=security.reader_build_intended_v1()->>'build';
  if prior is null or prior=p_build then return jsonb_build_object('refused','Cannot trial current or unconfirmed build'); end if;
  select * into t from pipeline.reader_build_trials where state='running';
  if found then return jsonb_build_object('run',t.run_id,'candidate',t.candidate,'existing',true); end if;
  lock table pipeline.mapping_module_state in share mode;
  select min(s.provider_id::text)::uuid into provider from pipeline.mapping_module_state s where s.active_version is not null;
  if provider is null then return jsonb_build_object('refused','No active module roster'); end if;
  who:=coalesce(auth.uid()::text,auth.role()); yr:=extract(year from now() at time zone 'Australia/Sydney')::int+security.pipeline_num_v1('gates.fee_year_ahead',1)::int;
  insert into pipeline.reader_build_trials(candidate,prior_build,year,requested_by,reason) values(p_build,prior,yr,who,p_reason) returning * into t;
  insert into pipeline.reader_build_trial_modules(trial_id,provider_id,module,version,mapping_sha256,baseline_year,baseline)
    select t.id,s.provider_id,s.module,s.active_version,encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex'),coalesce(mf.fee_year,yr),security.reader_build_baseline_v1(s.provider_id,s.module,coalesce(mf.fee_year,yr))
    from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on (v.provider_id,v.version)=(s.provider_id,s.active_version)
    left join lateral (select q.job_id from pipeline.mapping_module_qualifications q where (q.provider_id,q.module,q.version)=(s.provider_id,s.module,s.active_version)
      and q.reader_build=prior order by q.saved_at desc,q.id desc limit 1) last_q on true
    left join pipeline.reader_job_manifests mf on mf.job_id=coalesce(last_q.job_id,nullif(coalesce(v.qualification#>>'{against_admitted,job}',v.qualification#>>'{against_pilot,job}'),'')::uuid)
    where s.active_version is not null;
  insert into pipeline.university_runs(provider_id,trigger,reason,requested_by,template_key,template_version,scope_kind,scope_id,stage_seq,next_at,sandbox,build)
    values(provider,'on_demand',p_reason,who,'reader.build',1,'source',t.id,1,now(),true,p_build) returning id into work;
  update pipeline.reader_build_trials set run_id=work where id=t.id;
  return jsonb_build_object('run',work,'trial',t.id,'candidate',p_build,'modules',(select count(*) from pipeline.reader_build_trial_modules where trial_id=t.id));
end $fn$;
revoke all on function public.svc_reader_build_trial_v1(text,text) from public,anon;
grant execute on function public.svc_reader_build_trial_v1(text,text) to service_role,authenticated;

create function security.reader_build_module_v1(t pipeline.reader_build_trials,m pipeline.reader_build_trial_modules) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare ids uuid[]; job uuid; j pipeline.reader_jobs; spec jsonb; a jsonb; proof jsonb; chosen text; agr numeric; cov numeric; total int;
begin
  if m.baseline is distinct from security.reader_build_baseline_v1(m.provider_id,m.module,m.baseline_year) then return jsonb_build_object('passed',false,'reason','Admitted baseline changed'); end if;
  select mapping into spec from pipeline.uni_adapter_mapping_versions where provider_id=m.provider_id and version=m.version and state in ('active','qualified')
    and encode(sha256(convert_to(mapping::text,'UTF8')),'hex')=m.mapping_sha256;
  if spec is null then return jsonb_build_object('passed',false,'reason','Active mapping changed'); end if;
  select array_agg(x::uuid order by x) into ids from jsonb_array_elements_text(m.baseline->'ids') x;
  if ids is null or (m.baseline->>'missing')::int>0 then return jsonb_build_object('passed',false,'reason','Missing independently admitted evidence'); end if;
  if m.job_id is null then
    if cardinality(ids)>security.pipeline_num_v1('cloudflare_reader.job_items_max',2000) then return jsonb_build_object('passed',false,'reason','Complete cohort exceeds reader capacity','pages',cardinality(ids)); end if;
    if m.module in ('fees','intakes') then
      a:=public.svc_ondemand_submit_v1(m.provider_id,'fields_v1',ids,'reader-build',spec,m.baseline_year,t.reason,'d60-'||gen_random_uuid()||'@'||t.candidate);
    else
      a:=public.svc_module_compare_submit_v1(m.provider_id,m.version,m.module,t.reason);
    end if;
    job:=(a#>>'{jobs,0}')::uuid;
    if job is null or jsonb_array_length(a->'jobs')<>1 then return jsonb_build_object('passed',false,'reason','Reader submission refused','response',a); end if;
    update pipeline.reader_build_trial_modules set job_id=job where (trial_id,provider_id,module)=(m.trial_id,m.provider_id,m.module);
    return null;
  end if;
  select * into j from pipeline.reader_jobs where id=m.job_id;
  if not found or j.state in ('queued','open','running') then return null; end if;
  if j.state<>'done' or j.reader_build is distinct from t.candidate or exists(select from unnest(ids) eid where not exists(
    select from pipeline.reader_job_item_results o join pipeline.reader_job_items i using(job_id,evidence_id,route)
    join pipeline.evidence_artifacts e on e.id=o.evidence_id and e.content_hash=o.evidence_sha256
    where o.job_id=j.id and o.evidence_id=eid and i.fenced and o.status='ok' and o.reader_build=t.candidate and o.stored_by_job=j.id and o.outcome='new'))
    then return jsonb_build_object('passed',false,'reason','Missing fresh fenced candidate results','job',m.job_id); end if;
  chosen:=case m.module when 'fees' then 'admitted' when 'intakes' then 'admitted_subset' else m.module end;
  -- Use the production qualifier but roll back its optional saves. A failed trial cannot replace an activation's current qualification.
  begin
    proof:=security.uni_adapter_mapping_qualify_v2(m.provider_id,m.version,j.id,t.reason,chosen);
    raise exception using errcode='Z1689', message='roll back trial qualifier writes';
  exception when sqlstate 'Z1689' then null; end;
  if m.module='fees' then
    agr:=(proof->>'fee_agree')::numeric/nullif((proof->>'fee_agree')::int+(proof->>'fee_disagree')::int+(proof->>'fee_period_disagree')::int,0);
    cov:=(proof->>'fee_agree')::numeric/(m.baseline->>'rows')::int;
  elsif m.module='intakes' then
    agr:=(proof#>>'{subset,matched_rows}')::numeric/nullif((proof#>>'{subset,admitted_rows}')::int,0);
    cov:=(proof#>>'{subset,matched_rows}')::numeric/(m.baseline->>'rows')::int;
    if exists(select from jsonb_array_elements(proof->'sample') x where x->>'verdict' not in ('ok','ok_calendar')) then agr:=null; end if;
  else agr:=(proof->>'agreement')::numeric; cov:=(proof->>'coverage')::numeric;
  end if;
  return jsonb_build_object('passed',coalesce(agr>=security.pipeline_num_v1('mapping.activate_min_agree',0.95) and cov>=security.pipeline_num_v1('mapping.activate_min_coverage',0.9)
    and case when m.module in ('fees','intakes') then proof->'modules_passed' ? m.module else proof->'passed'='true'::jsonb end,false),
    'agreement',agr,'coverage',cov,'job',j.id,'reader_build',j.reader_build,'qualification',proof-'saved','settings_sha256',j.settings_sha256);
end $fn$;
revoke all on function security.reader_build_module_v1(pipeline.reader_build_trials,pipeline.reader_build_trial_modules) from public,anon,authenticated,service_role;

create function security.reader_requalify_stage_v1(work uuid,kind text,config jsonb) returns jsonb language plpgsql security definer set search_path='' as $fn$
declare t pipeline.reader_build_trials; m pipeline.reader_build_trial_modules; res jsonb; fails jsonb; stale boolean; slots int; conf bigint;
begin
  select t0.* into strict t from pipeline.reader_build_trials t0 join pipeline.university_runs u on u.id=t0.run_id
    where u.id=work and u.sandbox and u.template_key='reader.build' and u.build=t0.candidate and u.scope_id=t0.id and kind='requalify' for update of t0;
  if t.state<>'running' then return jsonb_build_object('status',case when t.state='switched' then 'done' else 'held' end,'detail',t.summary); end if;
  slots:=security.pipeline_num_v1('batch.reader_dispatch',16)::int;
  for m in select * from pipeline.reader_build_trial_modules where trial_id=t.id and result is null order by (job_id is null),provider_id,module loop
    if m.job_id is null and slots<=0 then continue; end if;
    begin
      res:=security.reader_build_module_v1(t,m);
    exception when others then res:=jsonb_build_object('passed',false,'reason',left(sqlerrm,240),'code',sqlstate); end;
    if m.job_id is null then slots:=slots-1; end if;
    if res is not null then update pipeline.reader_build_trial_modules set result=res where (trial_id,provider_id,module)=(m.trial_id,m.provider_id,m.module); end if;
  end loop;
  if exists(select from pipeline.reader_build_trial_modules where trial_id=t.id and result is null) then
    if now()-t.started_at<(select max_age from pipeline.workflow_stages where template_key='reader.build' and version=1 and seq=1) then
      return jsonb_build_object('status','wait','reason','Reading every active module on the candidate'); end if;
    update pipeline.reader_build_trial_modules set result='{"passed":false,"reason":"Candidate read timed out"}' where trial_id=t.id and result is null;
  end if;
  select jsonb_agg(jsonb_build_object('provider',provider_id,'module',module,'version',version,'proof',result) order by provider_id,module) into fails
    from pipeline.reader_build_trial_modules where trial_id=t.id and result->'passed' is distinct from 'true'::jsonb;
  if fails is null then
    -- Freeze the roster and baseline only for the final compare-and-switch transaction.
    lock table pipeline.mapping_module_state,pipeline.uni_adapter_mapping_versions,pipeline.module_comparison_cases,pipeline.evidence_artifacts,
      catalogue.courses,catalogue.course_fees,catalogue.course_intakes in share mode nowait;
    perform 1 from pipeline.platform_toolset_settings where toolset_key='pipeline' and key='cycle.intended_reader_build' for update;
    select exists(select from (select provider_id,module,active_version from pipeline.mapping_module_state where active_version is not null) s
       full join (select * from pipeline.reader_build_trial_modules where trial_id=t.id) x using(provider_id,module)
       where s.active_version is distinct from x.version or x.baseline is distinct from security.reader_build_baseline_v1(x.provider_id,x.module,x.baseline_year)
        or x.mapping_sha256 is distinct from (select encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex') from pipeline.uni_adapter_mapping_versions v where (v.provider_id,v.version)=(x.provider_id,x.version))
        or (x.result->>'agreement')::numeric<security.pipeline_num_v1('mapping.activate_min_agree',0.95) or (x.result->>'coverage')::numeric<security.pipeline_num_v1('mapping.activate_min_coverage',0.9)) into stale;
    if stale or t.prior_build is distinct from (security.reader_build_intended_v1()->>'build') then fails:='["Roster, evidence, thresholds or intended build changed"]'; end if;
  end if;
  if fails is not null then
    update pipeline.reader_build_trials set state='held',ended_at=now(),summary=fails where id=t.id;
    return jsonb_build_object('status','held','reason','Candidate requalification held','detail',fails);
  end if;
  update pipeline.reader_build_confirmations set superseded_at=now() where superseded_at is null;
  insert into pipeline.reader_build_confirmations(build,reason,evidence,confirmed_by) values(t.candidate,t.reason,jsonb_build_object('trial',t.id,'workflow',work,
    'modules',(select count(*) from pipeline.reader_build_trial_modules where trial_id=t.id)),'reader.build D60') returning id into conf;
  update pipeline.platform_toolset_settings set value=to_jsonb(t.candidate),reason='D60 all active modules passed in '||t.id,updated_at=now() where toolset_key='pipeline' and key='cycle.intended_reader_build';
  insert into pipeline.mapping_module_qualifications(provider_id,version,module,baseline,job_id,reader_build,settings_sha256,result,saved_by)
    select x.provider_id,x.version,x.module,x.result#>>'{qualification,baseline}',x.job_id,t.candidate,x.result->>'settings_sha256',x.result->'qualification','reader.build D60'
      from pipeline.reader_build_trial_modules x where trial_id=t.id and x.module in ('fees','intakes');
  insert into pipeline.module_comparison_results(provider_id,module,version,job_id,reader_build,mapping_sha256,result)
    select x.provider_id,x.module,x.version,x.job_id,t.candidate,x.mapping_sha256,x.result->'qualification'
      from pipeline.reader_build_trial_modules x where trial_id=t.id and x.module not in ('fees','intakes');
  res:=jsonb_build_object('candidate',t.candidate,'confirmation',conf,'run',work);
  update pipeline.reader_build_trials set state='switched',summary=res,ended_at=now() where id=t.id;
  return jsonb_build_object('status','done','detail',res);
exception when lock_not_available then return jsonb_build_object('status','wait','reason','Roster update in progress'); end $fn$;
revoke all on function security.reader_requalify_stage_v1(uuid,text,jsonb) from public,anon,authenticated,service_role;
insert into pipeline.workflow_templates(template_key,version,scope_kind,state,label,reason) values('reader.build',1,'source','active','Requalify a reader build','D60 decision on every active module');
insert into pipeline.workflow_engine_kinds(kind,step,handler,description) values('requalify','validate','security.reader_requalify_stage_v1(uuid,text,jsonb)'::regprocedure,'Compare the complete active roster against admitted evidence and switch atomically');
insert into pipeline.workflow_stages(template_key,version,seq,stage_kind,engine_kind,max_age) values('reader.build',1,1,'validate','requalify','2 days');

-- Preserve legacy clearing and reconfirmation; a different build must run D60.
do $confirm$
declare old text:=pg_get_functiondef('security.reader_build_confirm_v1(text,text)'::regprocedure);
  anchor text:='  if p_build is not null then';
begin
  if md5(old)<>'4b75760bc8fb1ba044b136f9e814f4a5' or position(anchor in old)=0 then raise exception 's1689 build confirmation baseline changed'; end if;
  execute replace(old,anchor,$new$  if p_build is not null and p_build is distinct from (security.reader_build_intended_v1()->>'build') then
    return public.svc_reader_build_trial_v1(p_build,p_reason);
  end if;
  if p_build is not null then$new$);
end $confirm$;
insert into pipeline.release_records(release,migration_version,functions)
select 's1689','20261213121000',jsonb_object_agg(s,md5(pg_get_functiondef(s::regprocedure))) from unnest(array[
 'security.uni_adapter_mapping_check_v1(jsonb)','security.reader_build_confirm_v1(text,text)','public.svc_reader_provider_context_v1(uuid,jsonb)','public.svc_reader_transport_v1(uuid,text)','security.reader_build_baseline_v1(uuid,text,integer)',
 'public.svc_reader_build_trial_v1(text,text)','security.reader_build_module_v1(pipeline.reader_build_trials,pipeline.reader_build_trial_modules)','security.reader_requalify_stage_v1(uuid,text,jsonb)']) s;
