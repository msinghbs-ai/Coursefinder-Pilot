-- CF-247 s1711. E4. Compare reviewed entry matrices and scholarship components on a fresh reader job.
-- Replaces: public.svc_module_compare_submit_v1(uuid,integer,text,text,text), security.engine_module_comparison_v1(text,jsonb,jsonb), security.engine_module_observation_v1(pipeline.module_comparison_cases,jsonb,jsonb,text), security.engine_module_qualify_v1(uuid,integer,uuid,text,text), security.mapping_module_activate_service_v1(uuid,text,integer,text), security.mapping_module_field_v1(text), security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text).
-- Retires: nothing.
do $pre$
declare predecessor record;
begin
 for predecessor in select * from (values
   ('public.svc_module_compare_submit_v1(uuid,integer,text,text,text)','b6aefd1c750249d78f5c2aad8e720862'),
   ('security.engine_module_comparison_v1(text,jsonb,jsonb)','b60d0ac09108f4a8032b553e70dec552'),
   ('security.engine_module_observation_v1(pipeline.module_comparison_cases,jsonb,jsonb,text)','282a4653ad01faba942cdf232d5e4342'),
   ('security.engine_module_qualify_v1(uuid,integer,uuid,text,text)','447bc14dc956cee6571d393e49953084'),
   ('security.mapping_module_activate_service_v1(uuid,text,integer,text)','6486901bb76f00b2bffacede7e05d75b'),
   ('security.mapping_module_field_v1(text)','9a64557b5a0b395074bf665091914c3f'),
   ('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)','4e7abd37cb272fc2220610d20750fa34')
 ) p(signature,expected_md5) loop
  if md5(pg_get_functiondef(predecessor.signature::regprocedure)) is distinct from predecessor.expected_md5 then
   raise exception 's1711 predecessor changed: %',predecessor.signature;
  end if;
 end loop;
end $pre$;
insert into pipeline.module_registry(module,label,fields,compare_kind,admit_target,qualify,reader_route,reason) values
('entry','Entry requirements','["country_code","qualification_name","curriculum_heading","min_grade","grade_scale","routes"]','matrix_compare','{"legacy_field":"entry_requirements","tables":["catalogue.provider_entry_matrix","catalogue.course_entry_requirements"],"receipt":"pilot_write_v1"}','{"agreement_setting":"mapping.activate_min_agree","coverage_setting":"mapping.activate_min_coverage"}','entry-tables-v1','C76 heading-proved curriculum matrix'),
('scholarships','Scholarship components and editions','["stable_key","component","basis","academic_year","amount","currency","is_maximum"]','component_compare','{"legacy_field":"scholarships","table":"scholarship.scholarships","receipt":"pilot_write_v1"}','{"agreement_setting":"mapping.activate_min_agree","coverage_setting":"mapping.activate_min_coverage"}','page-text-v1','D62 compare each printed component, edition and publication hold independently');

-- D56 retires the matching legacy admission field atomically when a reviewed module activates.
-- Preserve the older adapter field names, including delivery, for existing callers without a registry row.
create or replace function security.mapping_module_field_v1(p_module text) returns text language sql stable set search_path='' as $fn$
  select coalesce((select r.admit_target->>'legacy_field' from pipeline.module_registry r where r.module=p_module),
    case p_module when 'fees' then 'fee' when 'intakes' then 'intakes' when 'english' then 'english' when 'delivery' then 'delivery' end)
$fn$;

-- Prove the named credential and its value in the same column, even where adjacent curricula print other grades.
create function security.engine_entry_column_v1(quoted text,credential text,grade text) returns boolean
language sql immutable set search_path='' as $fn$
  with lines as (select regexp_split_to_array(replace(quoted,chr(13),''),chr(10)) a),
  cells as (select regexp_split_to_array(a[1],'[ ]*[|][ ]*') headers,regexp_split_to_array(a[2],'[ ]*[|][ ]*') grades from lines where cardinality(a)=2)
  select coalesce((select cardinality(headers)=cardinality(grades) and cardinality(array_positions(headers,credential))=1
    and btrim(grades[array_position(headers,credential)])=grade from cells),false)
$fn$;
revoke all on function security.engine_entry_column_v1(text,text,text) from public,anon,authenticated,service_role;


-- The accepted observation cannot outlive its current canonical row, even if the reviewed receipt remains.
create function security.module_reference_hash_v1(p_kind text,p_row_id uuid,p_provider uuid,p_evidence uuid) returns text
language sql stable set search_path='' as $fn$
  select encode(sha256(convert_to(row_data::text,'UTF8')),'hex') from (
    select to_jsonb(x)-array['created_at','updated_at'] row_data from catalogue.provider_entry_matrix x
     where p_kind='matrix' and x.id=p_row_id and x.provider_id=p_provider and x.evidence_id=p_evidence and x.status='active'
    union all select to_jsonb(x)-array['created_at','updated_at'] from catalogue.course_entry_requirements x
     join catalogue.courses course on course.id=x.course_id where p_kind='course_policy' and x.id=p_row_id and course.provider_id=p_provider
       and course.lifecycle_status='active' and x.evidence_id=p_evidence and x.status='active'
    union all select to_jsonb(x)-array['created_at','updated_at'] from scholarship.scholarships x
     where p_kind='scholarship' and x.id=p_row_id and x.provider_id=p_provider and x.evidence_id=p_evidence
  ) current_row
$fn$;
revoke all on function security.module_reference_hash_v1(text,uuid,uuid,uuid) from public,anon,authenticated,service_role;

create table pipeline.entry_run_comparison_cases (
  id bigint primary key default nextval('pipeline.module_comparison_cases_id_seq'),
  provider_id uuid not null references catalogue.providers(id),
  module text not null default 'entry' references pipeline.module_registry(module) check(module='entry'),
  subject_key text not null,evidence_id uuid not null references pipeline.evidence_artifacts(id),
  evidence_sha256 text not null check(evidence_sha256 ~ '^[0-9a-f]{64}$'),expected jsonb not null,
  entry_run_id uuid not null references pipeline.entry_matrix_runs(id),
  unique(provider_id,subject_key,evidence_id,entry_run_id)
);
comment on table pipeline.entry_run_comparison_cases is 'Reviewed matrix rows with an AER admission run and immutable source hash.';
alter table pipeline.entry_run_comparison_cases enable row level security;
revoke all on pipeline.entry_run_comparison_cases from public,anon,authenticated,service_role;

-- Independent admissions supply the comparison denominator, including reviewed examples absent from a draft's own fixtures.
create view pipeline.module_comparison_admissions as
select m.provider_id,'entry'::text as module,m.id as row_id,m.evidence_id,m.content_hash as sha256,
 m.run_id as entry_run_id,null::bigint as receipt_id
from catalogue.provider_entry_matrix m
join pipeline.entry_matrix_runs r on r.id=m.run_id and r.provider_id=m.provider_id and r.source_id=m.source_id
 and r.content_hash=m.content_hash and r.state='done' and r.rows_admitted>0
join pipeline.evidence_artifacts a on a.id=m.evidence_id and a.content_hash=m.content_hash and a.storage_path is not null
where m.status='active' and m.content_hash ~ '^[0-9a-f]{64}$' and m.country_code is not null
 and security.engine_entry_column_v1(m.quote,m.qualification_name,m.min_grade)
union all
select s.provider_id,'scholarships',s.id,s.evidence_id,a.content_hash,null::uuid,review.id
from scholarship.scholarships s
join pipeline.evidence_artifacts a on a.id=s.evidence_id and a.storage_path is not null and a.content_hash ~ '^[0-9a-f]{64}$'
join lateral (
 select e.id from pipeline.admin_control_events e where e.detail->>'contract'='pilot_write_v1'
   and e.detail->>'table'='scholarship.scholarships' and e.detail->>'row_id'=s.id::text
   and e.detail#>>'{evidence,id}'=s.evidence_id::text and e.detail#>>'{evidence,sha256}'=a.content_hash
 order by e.id desc limit 1
) review on true
where s.lifecycle_status is distinct from 'retired';
revoke all on pipeline.module_comparison_admissions from public,anon,authenticated,service_role;

create view pipeline.current_module_comparison_cases as
select x.* from pipeline.module_comparison_cases x join pipeline.english_comparison_baselines b
 using(provider_id,module,subject_key,evidence_id,receipt_id) where x.module='english'
union all
select reviewed.* from (
 select distinct on (provider_id,module,subject_key,evidence_id) all_cases.* from (
  select x.* from pipeline.module_comparison_cases x where x.module in ('entry','scholarships')
  union all select x.id,x.provider_id,x.module,x.subject_key,x.evidence_id,x.evidence_sha256,x.expected,null::bigint as receipt_id
  from pipeline.entry_run_comparison_cases x
 ) all_cases order by provider_id,module,subject_key,evidence_id,id desc
) reviewed;
revoke all on pipeline.current_module_comparison_cases from public,anon,authenticated,service_role;
-- The AER writer records a completed admission run. Its active row, source and exact stored bytes are the baseline.
create function public.svc_entry_matrix_compare_case_v1(p_row uuid) returns bigint
language plpgsql security definer set search_path='' as $fn$
declare x catalogue.provider_entry_matrix; art pipeline.evidence_artifacts; run pipeline.entry_matrix_runs; n bigint;
begin
  select * into strict x from catalogue.provider_entry_matrix where id=p_row and status='active';
  select * into strict art from pipeline.evidence_artifacts where id=x.evidence_id and content_hash=x.content_hash and storage_path is not null;
  select * into strict run from pipeline.entry_matrix_runs where id=x.run_id and provider_id=x.provider_id and source_id=x.source_id
    and content_hash=art.content_hash and state='done' and rows_admitted>0;
  if not security.engine_entry_column_v1(x.quote,x.qualification_name,x.min_grade) then raise exception 'Stored admission lacks a column-proved credential and grade'; end if;
  insert into pipeline.entry_run_comparison_cases(provider_id,module,subject_key,evidence_id,evidence_sha256,expected,entry_run_id)
    values(x.provider_id,'entry',x.id::text,art.id,art.content_hash,to_jsonb(x)||jsonb_build_object('curriculum_heading',x.qualification_name,'reference_kind','matrix','reference_id',x.id,
      'reference_hash',security.module_reference_hash_v1('matrix',x.id,x.provider_id,art.id)),run.id)
    on conflict do nothing;
  select id into strict n from pipeline.entry_run_comparison_cases where provider_id=x.provider_id and module='entry' and subject_key=x.id::text and evidence_id=art.id and entry_run_id=run.id;
  return n;
end $fn$;
revoke all on function public.svc_entry_matrix_compare_case_v1(uuid) from public,anon,authenticated;
grant execute on function public.svc_entry_matrix_compare_case_v1(uuid) to service_role;

-- A reviewed passage belongs to exactly one headed section of the returned page.
create function security.engine_entry_passage_v1(doc jsonb, heading text, quote text) returns text
language plpgsql immutable set search_path='' as $fn$
declare lines text[]:=string_to_array(replace(doc->>'text',chr(13),''),chr(10)); line text; section text:='';
        started boolean:=false; found integer:=0; rank int; other_rank int; needle text:=btrim(regexp_replace(quote,'[[:space:]]+',' ','g'));
begin
  if nullif(needle,'') is null or nullif(btrim(heading),'') is null or lines is null or jsonb_typeof(doc->'headings') is distinct from 'array' then return null; end if;
  select min((h->>'level')::int) into rank from jsonb_array_elements(doc->'headings') h where h->>'text'=heading and h->>'level' ~ '^[1-6]$' having count(*)=1;
  if rank is null then return null; end if;
  foreach line in array lines loop
    line:=btrim(line);
    if line=heading then found:=found+1; started:=true;
    elsif started then
      select min((h->>'level')::int) into other_rank from jsonb_array_elements(doc->'headings') h where h->>'text'=line and h->>'level' ~ '^[1-6]$';
      if other_rank<=rank then started:=false; end if;
    end if;
    if started then section:=section||' '||line; end if;
  end loop;
  section:=btrim(regexp_replace(section,'[[:space:]]+',' ','g'));
  if found=1 and strpos(section,needle)>0 and strpos(substr(section,strpos(section,needle)+length(needle)),needle)=0 then return substr(section,strpos(section,needle),length(needle)); end if;
  return null;
end $fn$;
revoke all on function security.engine_entry_passage_v1(jsonb,text,text) from public,anon,authenticated,service_role;

create function public.svc_module_compare_case_v1(p_provider uuid,p_module text,p_evidence uuid,p_receipt bigint,p_identity jsonb)
returns bigint language plpgsql security definer set search_path='' as $fn$
declare row_id uuid; event pipeline.admin_control_events; art pipeline.evidence_artifacts; expected jsonb; key text; n bigint; agreement text;
begin
  select * into strict event from pipeline.admin_control_events where id=p_receipt and detail->>'contract'='pilot_write_v1';
  select * into strict art from pipeline.evidence_artifacts where id=p_evidence and storage_path is not null and content_hash ~ '^[0-9a-f]{64}$';
  if (event.detail#>>'{evidence,id}')::uuid is distinct from p_evidence or event.detail#>>'{evidence,sha256}' is distinct from art.content_hash then raise exception 'Receipt does not identify the reviewed stored bytes'; end if;
  row_id:=(event.detail->>'row_id')::uuid;
  if p_module='entry' and event.detail->>'table'='catalogue.course_entry_requirements' then
    select jsonb_strip_nulls(jsonb_build_object('matrix_kind','course_policy','course_id',x.course_id,'kind',x.kind,'audience',x.audience,
      'curriculum_heading',p_identity->>'curriculum_heading','description',x.description,'quote',x.quote,'country_id',x.country_id,
      'min_grade',x.min_grade,'min_value',x.min_value,'grade_scale',x.grade_scale,'min_entry_score',x.min_entry_score,'min_entry_score_basis',x.min_entry_score_basis,'benchmark_band',x.benchmark_band))
      into strict expected from catalogue.course_entry_requirements x join catalogue.courses course on course.id=x.course_id
      where course.provider_id=p_provider and x.id=row_id and x.status='active' and x.evidence_id=art.id and x.quote=event.detail->>'quote'
        and exists(select from pipeline.reader_job_results t where t.evidence_id=art.id and t.evidence_sha256=art.content_hash and t.route='page_text_v1' and t.status='ok'
          and security.engine_entry_passage_v1(t.output,p_identity->>'curriculum_heading',x.quote) is not null);
    key:=row_id::text;
  elsif p_module='entry' and event.detail->>'table'='catalogue.provider_entry_matrix' then
    if nullif(btrim(p_identity->>'curriculum_heading'),'') is null or not exists(select from pipeline.reader_job_results t where t.evidence_id=art.id and t.evidence_sha256=art.content_hash and t.status='ok'
      and t.route='page_text_v1' and exists(select from jsonb_array_elements(coalesce(t.output->'headings','[]')) h where lower(coalesce(h->>'text',h#>>'{}'))=lower(p_identity->>'curriculum_heading'))) then raise exception 'Curriculum heading must be proved in the stored page'; end if;
    select to_jsonb(x)||jsonb_build_object('curriculum_heading',p_identity->>'curriculum_heading') into strict expected from catalogue.provider_entry_matrix x
      where x.id=row_id and x.provider_id=p_provider and x.status='active' and x.evidence_id=art.id;
    key:=row_id::text;
  elsif p_module='scholarships' and event.detail->>'table'='scholarship.scholarships' then
    select jsonb_build_object('stable_key',x.stable_key,'component',x.award_applies_to_fee_type,'basis',x.award_duration_basis,'academic_year',x.academic_year,
      'amount',x.award_amount,'percentage',x.award_percentage,'currency',x.award_currency_code,'is_maximum',x.award_value_is_maximum,
      'award_name',x.name,'scholarship_id',x.id) into strict expected from scholarship.scholarships x where x.id=row_id and x.provider_id=p_provider and x.evidence_id=art.id;
    -- The independently recorded receipt describes whether the Layer 4 hold was preserved.
    if event.detail @> '{"publication_hold_preserved":true}' then
      if event.detail#>>'{after,publication_status}' is distinct from 'unpublished' then
        raise exception 'Held scholarship receipt has no unpublished after-state'; end if;
      expected:=expected||jsonb_build_object('hold','Layer 4','publish',false);
    end if;
    key:=row_id::text;
  else raise exception 'Receipt table does not match the module'; end if;
  expected:=expected||jsonb_build_object('reference_kind',case when p_module='scholarships' then 'scholarship' when expected->>'matrix_kind'='course_policy' then 'course_policy' else 'matrix' end,'reference_id',row_id);
  expected:=expected||jsonb_build_object('reference_hash',security.module_reference_hash_v1(expected->>'reference_kind',row_id,p_provider,art.id));
  if expected->>'reference_hash' is null then raise exception 'Reviewed row is no longer current'; end if;
  -- A changed baseline is a new reviewed example with a new receipt. Replays retain the original snapshot.
  insert into pipeline.module_comparison_cases(provider_id,module,subject_key,evidence_id,evidence_sha256,expected,receipt_id)
    values(p_provider,p_module,key,art.id,art.content_hash,expected,event.id) on conflict do nothing;
  select id into strict n from pipeline.module_comparison_cases where (provider_id,module,subject_key,evidence_id,receipt_id)=(p_provider,p_module,key,art.id,event.id);
  return n;
end $fn$;
revoke all on function public.svc_module_compare_case_v1(uuid,text,uuid,bigint,jsonb) from public,anon,authenticated;
grant execute on function public.svc_module_compare_case_v1(uuid,text,uuid,bigint,jsonb) to service_role;

create or replace function security.engine_module_comparison_v1(kind text, expected jsonb, observed jsonb) returns jsonb language plpgsql immutable set search_path='' as $fn$
declare k text; required text[]; compared text[]; diff text[]:='{}'; e jsonb:=expected; o jsonb:=observed;
begin
  if jsonb_typeof(e) is distinct from 'object' or jsonb_typeof(o) is distinct from 'object' then return jsonb_build_object('verdict','missing'); end if;
  if kind='band_compare' then
    e:=security.engine_english_bands_v1(e); o:=security.engine_english_bands_v1(o);
    if e is null or o is null then return jsonb_build_object('verdict','unproved_bands'); end if;
    required:=array['test']; compared:=array['test','overall','bands','score_grade','subtest_grades'];
  elsif kind='matrix_compare' and e->>'matrix_kind'='course_policy' then
    required:=array['matrix_kind','course_id','kind','audience','curriculum_heading','description','quote'];
    compared:=required||array['country_id','min_grade','min_value','grade_scale','min_entry_score','min_entry_score_basis','benchmark_band'];
  elsif kind='matrix_compare' then
    required:=array['country_code','qualification_name','curriculum_heading'];
    compared:=required||array['matrix_kind','benchmark_band','course_id','course_label','level_label','min_grade','min_value','grade_scale','conditions','audience','edition','intake_year','routes','aer_level'];
    if (coalesce(e->>'min_grade',e->>'min_value') is null and coalesce(e->'routes','[]')='[]'::jsonb) or
       (coalesce(o->>'min_grade',o->>'min_value') is null and coalesce(o->'routes','[]')='[]'::jsonb) then return jsonb_build_object('verdict','missing_entry_threshold'); end if;
  elsif kind='component_compare' then
    required:=array['stable_key','component','basis','academic_year','is_maximum'];
    compared:=required||array['amount','currency','percentage','minimum_amount','maximum_amount','study_load','audience','hold','publish'];
    if (jsonb_typeof(e->'amount')='number' and nullif(e->>'currency','') is null) or
       (jsonb_typeof(o->'amount')='number' and nullif(o->>'currency','') is null) or
       coalesce(jsonb_typeof(e->'amount'),'null')<>'number' and coalesce(jsonb_typeof(e->'percentage'),'null')<>'number' or
       coalesce(jsonb_typeof(o->'amount'),'null')<>'number' and coalesce(jsonb_typeof(o->'percentage'),'null')<>'number'
       then return jsonb_build_object('verdict','missing_printed_value'); end if;
  else raise exception 'Unknown module comparison kind'; end if;
  foreach k in array required loop
    if nullif(btrim(e->>k),'') is null or nullif(btrim(o->>k),'') is null then return jsonb_build_object('verdict','missing_proof','field',k); end if;
  end loop;
  foreach k in array compared loop
    if nullif(e->k,'null'::jsonb) is distinct from nullif(o->k,'null'::jsonb) then diff:=array_append(diff,k); end if;
  end loop;
  return jsonb_build_object('verdict',case when cardinality(diff)=0 then 'agree' else 'disagree' end,'differences',to_jsonb(diff));
end $fn$;
create or replace function security.engine_module_observation_v1(c pipeline.module_comparison_cases,mapping jsonb,o jsonb,route text)
returns jsonb language plpgsql stable set search_path='' as $fn$
declare obs jsonb; candidate jsonb; line text; item jsonb; choices jsonb:='[]'; contents text; heading text; parts text[]; editions text[];
        section boolean; money text; edition text; match_count int; v_course_id uuid; policy jsonb; rule jsonb; lvl jsonb; selector jsonb;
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
  elsif c.module='entry' then
    if c.expected->>'matrix_kind'='course_policy' then
      if route<>'page_text_v1' then return null; end if;
      for rule in select value from jsonb_array_elements(mapping#>'{entry,policy_rules}') loop
        if jsonb_typeof(rule->'course_ids') is distinct from 'array' or not (rule->'course_ids' ? (c.expected->>'course_id')) then continue; end if;
        heading:=rule->>'curriculum_heading'; line:=security.engine_entry_passage_v1(o,heading,rule->>'quote');
        if line is null then continue; end if;
        -- Only a typed destination and a literal line in the selected section can supply a course policy.
        -- Structured thresholds and country-specific rules need their own independently extracted values.
        obs:=jsonb_build_object('matrix_kind','course_policy','course_id',c.expected->'course_id','kind',rule->>'kind',
           'audience',rule->>'audience','curriculum_heading',heading,'description',line,'quote',line);
        choices:=choices||jsonb_build_array(obs);
      end loop;
      if jsonb_array_length(choices)=1 then return choices->0; end if;
      return null;
    end if;
    if route<>'entry_tables_v1' or o->'proven' is distinct from 'true'::jsonb then return null; end if;
    for item in select value from jsonb_array_elements(coalesce(o#>'{result,rows}','[]')||coalesce(o#>'{result,qualification_rows}','[]')) loop
      if lower(item->>'country_code') is distinct from lower(c.expected->>'country_code')
        or lower(item->>'qualification_name') is distinct from lower(c.expected->>'qualification_name') then continue; end if;
      -- A neighbouring country's generic grade is insufficient. Require the returned excerpt or its explicit heading to contain the complete reviewed heading.
      heading:=c.expected->>'curriculum_heading';
      if c.expected->>'run_id' is not null and not security.engine_entry_column_v1(item->>'quote',heading,item->>'min_grade') then continue; end if;
      if item->>'curriculum_heading' is distinct from heading and
         (item->>'qualification_name' is distinct from heading or not security.engine_entry_column_v1(item->>'quote',heading,item->>'min_grade')) then continue; end if;
      -- Mirror the existing svc_entry_matrix_record projection from reader cells into catalogue columns.
      obs:=jsonb_build_object('matrix_kind',case when nullif(btrim(item->>'course_name'),'') is not null then 'course_minimum'
          when item->>'grade_scale'='rank' then 'rank_band' when nullif(btrim(item->>'benchmark_band'),'') is not null then 'band_ladder' else 'provider_minimum' end,
        'audience','international','course_label',nullif(btrim(item->>'course_name'),''),'level_label',nullif(btrim(item->>'study_level'),''),
        'grade_scale',coalesce(nullif(item->>'grade_scale',''),'none'),'conditions',coalesce(item->'conditions','{}'),
        'edition',o#>'{result,edition}','intake_year',o#>'{result,intake_year}','curriculum_heading',heading);
      choices:=choices||jsonb_build_array(item||obs);
    end loop;
  elsif c.module='scholarships' then
    if route<>'page_text_v1' or lower(o->>'title') is distinct from lower(c.expected->>'award_name') then return null; end if;
    contents:=o->>'text';
    for rule in select value from jsonb_array_elements(mapping#>'{scholarships,rules}') loop
      if rule->>'applies_to' is distinct from c.expected->>'component' then continue; end if;
      if exists(select from unnest(array['amount_regex','edition_regex','component_label_regex','section_heading_regex','currency','duration_basis']) k
        where nullif(rule->>k,'') is null) then continue; end if;
      begin
        select array_agg(distinct arr[1]) into editions from regexp_matches(contents,rule->>'edition_regex','gi') arr;
        if cardinality(editions) is distinct from 1 or editions[1] !~ '^[0-9]{4}$' then continue; end if;
        section:=false;
        for line in select btrim(x) from regexp_split_to_table(contents,E'\n') x loop
          if line ~* (rule->>'section_heading_regex') then section:=true; continue; end if;
          if section and exists(select from jsonb_array_elements(coalesce(o->'headings','[]')) h where lower(h->>'text')=lower(line)) then section:=false; end if;
          if not section or line !~* (rule->>'component_label_regex') then continue; end if;
          parts:=regexp_match(line,rule->>'amount_regex','i'); money:=replace(parts[1],',','');
          if money is null or money !~ '^[0-9]+(\.[0-9]+)?$' then continue; end if;
          -- A range or maximum must be explicitly captured by a reviewed expression; never add independent components.
          if line ~* '(up to|maximum|between .+ and|[0-9]\s*[-–]\s*[$0-9])' then continue; end if;
          candidate:=jsonb_build_object('stable_key',c.expected->>'stable_key','component',rule->>'applies_to','amount',money::numeric,'currency',rule->>'currency',
            'academic_year',editions[1]::int,'basis',rule->>'duration_basis','is_maximum',false);
          if c.expected ? 'hold' then
            select candidate||jsonb_build_object('publish',s.publication_status='published','hold',
              case when not g.publishable and 'held after hand-check'=any(g.missing) then 'Layer 4' end)
              into candidate from scholarship.scholarships s cross join lateral security.scholarship_publishability_for_v1(array[s.id]) g
              where s.id=(c.expected->>'scholarship_id')::uuid and s.provider_id=c.provider_id and s.evidence_id=c.evidence_id limit 1;
            if candidate is null then continue; end if;
          end if;
          if not choices @> jsonb_build_array(candidate) then choices:=choices||jsonb_build_array(candidate); end if;
        end loop;
      exception when invalid_regular_expression then continue; end;
    end loop;
  end if;
  if jsonb_array_length(choices)=1 then return choices->0; end if;
  return null;
end $fn$;
create function security.module_comparison_prepare_v1(p_provider uuid,p_module text) returns void
language plpgsql security definer set search_path='' as $fn$
declare admission record;
begin
 if p_module='english' then perform security.english_comparison_prepare_v1(p_provider); return; end if;
 for admission in select a.* from pipeline.module_comparison_admissions a where a.provider_id=p_provider and a.module=p_module
   and not exists(select from pipeline.entry_run_comparison_cases c where c.provider_id=a.provider_id and c.subject_key=a.row_id::text
     and c.evidence_id=a.evidence_id and c.entry_run_id=a.entry_run_id)
   and not exists(select from pipeline.module_comparison_cases c where c.provider_id=a.provider_id and c.module=a.module
     and c.subject_key=a.row_id::text and c.evidence_id=a.evidence_id and c.receipt_id=a.receipt_id)
   order by a.row_id,a.evidence_id loop
   if admission.entry_run_id is not null then perform public.svc_entry_matrix_compare_case_v1(admission.row_id);
   else perform public.svc_module_compare_case_v1(p_provider,p_module,admission.evidence_id,admission.receipt_id,'{}'); end if;
 end loop;
end $fn$;
revoke all on function security.module_comparison_prepare_v1(uuid,text) from public,anon,authenticated,service_role;

create or replace function public.svc_module_compare_submit_v1(p_provider uuid,p_version int,p_module text,p_reason text,p_route text default null) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare v pipeline.uni_adapter_mapping_versions; reg pipeline.module_registry; ids uuid[]; route text; job uuid:=gen_random_uuid(); label text;
        settings jsonb; maps jsonb; quals jsonb; sample jsonb; reference jsonb;
begin
  if nullif(btrim(p_reason),'') is null then raise exception 'Comparison reason required'; end if;
  select * into strict reg from pipeline.module_registry where module=p_module and compare_kind in ('band_compare','matrix_compare','component_compare');
  select * into strict v from pipeline.uni_adapter_mapping_versions where provider_id=p_provider and version=p_version and state<>'retired';
  perform security.module_comparison_prepare_v1(p_provider,p_module);
  select array_agg(distinct evidence_id order by evidence_id) into ids from pipeline.current_module_comparison_cases where provider_id=p_provider and module=p_module;
  if ids is null then return jsonb_build_object('refused','No reviewed baseline receipts'); end if;
  if cardinality(ids)>security.pipeline_num_v1('cloudflare_reader.job_items_max',2000) then return jsonb_build_object('refused','Evaluation set exceeds reader job capacity'); end if;
  route:=coalesce(p_route,case when p_module='english' and v.mapping ? 'english' or p_module='entry' and jsonb_typeof(v.mapping#>'{entry,policy_rules}')='array' then 'page_text_v1' else replace(reg.reader_route,'-','_') end);
  if route<>replace(reg.reader_route,'-','_') and not (p_module in ('english','entry') and route='page_text_v1') then raise exception 'Route does not read this module'; end if;
  label:='e4-'||p_module||'-'||job;
  if route<>'entry_tables_v1' then return public.svc_ondemand_submit_v1(p_provider,route,ids,'module-qualification',v.mapping,null,p_reason,label); end if;
  -- Entry table extraction uses the same reference lists, parser and signed queue as the existing AER reader.
  -- Bind the reviewed mapping version directly to each item's settings and to the input manifest.
  select jsonb_object_agg(x::text,jsonb_build_object('mapping',coalesce(v.mapping#>array['entry','mappings_by_evidence',x::text],v.mapping#>'{entry,table_mapping}'),
      'version',p_provider||':v'||p_version,'provider_country',country.iso_alpha2)) into maps
    from unnest(ids) x join catalogue.providers p on p.id=p_provider join ref.countries country on country.id=p.country_id;
  if maps is null or exists(select from jsonb_each(maps) d where jsonb_typeof(d.value->'mapping') is distinct from 'object') then
    return jsonb_build_object('refused','Entry version lacks a reviewed table mapping for a sample'); end if;
  quals:=public.svc_aer_qualifications_v1();
  settings:=jsonb_build_object('refs',public.svc_entry_country_refs_v1(),'quals',case when (quals->>'on')::boolean then quals->'qualifications' else '[]'::jsonb end,
    'aliases',case when security.pipeline_num_v1('reading.entry_country_aliases_on',0)>=1 then coalesce(security.toolset_setting('pipeline','reading.entry_country_aliases'),'{}') else '{}'::jsonb end,
    'opts',jsonb_build_object('minRows',security.pipeline_num_v1('reading.entry_html_table_min_rows',5)),'mappings_by_evidence',maps);
  select jsonb_agg(jsonb_build_object('evidence_id',e.id,'sha256',e.content_hash) order by e.id) into sample from pipeline.evidence_artifacts e
    where e.id=any(ids) and e.storage_path is not null and e.mime_type='text/html' and exists(select from pipeline.entry_matrix_sources s where s.provider_id=p_provider and s.evidence_id=e.id);
  if jsonb_array_length(sample) is distinct from cardinality(ids) then return jsonb_build_object('refused','Entry sample no longer has its owned stored HTML'); end if;
  insert into pipeline.reader_submissions(job_id,provider_ids,route,pilot_tag,items,reader_version,requested_by,reason)
    values(job,array[p_provider],route,'module-qualification',cardinality(ids),label,'module-qualification',p_reason);
  insert into pipeline.reader_job_manifests(job_id,route,domains,pilot_tag,reader_version,mappings,items,items_count,settings_json_sha256)
    values(job,route,array[p_module],'module-qualification',label,jsonb_build_array(jsonb_build_object('provider_id',p_provider,'mapping_version',p_version,'mapping_sha256',encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex'))),
      sample,cardinality(ids),encode(sha256(convert_to(settings::text,'UTF8')),'hex'));
  insert into pipeline.reader_dispatch_queue(job_id,body) values(job,jsonb_build_object('action','dispatch','job_id',job,'route',route,'evidence_ids',ids,'settings',settings,'reader_version',label,'requested_by','module-qualification','reason',p_reason));
  perform security.reader_dispatch_tick_v1(security.pipeline_num_v1('batch.reader_dispatch',16)::int);
  return jsonb_build_object('jobs',jsonb_build_array(job),'items',cardinality(ids),'route',route);
end $fn$;

create function security.reviewed_module_cohort_v1(p_provider uuid,p_module text) returns text language sql stable set search_path='' as $fn$
  select case when p_module='english' then security.english_comparison_cohort_v1(p_provider) else
    encode(sha256(convert_to(jsonb_build_array(
      (select jsonb_agg(jsonb_build_array(x.subject_key,x.evidence_id,x.receipt_id,x.expected,e.content_hash,
         security.module_reference_hash_v1(x.expected->>'reference_kind',(x.expected->>'reference_id')::uuid,p_provider,x.evidence_id))
         order by x.subject_key,x.evidence_id,x.id) from pipeline.current_module_comparison_cases x
       join pipeline.evidence_artifacts e on e.id=x.evidence_id where x.provider_id=p_provider and x.module=p_module),
      (select jsonb_agg(jsonb_build_array(a.row_id,a.evidence_id,a.sha256,a.entry_run_id,a.receipt_id) order by a.row_id,a.evidence_id)
       from pipeline.module_comparison_admissions a where a.provider_id=p_provider and a.module=p_module)
    )::text,'UTF8')),'hex') end
$fn$;
revoke all on function security.reviewed_module_cohort_v1(uuid,text) from public,anon,authenticated,service_role;
create or replace function security.engine_module_qualify_v1(p_provider uuid,p_version int,p_job uuid,p_module text,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare m pipeline.uni_adapter_mapping_versions; j pipeline.reader_jobs; reg pipeline.module_registry; sig text; output jsonb; observed jsonb;
        c pipeline.module_comparison_cases; verdict jsonb; details jsonb:='[]'; total int:=0; attempted int:=0; agree int:=0; result jsonb;
        coverage numeric; agreement numeric; minimum int; saved integer; reason text; manifest pipeline.reader_job_manifests;
begin
  if nullif(btrim(p_reason),'') is null then raise exception 'Qualification reason required'; end if;
  select * into strict reg from pipeline.module_registry where module=p_module and compare_kind in ('band_compare','matrix_compare','component_compare');
  select * into strict m from pipeline.uni_adapter_mapping_versions where provider_id=p_provider and version=p_version;
  select * into strict j from pipeline.reader_jobs where id=p_job;
  select * into strict manifest from pipeline.reader_job_manifests where job_id=p_job;
  sig:=encode(sha256(convert_to(m.mapping::text,'UTF8')),'hex');
  if j.state<>'done' or coalesce(j.reader_build,'') !~ '^[0-9a-f]{12}$' or not exists(select from jsonb_array_elements(manifest.mappings) mp
      where mp->>'provider_id'=p_provider::text and mp->>'mapping_version'=p_version::text and mp->>'mapping_sha256'=sig)
     or not (j.route=replace(reg.reader_route,'-','_') or (p_module in ('entry','english') and j.route='page_text_v1')) then
    return jsonb_build_object('passed',false,'reason','Completed job on the declared mapping and route required'); end if;
  -- Each distinct current case is in the denominator, including a missing job item. No cherry-picked subset of one mapping qualifies the module.
  if p_module='english' and j.route='fields_v1' and m.mapping ? 'english' then return jsonb_build_object('passed',false,'reason','English policy mappings require a policy-page read'); end if;
  perform security.module_comparison_prepare_v1(p_provider,p_module);
  if p_module='english' and exists(select from pipeline.module_comparison_cases x join pipeline.english_comparison_baselines b using(provider_id,module,subject_key,evidence_id,receipt_id)
      where x.provider_id=p_provider and x.expected is distinct from b.expected) then
    return jsonb_build_object('passed',false,'reason','Admitted scores changed without a fresh review receipt'); end if;
  if p_module<>'english' and exists(select from pipeline.current_module_comparison_cases x where x.provider_id=p_provider and x.module=p_module and
    x.expected->>'reference_hash' is distinct from security.module_reference_hash_v1(x.expected->>'reference_kind',(x.expected->>'reference_id')::uuid,p_provider,x.evidence_id))
    then return jsonb_build_object('passed',false,'reason','A reviewed canonical row changed'); end if;
  for c in select x.* from pipeline.current_module_comparison_cases x where x.provider_id=p_provider and x.module=p_module order by x.subject_key,x.evidence_id loop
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
    'agreement',agreement,'coverage',coverage,'cohort',security.reviewed_module_cohort_v1(p_provider,p_module),'details',details,'passed',coalesce(total>=minimum and agreement>=security.pipeline_num_v1(reg.qualify->>'agreement_setting',0.95)
    and coverage>=security.pipeline_num_v1(reg.qualify->>'coverage_setting',0.9),false));
  insert into pipeline.module_comparison_results(provider_id,module,version,job_id,reader_build,mapping_sha256,result)
    values(p_provider,p_module,p_version,p_job,j.reader_build,sig,result) on conflict(provider_id,module,version,job_id) do update set result=excluded.result,saved_at=now();
  saved:=p_version;
  if result->'passed'='true'::jsonb and m.state='draft' then
    perform pg_advisory_xact_lock(hashtext('uni_mapping:'||p_provider));
    reason:=(case when p_module='english' then 's1688 ' else 'e4 ' end)||p_module||' '||p_job||' from v'||p_version;
    select version into saved from pipeline.uni_adapter_mapping_versions where provider_id=p_provider and source_ref=reason and mapping=m.mapping and state in ('qualified','active') order by version desc limit 1;
    if saved is null then
      saved:=(security.uni_adapter_mapping_save_v1(p_provider,m.mapping,'qualified',jsonb_build_object('against_admitted',result),p_reason,reason)->>'version')::int;
    end if;
    insert into pipeline.module_comparison_results(provider_id,module,version,job_id,reader_build,mapping_sha256,result)
      values(p_provider,p_module,saved,p_job,j.reader_build,sig,result) on conflict(provider_id,module,version,job_id) do update set result=excluded.result;
  end if;
  return result||jsonb_build_object('saved',jsonb_build_object('version',saved),'modules_passed',case when result->'passed'='true'::jsonb then jsonb_build_array(p_module) else '[]'::jsonb end);
end $fn$;

do $integrate$
declare q text:=pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure);
        a text:=pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure);
begin
  if strpos(q,'if p_baseline=''english'' then')=0 or strpos(a,'if p_module=''english'' then')=0
    or strpos(a,'security.english_comparison_cohort_v1(p_provider)')=0 or strpos(a,'not in (''fees'',''intakes'',''english'')')=0
    then raise exception 'English qualification or D56 anchor changed'; end if;
  execute replace(q,'if p_baseline=''english'' then','if p_baseline in (''english'',''entry'',''scholarships'') then');
  a:=replace(a,'if p_module=''english'' then','if p_module in (''english'',''entry'',''scholarships'') then');
  a:=replace(a,'not in (''fees'',''intakes'',''english'')','not in (''fees'',''intakes'',''english'',''entry'',''scholarships'')');
  execute replace(a,'security.english_comparison_cohort_v1(p_provider)','security.reviewed_module_cohort_v1(p_provider,p_module)');
end $integrate$;

-- COORD-274. Only the nonce-authorised fee reader supplies the complete parsed schedule.
create function security.fee_schedule_source_register_v1(p_schedule text,p_config jsonb,p_evidence uuid,p_sha256 text,p_rows jsonb)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare
 reg pipeline.fee_schedule_registrations; provider catalogue.providers; artifact pipeline.evidence_artifacts;
 src pipeline.sources; qual pipeline.course_fact_source_qualifications; system_id uuid; preview jsonb;
 threshold numeric:=greatest(0.95,security.pipeline_num_v1('mapping.activate_min_agree',0.95));
begin
 select * into strict reg from pipeline.fee_schedule_registrations where schedule_key=p_schedule for share;
 if reg.state<>'active' or reg.capture_only or (public.svc_fee_schedule_registrations_v1()->p_schedule) is distinct from p_config
    or reg.basis not in ('annual','indicative_annual') or (reg.fee_period<>'year' and coalesce(reg.periods_per_year,0)<=0) then
   raise exception 'Registration is held, changed or lacks an annual conversion'; end if;
 select distinct p.* into strict provider from catalogue.providers p join catalogue.provider_registrations r on r.provider_id=p.id
 join ref.countries c on c.id=p.country_id where c.iso_alpha2='AU' and lower(r.registration_scheme)='cricos'
   and upper(btrim(r.registration_code))=upper(btrim(reg.provider_cricos));
 select * into strict artifact from pipeline.evidence_artifacts e where e.id=p_evidence and e.storage_path is not null
   and e.content_hash=p_sha256 and p_sha256 ~ '^[0-9a-f]{64}$' and e.source_url=reg.url
   and (e.entity_id=provider.id or e.metadata->>'provider_id'=provider.id::text);
 if security.provider_page_host_v1(provider.id,reg.url) is distinct from 'own' then raise exception 'Schedule host is not provider-owned'; end if;
 if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) not between 1 and 3000 then raise exception 'Empty or invalid schedule'; end if;
 if exists(select from jsonb_to_recordset(p_rows) x(course_cricos text,amount numeric) where x.course_cricos is null or x.amount is null
    or not(x.amount>0 and x.amount<'Infinity'::numeric) or (cardinality(reg.codes)>0 and not(x.course_cricos=any(reg.codes)))) then raise exception 'Unusable or outside-scope fee'; end if;
 with codes as (select upper(btrim(x.course_cricos)) code,min(x.amount) amount from jsonb_to_recordset(p_rows) x(course_cricos text,amount numeric)
    group by upper(btrim(x.course_cricos)) having count(*)=1),
 bound as (select b.code,b.amount,(array_agg(distinct c.id))[1] course from codes b join catalogue.course_registrations cr
    on lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=b.code join catalogue.courses c on c.id=cr.course_id
    where c.provider_id=provider.id and c.lifecycle_status='active' group by b.code,b.amount having count(distinct c.id)=1),
 matches as (select b.code,bool_and(coalesce(f.currency_code='AUD' and f.amount>0 and (
    (f.basis in ('annual','indicative_annual','current indicative annual international tuition') and f.amount=b.amount)
    or (f.basis in ('total','total_indicative') and y.years>0 and y.years<1 and
       (f.amount=b.amount or abs(f.amount-b.amount*y.years)<=1))),false)) agreed
    from bound b join catalogue.courses c on c.id=b.course
    cross join lateral (select case lower(c.duration_unit) when 'weeks' then c.duration_value/52.0 when 'months' then c.duration_value/12.0
       when 'semesters' then c.duration_value/2.0 when 'years' then c.duration_value end years) y
    join catalogue.course_fees f on f.course_id=b.course and f.fee_type='provider_current_tuition' and f.fee_year=reg.fee_year
       and f.audience='international' and coalesce(f.status,'active')='active' group by b.code)
 select jsonb_build_object('rows',jsonb_array_length(p_rows),'bound',(select count(*) from bound),'compared',count(*),
    'agreed',count(*) filter(where agreed),'agreement',(count(*) filter(where agreed))::numeric/nullif(count(*),0),'minimum',threshold)
 into preview from matches;
 if (preview->>'compared')::int=0 or (preview->>'agreement')::numeric<threshold then
   return jsonb_build_object('registered',false,'reason','insufficient same-year fee agreement','preview',preview); end if;
 perform pg_advisory_xact_lock(hashtextextended(provider.id::text||':'||reg.url,0));

 begin
   select s.* into strict src from pipeline.sources s where s.source_type='provider_fee_schedule' and s.provider_id=provider.id and s.url=reg.url for update;
 exception when no_data_found then
   select distinct s.system_id into strict system_id from pipeline.sources s where s.source_type='provider_fee_schedule' and s.metadata->>'decision'='Decision 162' and s.system_id is not null;
   insert into pipeline.sources(source_type,system_id,provider_id,country_id,url,label,trust_rank,status,metadata)
   values('provider_fee_schedule',system_id,provider.id,provider.country_id,reg.url,reg.label,95,'active',jsonb_build_object(
     'provider_cricos',reg.provider_cricos,'schedule_key',reg.schedule_key,'scope_codes',reg.codes,'decision','Decision 162',
     'facts',jsonb_build_array('international_fee'),'course_identity','exact CRICOS course code within the provider'))
   returning * into src;
 end;
 if src.status<>'active' then raise exception 'Recorded source is held'; end if;
 begin
   select q.* into strict qual from pipeline.course_fact_source_qualifications q where q.source_id=src.id for update;
   if qual.qualification_status<>'qualified' or not('international_fee'=any(qual.admitted_domains)) or qual.provider_cricos is distinct from reg.provider_cricos then
     raise exception 'Existing source qualification requires review'; end if;
   return jsonb_build_object('registered',true,'existing',true,'source_id',src.id,'qualification_id',qual.id,'preview',preview);
 exception when no_data_found then
   insert into pipeline.course_fact_source_qualifications(country_id,source_id,source_key,authority_name,source_class,provider_cricos,
     mapping_strategy,evidence_strategy,qualification_status,admitted_domains,notes,metadata)
   values(provider.country_id,src.id,'fee_schedule_'||src.id,provider.canonical_name,'provider_first_party',reg.provider_cricos,
     'Exact CRICOS course code within the provider','Retained schedule bytes and same-year basis-aware fee preview','qualified',
     array['international_fee'],'Decision 162, C77 basis-aware registration',jsonb_build_object('gate','Decision-162-fee-schedule','identity_authority',false,
     'apply_admitted',true,'search_admitted',false,'scope_codes',reg.codes,'schedule_key',p_schedule,'evidence_id',artifact.id,'sha256',p_sha256,'preview',preview))
   returning * into qual;
 end;
 insert into pipeline.admin_control_events(area,action,target,detail) values('sources','fee_schedule_source_register','pipeline.sources:'||src.id,
   jsonb_build_object('schedule',p_schedule,'evidence_id',artifact.id,'sha256',p_sha256,'qualification_id',qual.id,'preview',preview));
 return jsonb_build_object('registered',true,'existing',false,'source_id',src.id,'qualification_id',qual.id,'preview',preview);
end $fn$;
revoke all on function security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb) from public,anon,authenticated,service_role;
create function public.svc_fee_schedule_source_register_v1(p_schedule text,p_config jsonb,p_evidence uuid,p_sha256 text,p_rows jsonb)
returns jsonb language sql security definer set search_path='' as $fn$
 select security.fee_schedule_source_register_v1(p_schedule,p_config,p_evidence,p_sha256,p_rows);
$fn$;
revoke all on function public.svc_fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.svc_fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb) to service_role;

insert into pipeline.release_records(release,migration_version,functions)
select 's1711','20261213125500',jsonb_object_agg(f,md5(pg_get_functiondef(f::regprocedure))) from unnest(array[
 'public.svc_module_compare_submit_v1(uuid,integer,text,text,text)',
 'security.engine_module_comparison_v1(text,jsonb,jsonb)',
 'security.engine_module_observation_v1(pipeline.module_comparison_cases,jsonb,jsonb,text)',
 'security.engine_module_qualify_v1(uuid,integer,uuid,text,text)',
 'security.mapping_module_activate_service_v1(uuid,text,integer,text)',
 'security.mapping_module_field_v1(text)',
 'security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)',
 'security.engine_entry_column_v1(text,text,text)',
 'security.module_reference_hash_v1(text,uuid,uuid,uuid)',
 'public.svc_entry_matrix_compare_case_v1(uuid)',
 'security.engine_entry_passage_v1(jsonb,text,text)',
 'public.svc_module_compare_case_v1(uuid,text,uuid,bigint,jsonb)',
 'security.module_comparison_prepare_v1(uuid,text)','security.reviewed_module_cohort_v1(uuid,text)',
 'security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)','public.svc_fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)']) f;
