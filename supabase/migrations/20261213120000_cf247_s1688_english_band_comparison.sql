-- CF-247 s1688. E4 English band comparison against reviewed course and test receipts.
-- Replaces: security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text), security.mapping_module_activate_service_v1(uuid,text,integer,text).
-- Retires: nothing.
do $pre$
begin
  if md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure))<>'61e355ed7d9ad9dafc881ad7da98737d'
    or md5(pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure))<>'4c159c5fa46da4109af0a7b788e4034b'
    then raise exception 's1688 qualification or D56 baseline changed'; end if;
end $pre$;

-- A named band and a minimum in every band have distinct meanings. An unlabelled lowest band never fills four named bands.
create function security.engine_english_bands_v1(p jsonb) returns jsonb language plpgsql immutable set search_path='' as $fn$
declare b jsonb:=coalesce(p->'bands',p->'component_scores','{}'); normalized jsonb:='{}'; item record; key text;
        each_min jsonb; overall jsonb; grade jsonb;
begin
  if jsonb_typeof(p) is distinct from 'object' or jsonb_typeof(p->'test') is distinct from 'string' or nullif(btrim(p->>'test'),'') is null or jsonb_typeof(b)<>'object' then return null; end if;
  overall:=coalesce(p->'overall',p->'overall_score'); grade:=p->'score_grade';
  if coalesce(jsonb_typeof(overall),'null') not in ('number','null') or (coalesce(jsonb_typeof(overall),'null')='null' and coalesce(jsonb_typeof(grade),'null')<>'string') then return null; end if;
  if grade is not null and grade<>'null'::jsonb and (jsonb_typeof(grade)<>'string' or btrim(p->>'score_grade')='') then return null; end if;
  each_min:=coalesce(p->'min_each',b->'minimum_each',b->'minimum_communication_band');
  if each_min='null'::jsonb then each_min:=null; end if;
  if each_min is not null and jsonb_typeof(each_min)<>'number' then return null; end if;
  if each_min is not null then normalized:=jsonb_build_object('reading',each_min,'writing',each_min,'listening',each_min,'speaking',each_min); end if;
  for item in select * from jsonb_each(b - array['minimum_each','minimum_communication_band']) loop
    key:=case lower(item.key) when 'l' then 'listening' when 'r' then 'reading' when 's' then 'speaking' when 'w' then 'writing' else lower(item.key) end;
    if key not in ('listening','reading','speaking','writing') or jsonb_typeof(item.value) not in ('number','string') then return null; end if;
    if normalized ? key and normalized->key is distinct from item.value and each_min is null then return null; end if;
    if each_min is not null and (jsonb_typeof(item.value)<>'number' or (item.value#>>'{}')::numeric < (each_min#>>'{}')::numeric) then return null; end if;
    normalized:=normalized||jsonb_build_object(key,item.value);
  end loop;
  if p->'lowest_band' is not null and p->'lowest_band'<>'null'::jsonb and normalized='{}' then return null; end if;
  return jsonb_strip_nulls(jsonb_build_object('test',upper(p->>'test'),'overall',overall,'bands',normalized,'score_grade',grade,'subtest_grades',p->'subtest_grades'));
end $fn$;
revoke all on function security.engine_english_bands_v1(jsonb) from public,anon,authenticated,service_role;

create function security.engine_module_comparison_v1(kind text, expected jsonb, observed jsonb) returns jsonb language plpgsql immutable set search_path='' as $fn$
declare k text; required text[]; compared text[]; diff text[]:='{}'; e jsonb:=expected; o jsonb:=observed;
begin
  if jsonb_typeof(e) is distinct from 'object' or jsonb_typeof(o) is distinct from 'object' then return jsonb_build_object('verdict','missing'); end if;
  if kind='band_compare' then
    e:=security.engine_english_bands_v1(e); o:=security.engine_english_bands_v1(o);
    if e is null or o is null then return jsonb_build_object('verdict','unproved_bands'); end if;
    required:=array['test']; compared:=array['test','overall','bands','score_grade','subtest_grades'];
  else raise exception 'Unknown module comparison kind'; end if;
  foreach k in array required loop
    if nullif(btrim(e->>k),'') is null or nullif(btrim(o->>k),'') is null then return jsonb_build_object('verdict','missing_proof','field',k); end if;
  end loop;
  foreach k in array compared loop
    if nullif(e->k,'null'::jsonb) is distinct from nullif(o->k,'null'::jsonb) then diff:=array_append(diff,k); end if;
  end loop;
  return jsonb_build_object('verdict',case when cardinality(diff)=0 then 'agree' else 'disagree' end,'differences',to_jsonb(diff));
end $fn$;
revoke all on function security.engine_module_comparison_v1(text,jsonb,jsonb) from public,anon,authenticated,service_role;

create table pipeline.module_comparison_cases (
  id bigint generated always as identity primary key,provider_id uuid not null references catalogue.providers(id),
  module text not null references pipeline.module_registry(module), subject_key text not null, evidence_id uuid not null references pipeline.evidence_artifacts(id),
  evidence_sha256 text not null check(evidence_sha256 ~ '^[0-9a-f]{64}$'), expected jsonb not null, receipt_id bigint not null references pipeline.admin_control_events(id),
  unique(provider_id,module,subject_key,evidence_id,receipt_id)
);
comment on table pipeline.module_comparison_cases is 'E4: reviewed, receipt-backed course/test examples against which a new reader job is compared.';
create table pipeline.module_comparison_results (
  id bigint generated always as identity primary key,provider_id uuid not null,module text not null,version integer not null,
  job_id uuid not null references pipeline.reader_jobs(id),reader_build text not null,mapping_sha256 text not null, result jsonb not null,saved_at timestamptz not null default now(),
  unique(provider_id,module,version,job_id),foreign key(provider_id,version) references pipeline.uni_adapter_mapping_versions(provider_id,version)
);
comment on table pipeline.module_comparison_results is 'E4: per-module complete denominator, counts, individual disagreements, exact mapping and reader build for D56 and D60.';
revoke all on pipeline.module_comparison_cases,pipeline.module_comparison_results from public,anon,authenticated,service_role;

insert into pipeline.module_registry(module,label,fields,compare_kind,admit_target,qualify,reader_route,reason) values
('english','English requirements','["test","overall","bands","score_grade","subtest_grades"]','band_compare','{"legacy_field":"english","table":"catalogue.course_english_requirements","receipt":"pilot_write_v1"}','{"agreement_setting":"mapping.activate_min_agree","coverage_setting":"mapping.activate_min_coverage"}','fields-v1','C80 compare each test and required band on the same course and evidence');

-- Select the latest matching pilot receipt for each live course/test row on its exact stored bytes.
create view pipeline.english_comparison_baselines as
select distinct on (x.id) course.provider_id,'english'::text module,x.id::text subject_key,
  art.id evidence_id,art.content_hash evidence_sha256,event.id receipt_id,
  jsonb_build_object('test',t.code,'overall_score',x.overall_score,'component_scores',coalesce(x.component_scores,'{}'),
    'score_grade',x.score_grade,'subtest_grades',x.subtest_grades,'course_id',course.id,'policy_rule',event.detail->>'policy_rule') expected
from pipeline.admin_control_events event
join catalogue.course_english_requirements x on x.id::text=event.detail->>'row_id' and x.status='active'
join catalogue.courses course on course.id=x.course_id and course.lifecycle_status='active'
join ref.english_tests t on t.id=x.english_test_id
join pipeline.evidence_artifacts art on art.id=x.evidence_id and art.storage_path is not null
where event.detail->>'contract'='pilot_write_v1' and event.detail->>'table'='catalogue.course_english_requirements'
  and event.detail#>>'{evidence,id}'=art.id::text and event.detail#>>'{evidence,sha256}'=art.content_hash
order by x.id,event.id desc;
revoke all on pipeline.english_comparison_baselines from public,anon,authenticated,service_role;

create function security.english_comparison_cohort_v1(p_provider uuid) returns text language sql stable set search_path='' as $fn$
  select encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(b.subject_key,b.receipt_id,b.evidence_sha256,b.expected) order by b.subject_key)::text,'[]'),'UTF8')),'hex')
  from pipeline.english_comparison_baselines b where b.provider_id=p_provider
$fn$;
revoke all on function security.english_comparison_cohort_v1(uuid) from public,anon,authenticated,service_role;

create function security.english_comparison_prepare_v1(p_provider uuid) returns void language sql set search_path='' as $fn$
  insert into pipeline.module_comparison_cases(provider_id,module,subject_key,evidence_id,evidence_sha256,expected,receipt_id)
    select provider_id,module,subject_key,evidence_id,evidence_sha256,expected,receipt_id from pipeline.english_comparison_baselines where provider_id=p_provider
    on conflict do nothing
$fn$;
revoke all on function security.english_comparison_prepare_v1(uuid) from public,anon,authenticated,service_role;

-- Read a reviewed quote from the new page output. The receipt may mark one omission with an ellipsis.
-- The surrounding source must independently name the same test and print a complete, unambiguous numeric tuple.
create function security.engine_english_policy_observation_v1(txt text,quoted text,test_code text) returns jsonb language plpgsql stable set search_path='' as $fn$
declare page text:=lower(regexp_replace(txt,'[[:space:]]+',' ','g')); parts text[]; start_at int; stop_at int;
        snippet text; rest text; total text[]; floor text[]; band text; vals text[]; bands jsonb:='{}'; outrow jsonb; names text[]; words text;
        grades text[]; subgrades jsonb:='{}';
begin
  if nullif(btrim(quoted),'') is null or nullif(page,'') is null then return null; end if;
  parts:=regexp_split_to_array(lower(btrim(regexp_replace(quoted,'[[:space:]]+',' ','g'))),'[ ]*([.]{3}|…)[ ]*');
  if cardinality(parts) not between 1 and 2 or array_position(parts,'') is not null then return null; end if;
  start_at:=strpos(page,parts[1]);
  if start_at=0 or strpos(substr(page,start_at+length(parts[1])),parts[1])>0 then return null; end if;
  snippet:=parts[1];
  if cardinality(parts)=2 then
    rest:=substr(page,start_at+length(parts[1]),1000); -- fixed: prevent a quoted omission joining distant sections of the page
    stop_at:=strpos(rest,parts[2]);
    if stop_at=0 or strpos(substr(rest,stop_at+length(parts[2])),parts[2])>0 then return null; end if;
    snippet:=snippet||left(rest,stop_at-1+length(parts[2]));
  end if;
  words:=' '||regexp_replace(snippet,'[^[:alnum:]]+',' ','g')||' ';
  select array_agg(t.code) into names from ref.english_tests t where t.status='active' and
    (strpos(words,' '||lower(replace(t.code,'_',' '))||' ')>0 or strpos(words,' '||lower(t.name)||' ')>0
     or (t.code='PTE' and strpos(words,' pearson test of english ')>0));
  if names is distinct from array[test_code] or (test_code<>'TOEFL_IBT' and strpos(words,' toefl ')>0) then return null; end if;
  select array_agg(distinct m[1]) into total from regexp_matches(snippet,'(?:overall(?: score)?|total score)[ :]*(?:of )?([0-9]+(?:[.][0-9]+)?)','g') m;
  select array_agg(distinct upper(m[1])) into grades from regexp_matches(snippet,'overall grade[ :]+(?:of )?([a-e][+]?)(?![[:alnum:]+])','g') m;
  if cardinality(total)>1 or cardinality(grades)>1 or (total is null and grades is null) then return null; end if;
  outrow:=jsonb_strip_nulls(jsonb_build_object('test',test_code,'overall',total[1]::numeric,'score_grade',grades[1]));
  select array_agg(distinct m[1]) into floor from regexp_matches(snippet,'(?:no (?:individual )?(?:score|band|component) (?:below|less than|lower than)|minimum(?: score)? in each (?:band|component)(?: of)?)[ :]+([0-9]+(?:[.][0-9]+)?)','g') m;
  if cardinality(floor)>1 then return null; end if;
  if cardinality(floor)=1 then outrow:=outrow||jsonb_build_object('min_each',floor[1]::numeric); end if;
  foreach band in array array['listening','reading','speaking','writing'] loop
    select array_agg(distinct m[1]) into vals from regexp_matches(snippet,band||'[ :]+([0-9]+(?:[.][0-9]+)?)','g') m;
    if cardinality(vals)>1 then return null; end if;
    if cardinality(vals)=1 then bands:=bands||jsonb_build_object(band,vals[1]::numeric); end if;
    select array_agg(distinct upper(m[1])) into grades from regexp_matches(snippet,band||'(?: grade)?[ :]+([a-e][+]?)(?![[:alnum:]+])','g') m;
    if cardinality(grades)>1 then return null; end if;
    if cardinality(grades)=1 then subgrades:=subgrades||jsonb_build_object(band,grades[1]); end if;
  end loop;
  if subgrades<>'{}' then outrow:=outrow||jsonb_build_object('subtest_grades',subgrades); end if;
  return outrow||jsonb_build_object('bands',bands);
end $fn$;
revoke all on function security.engine_english_policy_observation_v1(text,text,text) from public,anon,authenticated,service_role;

-- Re-read output only. The expected score, amount or grade never selects a winning observation.
create function security.engine_module_observation_v1(c pipeline.module_comparison_cases,mapping jsonb,o jsonb,route text)
returns jsonb language plpgsql stable set search_path='' as $fn$
declare obs jsonb; candidate jsonb; line text; v_course_id uuid; policy jsonb; rule jsonb; lvl jsonb; selector jsonb;
        precedence int; chosen int; ambiguous boolean:=false; level_code text; title text; proof boolean; actual_rule text;
begin
  if jsonb_typeof(o) is distinct from 'object' then return null; end if;
  if route='page_text_v1' and nullif(btrim(o->>'text'),'') is null then return null; end if;
  if c.module='english' then
    -- Direct reading represents the precise course only when its identity is bound to this page.
    v_course_id:=(c.expected->>'course_id')::uuid;
    if exists(select from pipeline.evidence_artifacts e where e.id=c.evidence_id and (e.entity_id=v_course_id or exists(
       select from pipeline.coverage_course_pages cp where cp.evidence_id=e.id and cp.status='bound'
       group by cp.evidence_id having count(distinct cp.course_id)=1 and bool_and(cp.course_id=v_course_id)))) and route='fields_v1'
       and c.expected->>'test'='IELTS' and nullif(o#>>'{ielts,quote}','') is not null and o#>>'{ielts,overall}' is not null then
      obs:=(o->'ielts')||jsonb_build_object('test','IELTS');
      if obs->>'lowest_band' is not null and obs->>'quote' ~* '(no (individual )?(band|component).*(below|less|lower)|in (each|every|all) (band|component)|each (band|component))'
        then obs:=obs||jsonb_build_object('min_each',obs->'lowest_band'); end if;
      return obs;
    end if;
    -- Policy pages must be named by this exact mapping and the course must resolve independently of the expected score.
    policy:=mapping->'english';
    if route<>'page_text_v1' or not exists(select from jsonb_array_elements(coalesce(policy->'evidence','[]')) ev where ev->>'id'=c.evidence_id::text) then return null; end if;
    select l.code,course.canonical_title into level_code,title from catalogue.courses course left join ref.study_levels l on l.id=course.study_level_id
      where course.id=v_course_id and course.provider_id=c.provider_id;
    for rule in select value from jsonb_array_elements(coalesce(policy->'rules','[]')) order by (value->>'precedence')::integer nulls last loop
      precedence:=coalesce((rule->>'precedence')::int,2147483647);
      exit when chosen is not null and precedence>chosen;
      selector:=rule->'match';
      if jsonb_typeof(selector)='object' and selector ? 'study_levels' and selector-array['study_levels']='{}' then proof:=selector->'study_levels' ? level_code;
      elsif jsonb_typeof(selector)='object' and jsonb_typeof(selector->'exact_titles')='array' and selector-array['exact_titles']='{}' then proof:=selector->'exact_titles' ? title;
      elsif jsonb_typeof(selector->'exact_titles')='string' and selector-array['exact_titles']='{}' then
        proof:=title=any(regexp_split_to_array(selector->>'exact_titles','[[:space:]]*;[[:space:]]*'));
      elsif selector is null and rule->'default'='true'::jsonb then proof:=true;
      else proof:=null; end if;
      if proof is false then continue; end if;
      if proof is null or chosen is not null then ambiguous:=true; exit; end if;
      chosen:=precedence; actual_rule:=rule->>'rule_id'; lvl:=policy->'levels'->(rule->>'level');
    end loop;
    if ambiguous or actual_rule is distinct from c.expected->>'policy_rule' or lvl is null then return null; end if;
    candidate:=lvl->(c.expected->>'test');
    if jsonb_typeof(candidate) is distinct from 'object' then return null; end if;
    select event.detail->>'quote' into line from pipeline.admin_control_events event where event.id=c.receipt_id and event.detail->>'policy_rule'=actual_rule;
    obs:=security.engine_english_policy_observation_v1(o->>'text',line,c.expected->>'test');
    if obs is null then obs:=security.engine_english_policy_observation_v1(o->>'text',lvl->>'quote',c.expected->>'test'); end if;
    if security.engine_module_comparison_v1('band_compare',candidate||jsonb_build_object('test',c.expected->>'test'),obs)->>'verdict' is distinct from 'agree' then return null; end if;
    return obs;
  end if;
  return null;
end $fn$;
revoke all on function security.engine_module_observation_v1(pipeline.module_comparison_cases,jsonb,jsonb,text) from public,anon,authenticated,service_role;

create function public.svc_module_compare_submit_v1(p_provider uuid,p_version int,p_module text,p_reason text,p_route text default null) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare v pipeline.uni_adapter_mapping_versions; reg pipeline.module_registry; ids uuid[]; route text; job uuid:=gen_random_uuid(); label text;
begin
  if nullif(btrim(p_reason),'') is null then raise exception 'Comparison reason required'; end if;
  select * into strict reg from pipeline.module_registry where module=p_module and compare_kind='band_compare';
  select * into strict v from pipeline.uni_adapter_mapping_versions where provider_id=p_provider and version=p_version and state<>'retired';
  perform security.english_comparison_prepare_v1(p_provider);
  select array_agg(distinct evidence_id order by evidence_id) into ids from pipeline.english_comparison_baselines where provider_id=p_provider;
  if ids is null then return jsonb_build_object('refused','No reviewed baseline receipts'); end if;
  if cardinality(ids)>security.pipeline_num_v1('cloudflare_reader.job_items_max',2000) then return jsonb_build_object('refused','Evaluation set exceeds reader job capacity'); end if;
  route:=coalesce(p_route,case when p_module='english' and v.mapping ? 'english' then 'page_text_v1' else replace(reg.reader_route,'-','_') end);
  if route<>replace(reg.reader_route,'-','_') and not (p_module='english' and route='page_text_v1') then raise exception 'Route does not read this module'; end if;
  label:='e4-'||p_module||'-'||job;
  return public.svc_ondemand_submit_v1(p_provider,route,ids,'module-qualification',v.mapping,null,p_reason,label);
end $fn$;
revoke all on function public.svc_module_compare_submit_v1(uuid,int,text,text,text) from public,anon,authenticated;
grant execute on function public.svc_module_compare_submit_v1(uuid,int,text,text,text) to service_role;

create function security.engine_module_qualify_v1(p_provider uuid,p_version int,p_job uuid,p_module text,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare m pipeline.uni_adapter_mapping_versions; j pipeline.reader_jobs; reg pipeline.module_registry; sig text; output jsonb; observed jsonb;
        c pipeline.module_comparison_cases; verdict jsonb; details jsonb:='[]'; total int:=0; attempted int:=0; agree int:=0; result jsonb;
        coverage numeric; agreement numeric; minimum int; saved integer; reason text; manifest pipeline.reader_job_manifests;
begin
  if nullif(btrim(p_reason),'') is null then raise exception 'Qualification reason required'; end if;
  select * into strict reg from pipeline.module_registry where module=p_module and compare_kind='band_compare';
  select * into strict m from pipeline.uni_adapter_mapping_versions where provider_id=p_provider and version=p_version;
  select * into strict j from pipeline.reader_jobs where id=p_job;
  select * into strict manifest from pipeline.reader_job_manifests where job_id=p_job;
  sig:=encode(sha256(convert_to(m.mapping::text,'UTF8')),'hex');
  if j.state<>'done' or coalesce(j.reader_build,'') !~ '^[0-9a-f]{12}$' or not exists(select from jsonb_array_elements(manifest.mappings) mp
      where mp->>'provider_id'=p_provider::text and mp->>'mapping_version'=p_version::text and mp->>'mapping_sha256'=sig)
     or not (j.route=replace(reg.reader_route,'-','_') or (p_module='english' and j.route='page_text_v1')) then
    return jsonb_build_object('passed',false,'reason','Completed job on the declared mapping and route required'); end if;
  -- Each distinct current case is in the denominator, including a missing job item. No cherry-picked subset of one mapping qualifies the module.
  if j.route='fields_v1' and m.mapping ? 'english' then return jsonb_build_object('passed',false,'reason','English policy mappings require a policy-page read'); end if;
  perform security.english_comparison_prepare_v1(p_provider);
  if exists(select from pipeline.module_comparison_cases x join pipeline.english_comparison_baselines b using(provider_id,module,subject_key,evidence_id,receipt_id)
      where x.provider_id=p_provider and x.expected is distinct from b.expected) then
    return jsonb_build_object('passed',false,'reason','Admitted scores changed without a fresh review receipt'); end if;
  for c in select x.* from pipeline.module_comparison_cases x join pipeline.english_comparison_baselines b
     using(provider_id,module,subject_key,evidence_id,receipt_id)
     where x.provider_id=p_provider order by x.subject_key loop
    total:=total+1;
    select raw.output into output from pipeline.reader_job_item_results raw join pipeline.reader_job_items it using(job_id,evidence_id,route)
      join pipeline.evidence_artifacts e on e.id=raw.evidence_id and e.content_hash=raw.evidence_sha256
      where raw.job_id=p_job and raw.evidence_id=c.evidence_id and raw.status='ok' and raw.outcome='new' and raw.stored_by_job=p_job and it.fenced
        and raw.reader_build=j.reader_build and raw.evidence_sha256=c.evidence_sha256
        and exists(select from jsonb_array_elements(manifest.items) i where i->>'evidence_id'=c.evidence_id::text and i->>'sha256'=c.evidence_sha256);
    observed:=security.engine_module_observation_v1(c,m.mapping,output,j.route);
    verdict:=security.engine_module_comparison_v1(reg.compare_kind,c.expected,observed);
    attempted:=attempted+(verdict->>'verdict' in ('agree','disagree'))::integer;
    agree:=agree+(verdict->>'verdict'='agree')::integer;
    details:=details||jsonb_build_object('case_id',c.id,'evidence',c.evidence_id,'receipt',c.receipt_id,'observed',observed,'comparison',verdict);
  end loop;
  minimum:=ceil(security.pipeline_num_v1('mapping.compare_min_cases',2))::int;
  coverage:=attempted::numeric/nullif(total,0); agreement:=agree::numeric/nullif(attempted,0);
  result:=jsonb_build_object('module',p_module,'version_tested',p_version,'job',p_job,'reader_build',j.reader_build,'baseline','admitted','cases',total,'compared',attempted,'agreed',agree,
    'agreement',agreement,'coverage',coverage,'cohort',security.english_comparison_cohort_v1(p_provider),'details',details,'passed',coalesce(total>=minimum and agreement>=security.pipeline_num_v1(reg.qualify->>'agreement_setting',0.95)
    and coverage>=security.pipeline_num_v1(reg.qualify->>'coverage_setting',0.9),false));
  insert into pipeline.module_comparison_results(provider_id,module,version,job_id,reader_build,mapping_sha256,result)
    values(p_provider,p_module,p_version,p_job,j.reader_build,sig,result) on conflict(provider_id,module,version,job_id) do update set result=excluded.result,saved_at=now();
  saved:=p_version;
  if result->'passed'='true'::jsonb and m.state='draft' then
    perform pg_advisory_xact_lock(hashtext('uni_mapping:'||p_provider));
    reason:='s1688 '||p_module||' '||p_job||' from v'||p_version;
    select version into saved from pipeline.uni_adapter_mapping_versions where provider_id=p_provider and source_ref=reason and mapping=m.mapping and state in ('qualified','active') order by version desc limit 1;
    if saved is null then
      saved:=(security.uni_adapter_mapping_save_v1(p_provider,m.mapping,'qualified',jsonb_build_object('against_admitted',result),p_reason,reason)->>'version')::int;
    end if;
    insert into pipeline.module_comparison_results(provider_id,module,version,job_id,reader_build,mapping_sha256,result)
      values(p_provider,p_module,saved,p_job,j.reader_build,sig,result) on conflict(provider_id,module,version,job_id) do update set result=excluded.result;
  end if;
  return result||jsonb_build_object('saved',jsonb_build_object('version',saved),'modules_passed',case when result->'passed'='true'::jsonb then jsonb_build_array(p_module) else '[]'::jsonb end);
end $fn$;
revoke all on function security.engine_module_qualify_v1(uuid,int,uuid,text,text) from public,anon,authenticated,service_role;
insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason)
values('pipeline','mapping.compare_min_cases','Minimum evidenced module comparison cases','Smallest reviewed denominator for module qualification. Missing results count against coverage.','number','2',1,1000,'cases',3538,'Job sizes','security.engine_module_qualify_v1','E4 qualification');

-- Preserve the existing fee/intake entry point. Explicit module baseline selects the E4 comparator. Activation still requires D56.
do $integrate$
declare d text:=pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure);
        a text:=pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure); first_guard text; gate_start int; gate_end int;
begin
  first_guard:=substring(d from 'begin[[:space:]]+if current_user.*?end if;');
  if first_guard is null then raise exception 'Qualification role-check anchor missing'; end if;
  d:=replace(d,first_guard,first_guard||$branch$
  if p_baseline='english' then
    return security.engine_module_qualify_v1(p_provider,p_version,p_job,p_baseline,p_reason);
  end if;$branch$);
  execute d;
  first_guard:='if p_module is null or p_module not in (''fees'', ''intakes'') then';
  if strpos(a,first_guard)=0 then raise exception 'D56 module anchor missing'; end if;
  a:=replace(a,first_guard, 'if p_module is null or p_module not in (''fees'',''intakes'',''english'') then');
  gate_start:=strpos(a,'  q := coalesce(v.qualification'); gate_end:=strpos(a,'  if v_why is not null');
  if gate_start=0 or gate_end<=gate_start then raise exception 'D56 evidence gate anchors missing'; end if;
  a:=left(a,gate_start-1)||$guard$
  if p_module='english' then
    select x.result,x.reader_build,x.saved_at into r_mq from pipeline.module_comparison_results x where (x.provider_id,x.module,x.version)=(p_provider,p_module,p_version)
      and x.mapping_sha256=encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex') order by x.saved_at desc,x.id desc limit 1;
    r:=r_mq.result; v_agree:=(r->>'agreement')::numeric; v_cov:=(r->>'coverage')::numeric;
    v_figs:=jsonb_build_object('module',p_module,'agreement',v_agree,'coverage',v_cov,'intended_build',v_build,'bound_build',r_mq.reader_build,'job',r->'job','version_tested',r->'version_tested');
    v_why:=case when v.state not in ('qualified','active') then 'NOT_QUALIFIED' when v_conf.id is null then 'BUILD_NOT_CONFIRMED'
      when r_mq.reader_build is distinct from v_build then 'WRONG_BUILD' when r_mq.saved_at<v_conf.confirmed_at then 'REQUALIFY_ON_CONFIRMED_BUILD'
      when r->'passed' is distinct from 'true'::jsonb then 'COMPARISON_DID_NOT_PASS'
      when r->>'cohort' is distinct from security.english_comparison_cohort_v1(p_provider) then 'ADMITTED_COHORT_CHANGED'
      when (r->>'cases')::int<ceil(security.pipeline_num_v1('mapping.compare_min_cases',2)) then 'INSUFFICIENT_EVIDENCE'
      when v_agree is null or v_cov is null or v_agree<v_min_agree or v_cov<v_min_cov then 'BELOW_D56_MINIMUM'
      when exists(select from pipeline.mapping_module_state x where x.provider_id=p_provider and x.module=p_module and x.active_version=p_version) then 'ALREADY_ACTIVE' end;
  else
$guard$||substring(a from gate_start for gate_end-gate_start)||E'  end if;\n'||substring(a from gate_end);
  execute a;
end $integrate$;
insert into pipeline.release_records(release,migration_version,functions)
select 's1688','20261213120000',jsonb_object_agg(s,md5(pg_get_functiondef(s::regprocedure))) from unnest(array[
'security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)','security.mapping_module_activate_service_v1(uuid,text,integer,text)',
'security.engine_english_policy_observation_v1(text,text,text)','security.engine_english_bands_v1(jsonb)','security.engine_module_comparison_v1(text,jsonb,jsonb)','security.english_comparison_prepare_v1(uuid)','security.english_comparison_cohort_v1(uuid)','public.svc_module_compare_submit_v1(uuid,integer,text,text,text)',
'security.engine_module_observation_v1(pipeline.module_comparison_cases,jsonb,jsonb,text)','security.engine_module_qualify_v1(uuid,integer,uuid,text,text)']) s;
-- Rollback regression cases independent of any institution's configuration.
do $cases$
declare e jsonb:='{"test":"IELTS","overall":6.5,"min_each":6}';
begin
  if security.engine_module_comparison_v1('band_compare',e,'{"test":"IELTS","overall_score":6.5,"component_scores":{"writing":6,"reading":6,"listening":6,"speaking":6}}')->>'verdict'<>'agree' then raise exception 'Explicit equal bands failed'; end if;
  if security.engine_module_comparison_v1('band_compare',e,'{"test":"IELTS","overall":6.5,"lowest_band":6}')->>'verdict'='agree' then raise exception 'An unlabelled floor was treated as all four components'; end if;
end $cases$;

-- Use an admitted research-course receipt, the matching mapping and the independently stored policy page.
do $english$
declare f record; c pipeline.module_comparison_cases; answer jsonb; case_id bigint; m jsonb;
begin
  select v.provider_id,v.mapping,b.receipt_id receipt,raw.evidence_id,raw.output into strict f from pipeline.uni_adapter_mapping_versions v
    join pipeline.english_comparison_baselines b on b.provider_id=v.provider_id and b.expected->>'policy_rule'='CSU-HDR'
    join pipeline.reader_job_results raw on raw.evidence_id=b.evidence_id and raw.evidence_sha256=b.evidence_sha256 and raw.route='page_text_v1' and raw.status='ok'
    where v.mapping ? 'english' order by v.version desc,b.receipt_id desc limit 1;
  perform security.english_comparison_prepare_v1(f.provider_id);
  perform security.english_comparison_prepare_v1(f.provider_id);
  select * into strict c from pipeline.module_comparison_cases where provider_id=f.provider_id and receipt_id=f.receipt;
  if (select count(*) from pipeline.module_comparison_cases where provider_id=f.provider_id) is distinct from
     (select count(*) from pipeline.english_comparison_baselines where provider_id=f.provider_id) then raise exception 'Incomplete or duplicated admitted cohort'; end if;
  answer:=security.engine_module_observation_v1(c,f.mapping,f.output,'page_text_v1');
  if security.engine_module_comparison_v1('band_compare',c.expected,answer)->>'verdict' is distinct from 'agree' then raise exception 'Admitted HDR band failed independent source comparison: %',answer; end if;
  m:=jsonb_set(f.mapping,'{english,levels,HDR,IELTS,overall}','8');
  if security.engine_module_observation_v1(c,m,f.output,'page_text_v1') is not null then raise exception 'Unprinted configured band was accepted'; end if;
end $english$;

do $grade$
declare sample text:='Occupational English Test overall grade C+ reading grade C+ writing grade B listening grade B speaking grade C+';
        mixed text:='IELTS and Duolingo English Test overall score 7 reading 7'; got jsonb;
begin
  got:=security.engine_english_policy_observation_v1(sample,sample,'OET');
  if got->>'score_grade' is distinct from 'C+' or got#>>'{subtest_grades,writing}' is distinct from 'B' or got ? 'overall' then raise exception 'Grade-only evidence was changed'; end if;
  if security.engine_english_policy_observation_v1(mixed,mixed,'IELTS') is not null then raise exception 'Mixed test passage accepted'; end if;
end $grade$;
