-- CF-247 s1688. E4 evidence comparisons for English bands, entry matrices and scholarship components and editions.
-- Replaces: security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text), security.mapping_module_activate_service_v1(uuid,text,integer,text), security.mapping_module_field_v1(text).
-- Retires: nothing.
do $pre$
begin
  if md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure))<>'61e355ed7d9ad9dafc881ad7da98737d'
    or md5(pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure))<>'4c159c5fa46da4109af0a7b788e4034b'
    or md5(pg_get_functiondef('security.mapping_module_field_v1(text)'::regprocedure))<>'9a64557b5a0b395074bf665091914c3f'
    then raise exception 's1688 qualification or D56 baseline changed'; end if;
end $pre$;

-- A named band and a minimum in every band have distinct meanings. An unlabelled lowest band never fills four named bands.
create function security.engine_english_bands_v1(p jsonb) returns jsonb language plpgsql immutable set search_path='' as $fn$
declare b jsonb:=coalesce(p->'bands',p->'component_scores','{}'); normalized jsonb:='{}'; item record; key text;
        each_min jsonb; overall jsonb; grade jsonb; scale text;
begin
  if jsonb_typeof(p) is distinct from 'object' or nullif(btrim(p->>'test'),'') is null or jsonb_typeof(b)<>'object' then return null; end if;
  overall:=coalesce(p->'overall',p->'overall_score'); grade:=p->'score_grade';
  if coalesce(jsonb_typeof(overall),'null') not in ('number','null') or (coalesce(jsonb_typeof(overall),'null')='null' and coalesce(jsonb_typeof(grade),'null')<>'string') then return null; end if;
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
revoke all on function security.engine_module_comparison_v1(text,jsonb,jsonb) from public,anon,authenticated,service_role;

create table pipeline.module_comparison_cases (
  id bigint generated always as identity primary key,provider_id uuid not null references catalogue.providers(id),
  module text not null references pipeline.module_registry(module), subject_key text not null, evidence_id uuid not null references pipeline.evidence_artifacts(id),
  evidence_sha256 text not null check(evidence_sha256 ~ '^[0-9a-f]{64}$'), expected jsonb not null, receipt_id bigint references pipeline.admin_control_events(id),
  entry_run_id uuid references pipeline.entry_matrix_runs(id),check(num_nonnulls(receipt_id,entry_run_id)=1),
  unique(provider_id,module,subject_key,evidence_id,entry_run_id),
  unique(provider_id,module,subject_key,evidence_id,receipt_id)
);
comment on table pipeline.module_comparison_cases is 'E4: reviewed, receipt-backed course/test, curriculum or scholarship component examples against which a new reader job is compared.';
create table pipeline.module_comparison_results (
  id bigint generated always as identity primary key,provider_id uuid not null,module text not null,version integer not null,
  job_id uuid not null references pipeline.reader_jobs(id),reader_build text not null,mapping_sha256 text not null, result jsonb not null,saved_at timestamptz not null default now(),
  unique(provider_id,module,version,job_id),foreign key(provider_id,version) references pipeline.uni_adapter_mapping_versions(provider_id,version)
);
comment on table pipeline.module_comparison_results is 'E4: per-module complete denominator, counts, individual disagreements, exact mapping and reader build for D56 and D60.';
revoke all on pipeline.module_comparison_cases,pipeline.module_comparison_results from public,anon,authenticated,service_role;

insert into pipeline.module_registry(module,label,fields,compare_kind,admit_target,qualify,reader_route,reason) values
('english','English requirements','["test","overall","bands","score_grade","subtest_grades"]','band_compare','{"legacy_field":"english","table":"catalogue.course_english_requirements","receipt":"pilot_write_v1"}','{"agreement_setting":"mapping.activate_min_agree","coverage_setting":"mapping.activate_min_coverage"}','fields-v1','C80 compare each test and required band on the same course and evidence'),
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
  insert into pipeline.module_comparison_cases(provider_id,module,subject_key,evidence_id,evidence_sha256,expected,entry_run_id)
    values(x.provider_id,'entry',x.id::text,art.id,art.content_hash,to_jsonb(x)||jsonb_build_object('curriculum_heading',x.qualification_name),run.id)
    on conflict do nothing;
  select id into strict n from pipeline.module_comparison_cases where provider_id=x.provider_id and module='entry' and subject_key=x.id::text and evidence_id=art.id and entry_run_id=run.id;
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
  if p_module='english' and event.detail->>'table'='catalogue.course_english_requirements' then
    select jsonb_build_object('test',t.code,'overall_score',x.overall_score,'component_scores',coalesce(x.component_scores,'{}'),'score_grade',x.score_grade,'subtest_grades',x.subtest_grades,'course_id',c.id,'policy_rule',event.detail->>'policy_rule') into strict expected
      from catalogue.course_english_requirements x join catalogue.courses c on c.id=x.course_id join ref.english_tests t on t.id=x.english_test_id
      where c.provider_id=p_provider and x.id=row_id and x.evidence_id=art.id and x.status='active';
    key:=(expected->>'course_id')||':'||(expected->>'test');
  elsif p_module='entry' and event.detail->>'table'='catalogue.course_entry_requirements' then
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
    key:=(expected->>'stable_key')||':'||(expected->>'component')||':'||(expected->>'academic_year');
  else raise exception 'Receipt table does not match the module'; end if;
  -- A changed baseline is a new reviewed example with a new receipt. Replays retain the original snapshot.
  insert into pipeline.module_comparison_cases(provider_id,module,subject_key,evidence_id,evidence_sha256,expected,receipt_id)
    values(p_provider,p_module,key,art.id,art.content_hash,expected,event.id) on conflict do nothing;
  select id into strict n from pipeline.module_comparison_cases where (provider_id,module,subject_key,evidence_id,receipt_id)=(p_provider,p_module,key,art.id,event.id);
  return n;
end $fn$;
revoke all on function public.svc_module_compare_case_v1(uuid,text,uuid,bigint,jsonb) from public,anon,authenticated;
grant execute on function public.svc_module_compare_case_v1(uuid,text,uuid,bigint,jsonb) to service_role;

-- Read a reviewed quote from the new page output. The receipt may mark one omission with an ellipsis.
-- The surrounding source must independently name the same test and print a complete, unambiguous numeric tuple.
create function security.engine_english_policy_observation_v1(txt text,quoted text,test_code text) returns jsonb language plpgsql immutable set search_path='' as $fn$
declare page text:=lower(regexp_replace(txt,'[[:space:]]+',' ','g')); parts text[]; start_at int; stop_at int;
        snippet text; rest text; total text[]; floor text[]; band text; vals text[]; bands jsonb:='{}'; outrow jsonb; test_pattern text;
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
  test_pattern:=case test_code when 'IELTS' then 'ielts' when 'PTE' then 'pte|pearson test of english' when 'TOEFL_IBT' then 'toefl' end;
  if test_pattern is null or snippet !~* test_pattern or
    (test_code<>'IELTS' and snippet ~* 'ielts') or (test_code<>'PTE' and snippet ~* 'pte|pearson test of english') or
    (test_code<>'TOEFL_IBT' and snippet ~* 'toefl') then return null; end if;
  select array_agg(distinct m[1]) into total from regexp_matches(snippet,'(?:overall(?: score)?|total score)[ :]*(?:of )?([0-9]+(?:[.][0-9]+)?)','g') m;
  if cardinality(total) is distinct from 1 then return null; end if;
  outrow:=jsonb_build_object('test',test_code,'overall',total[1]::numeric);
  select array_agg(distinct m[1]) into floor from regexp_matches(snippet,'(?:no (?:individual )?(?:score|band|component) (?:below|less than|lower than)|minimum(?: score)? in each (?:band|component)(?: of)?)[ :]+([0-9]+(?:[.][0-9]+)?)','g') m;
  if cardinality(floor)>1 then return null; end if;
  if cardinality(floor)=1 then outrow:=outrow||jsonb_build_object('min_each',floor[1]::numeric); end if;
  foreach band in array array['listening','reading','speaking','writing'] loop
    select array_agg(distinct m[1]) into vals from regexp_matches(snippet,band||'[ :]+([0-9]+(?:[.][0-9]+)?)','g') m;
    if cardinality(vals)>1 then return null; end if;
    if cardinality(vals)=1 then bands:=bands||jsonb_build_object(band,vals[1]::numeric); end if;
  end loop;
  return outrow||jsonb_build_object('bands',bands);
end $fn$;
revoke all on function security.engine_english_policy_observation_v1(text,text,text) from public,anon,authenticated,service_role;

-- Re-read output only. The expected score, amount or grade never selects a winning observation.
create function security.engine_module_observation_v1(c pipeline.module_comparison_cases,mapping jsonb,o jsonb,route text)
returns jsonb language plpgsql stable set search_path='' as $fn$
declare obs jsonb; item jsonb; candidate jsonb; choices jsonb:='[]'; contents text; heading text; line text; parts text[]; editions text[];
        section boolean; money text; edition text; match_count int; v_course_id uuid; policy jsonb; rule jsonb; lvl jsonb; selector jsonb; score text;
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
      elsif selector is null and rule ? 'level' and lower(coalesce(rule->>'rule_id','')) ~ '(default|std)$' then proof:=true;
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
revoke all on function security.engine_module_observation_v1(pipeline.module_comparison_cases,jsonb,jsonb,text) from public,anon,authenticated,service_role;

create function public.svc_module_compare_submit_v1(p_provider uuid,p_version int,p_module text,p_reason text,p_route text default null) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare v pipeline.uni_adapter_mapping_versions; reg pipeline.module_registry; ids uuid[]; route text; job uuid:=gen_random_uuid(); label text;
        settings jsonb; maps jsonb; quals jsonb; sample jsonb; reference jsonb;
begin
  if nullif(btrim(p_reason),'') is null then raise exception 'Comparison reason required'; end if;
  select * into strict reg from pipeline.module_registry where module=p_module and compare_kind in ('band_compare','matrix_compare','component_compare');
  select * into strict v from pipeline.uni_adapter_mapping_versions where provider_id=p_provider and version=p_version and state<>'retired';
  select array_agg(distinct evidence_id order by evidence_id) into ids from pipeline.module_comparison_cases where provider_id=p_provider and module=p_module;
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
revoke all on function public.svc_module_compare_submit_v1(uuid,int,text,text,text) from public,anon,authenticated;
grant execute on function public.svc_module_compare_submit_v1(uuid,int,text,text,text) to service_role;

create function security.engine_module_qualify_v1(p_provider uuid,p_version int,p_job uuid,p_module text,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare m pipeline.uni_adapter_mapping_versions; j pipeline.reader_jobs; reg pipeline.module_registry; sig text; output jsonb; observed jsonb;
        c pipeline.module_comparison_cases; verified boolean; verdict jsonb; details jsonb:='[]'; total int:=0; attempted int:=0; agree int:=0; result jsonb;
        coverage numeric; agreement numeric; minimum int; active_evidence uuid[]; saved integer; reason text; manifest pipeline.reader_job_manifests; identity_hash text;
begin
  if nullif(btrim(p_reason),'') is null then raise exception 'Qualification reason required'; end if;
  select * into strict reg from pipeline.module_registry where module=p_module and compare_kind in ('band_compare','matrix_compare','component_compare');
  select * into strict m from pipeline.uni_adapter_mapping_versions where provider_id=p_provider and version=p_version;
  select * into strict j from pipeline.reader_jobs where id=p_job;
  select * into strict manifest from pipeline.reader_job_manifests where job_id=p_job;
  sig:=encode(sha256(convert_to(m.mapping::text,'UTF8')),'hex');
  if j.state<>'done' or coalesce(j.reader_build,'') !~ '^[0-9a-f]{12}$' or not exists(select from jsonb_array_elements(manifest.mappings) mp
      where mp->>'provider_id'=p_provider::text and mp->>'mapping_version'=p_version::text and mp->>'mapping_sha256'=sig)
     or not (j.route=replace(reg.reader_route,'-','_') or (p_module in ('english','entry') and j.route='page_text_v1')) then
    return jsonb_build_object('passed',false,'reason','Completed job on the declared mapping and route required'); end if;
  -- Each distinct current case is in the denominator, including a missing job item. No cherry-picked subset of one mapping qualifies the module.
  for c in select distinct on (subject_key,evidence_id) * from pipeline.module_comparison_cases where provider_id=p_provider and module=p_module
     order by subject_key,evidence_id,id desc loop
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
    details:=details||jsonb_build_object('case_id',c.id,'evidence',c.evidence_id,'receipt',c.receipt_id,'entry_run',c.entry_run_id,'observed',observed,'comparison',verdict);
  end loop;
  minimum:=ceil(security.pipeline_num_v1('mapping.compare_min_cases',2))::int;
  coverage:=attempted::numeric/nullif(total,0); agreement:=agree::numeric/nullif(attempted,0);
  result:=jsonb_build_object('module',p_module,'version_tested',p_version,'job',p_job,'reader_build',j.reader_build,'baseline','admitted','cases',total,'compared',attempted,'agreed',agree,
    'agreement',agreement,'coverage',coverage,'details',details,'passed',coalesce(total>=minimum and agreement>=security.pipeline_num_v1(reg.qualify->>'agreement_setting',0.95)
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
values('pipeline','mapping.compare_min_cases','Minimum evidenced module comparison cases','Smallest reviewed denominator for English, entry or scholarship qualification. Missing results count against coverage.','number','2',1,1000,'cases',3538,'Job sizes','security.engine_module_qualify_v1','E4 qualification');

-- Preserve the existing fee/intake entry point. Explicit module baseline selects the E4 comparator. Activation still requires D56.
do $integrate$
declare d text:=pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure);
        a text:=pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure); first_guard text; gate_start int; gate_end int;
begin
  first_guard:=substring(d from 'begin[[:space:]]+if current_user.*?end if;');
  if first_guard is null then raise exception 'Qualification role-check anchor missing'; end if;
  d:=replace(d,first_guard,first_guard||$branch$
  if p_baseline in ('english','entry','scholarships') then
    return security.engine_module_qualify_v1(p_provider,p_version,p_job,p_baseline,p_reason);
  end if;$branch$);
  execute d;
  first_guard:='if p_module is null or p_module not in (''fees'', ''intakes'') then';
  if strpos(a,first_guard)=0 then raise exception 'D56 module anchor missing'; end if;
  a:=replace(a,first_guard, 'if p_module is null or p_module not in (''fees'',''intakes'',''english'',''entry'',''scholarships'') then');
  gate_start:=strpos(a,'  q := coalesce(v.qualification'); gate_end:=strpos(a,'  if v_why is not null');
  if gate_start=0 or gate_end<=gate_start then raise exception 'D56 evidence gate anchors missing'; end if;
  a:=left(a,gate_start-1)||$guard$
  if p_module in ('english','entry','scholarships') then
    select x.result,x.reader_build,x.saved_at into r_mq from pipeline.module_comparison_results x where (x.provider_id,x.module,x.version)=(p_provider,p_module,p_version)
      and x.mapping_sha256=encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex') order by x.saved_at desc,x.id desc limit 1;
    r:=r_mq.result; v_agree:=(r->>'agreement')::numeric; v_cov:=(r->>'coverage')::numeric;
    v_figs:=jsonb_build_object('module',p_module,'agreement',v_agree,'coverage',v_cov,'intended_build',v_build,'bound_build',r_mq.reader_build,'job',r->'job','version_tested',r->'version_tested');
    v_why:=case when v.state not in ('qualified','active') then 'NOT_QUALIFIED' when v_conf.id is null then 'BUILD_NOT_CONFIRMED'
      when r_mq.reader_build is distinct from v_build then 'WRONG_BUILD' when r_mq.saved_at<v_conf.confirmed_at then 'REQUALIFY_ON_CONFIRMED_BUILD'
      when r->'passed' is distinct from 'true'::jsonb then 'COMPARISON_DID_NOT_PASS'
      when (r->>'cases')::int<ceil(security.pipeline_num_v1('mapping.compare_min_cases',2)) then 'INSUFFICIENT_EVIDENCE'
      when v_agree is null or v_cov is null or v_agree<v_min_agree or v_cov<v_min_cov then 'BELOW_D56_MINIMUM'
      when exists(select from pipeline.mapping_module_state x where x.provider_id=p_provider and x.module=p_module and x.active_version=p_version) then 'ALREADY_ACTIVE' end;
  else
$guard$||substring(a from gate_start for gate_end-gate_start)||E'  end if;\n'||substring(a from gate_end);
  execute a;
end $integrate$;
insert into pipeline.release_records(release,migration_version,functions)
select 's1688','20261213120000',jsonb_object_agg(s,md5(pg_get_functiondef(s::regprocedure))) from unnest(array['security.engine_entry_column_v1(text,text,text)','public.svc_entry_matrix_compare_case_v1(uuid)','security.mapping_module_field_v1(text)',
'security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)','security.mapping_module_activate_service_v1(uuid,text,integer,text)',
'security.engine_entry_passage_v1(jsonb,text,text)','security.engine_english_policy_observation_v1(text,text,text)','security.engine_english_bands_v1(jsonb)','security.engine_module_comparison_v1(text,jsonb,jsonb)','public.svc_module_compare_case_v1(uuid,text,uuid,bigint,jsonb)','public.svc_module_compare_submit_v1(uuid,integer,text,text,text)',
'security.engine_module_observation_v1(pipeline.module_comparison_cases,jsonb,jsonb,text)','security.engine_module_qualify_v1(uuid,integer,uuid,text,text)']) s;
-- Rollback regression cases independent of any institution's configuration.
do $cases$
declare v jsonb; e jsonb:='{"test":"IELTS","overall":6.5,"min_each":6}'; m jsonb:='{"country_code":"IN","qualification_name":"Standard XII","curriculum_heading":"CBSE","min_value":80,"grade_scale":"percent"}';
  a jsonb:='{"stable_key":"award-one","component":"living_allowance","basis":"annual","academic_year":2027,"is_maximum":false,"amount":30000,"currency":"AUD","publish":false}';
begin
  if security.mapping_module_field_v1('entry') is distinct from 'entry_requirements' or security.mapping_module_field_v1('delivery') is distinct from 'delivery' then raise exception 'D56 entry or legacy field unavailable'; end if;
  if security.engine_module_comparison_v1('band_compare',e,'{"test":"IELTS","overall_score":6.5,"component_scores":{"writing":6,"reading":6,"listening":6,"speaking":6}}')->>'verdict'<>'agree' then raise exception 'Explicit equal bands failed'; end if;
  if security.engine_module_comparison_v1('band_compare',e,'{"test":"IELTS","overall":6.5,"lowest_band":6}')->>'verdict'='agree' then raise exception 'An unlabelled floor was treated as all four components'; end if;
  if security.engine_module_comparison_v1('matrix_compare',m,m-'curriculum_heading')->>'verdict'='agree' or security.engine_module_comparison_v1('matrix_compare',m,m||'{"grade_scale":"GPA"}')->>'verdict'='agree' then raise exception 'Ungrounded curriculum or wrong scale accepted'; end if;
  if security.engine_module_comparison_v1('component_compare',a,a||'{"academic_year":2026}')->>'verdict'='agree' or security.engine_module_comparison_v1('component_compare',a,a||'{"component":"tuition_offset"}')->>'verdict'='agree' or security.engine_module_comparison_v1('component_compare',a,a||'{"publish":true}')->>'verdict'='agree' then raise exception 'Wrong edition, component or publication status accepted'; end if;
end $cases$;

-- Exercise an existing, independently receipted scholarship specimen against the actual stored page reader.
do $stored$
declare f record; c pipeline.module_comparison_cases; outrow jsonb; got jsonb; proof jsonb; case_id bigint;
begin
  select v.provider_id,v.mapping,fx.* into strict f from pipeline.uni_adapter_mapping_versions v
    cross join lateral jsonb_to_recordset(v.mapping#>'{scholarships,fixtures}') as fx(expected jsonb,evidence_id uuid,receipt bigint)
    where fx.expected ? 'amount' and not fx.expected ? 'hold' and exists(select from pipeline.reader_job_results raw where raw.evidence_id=fx.evidence_id and raw.route='page_text_v1' and raw.status='ok')
    order by v.version desc limit 1;
  case_id:=public.svc_module_compare_case_v1(f.provider_id,'scholarships',f.evidence_id,f.receipt,'{}');
  select * into strict c from pipeline.module_comparison_cases where id=case_id;
  select output into strict outrow from pipeline.reader_job_results raw where raw.evidence_id=c.evidence_id and raw.evidence_sha256=c.evidence_sha256 and raw.route='page_text_v1' and raw.status='ok' order by recorded_at desc limit 1;
  got:=security.engine_module_observation_v1(c,f.mapping,outrow,'page_text_v1');
  proof:=security.engine_module_comparison_v1('component_compare',c.expected,got);
  if proof->>'verdict' is distinct from 'agree' then raise exception 'Stored award page did not reproduce the reviewed component and edition: %',proof; end if;
end $stored$;

-- A held, printed amount does not clear a Layer 4 publication decision.
do $hold$
declare f record; case_id bigint; c pipeline.module_comparison_cases;
begin
  select v.provider_id,fx.* into strict f from pipeline.uni_adapter_mapping_versions v
    cross join lateral jsonb_to_recordset(v.mapping#>'{scholarships,fixtures}') as fx(expected jsonb,evidence_id uuid,receipt bigint)
    where fx.expected @> '{"hold":"Layer 4","publish":false}' order by v.version desc limit 1;
  case_id:=public.svc_module_compare_case_v1(f.provider_id,'scholarships',f.evidence_id,f.receipt,'{}');
  select * into strict c from pipeline.module_comparison_cases where id=case_id;
  if not c.expected @> '{"hold":"Layer 4","publish":false}' then raise exception 'Registration lost the receipt hold'; end if;
  if security.engine_module_comparison_v1('component_compare',c.expected,c.expected-'hold')->>'verdict' is distinct from 'disagree' then
    raise exception 'Missing hold proof qualified a held amount'; end if;
end $hold$;

-- Use an admitted research-course receipt, the matching mapping and the independently stored policy page.
do $english$
declare f record; c pipeline.module_comparison_cases; answer jsonb; case_id bigint; m jsonb;
begin
  select v.provider_id,v.mapping,event.id receipt,raw.evidence_id,raw.output into strict f from pipeline.uni_adapter_mapping_versions v
    join catalogue.providers p on p.id=v.provider_id and p.canonical_name='Charles Sturt University'
    join pipeline.admin_control_events event on event.detail->>'policy_rule'='CSU-HDR' and event.detail->>'contract'='pilot_write_v1'
    join pipeline.reader_job_results raw on raw.evidence_id=(event.detail#>>'{evidence,id}')::uuid and raw.evidence_sha256=event.detail#>>'{evidence,sha256}' and raw.route='page_text_v1' and raw.status='ok'
    where v.mapping ? 'english' order by v.version desc,event.id desc limit 1;
  case_id:=public.svc_module_compare_case_v1(f.provider_id,'english',f.evidence_id,f.receipt,'{}');
  select * into strict c from pipeline.module_comparison_cases where id=case_id;
  answer:=security.engine_module_observation_v1(c,f.mapping,f.output,'page_text_v1');
  if security.engine_module_comparison_v1('band_compare',c.expected,answer)->>'verdict' is distinct from 'agree' then raise exception 'Admitted HDR band failed independent source comparison: %',answer; end if;
  m:=jsonb_set(f.mapping,'{english,levels,HDR,IELTS,overall}','8');
  if security.engine_module_observation_v1(c,m,f.output,'page_text_v1') is not null then raise exception 'Unprinted configured band was accepted'; end if;
end $english$;

-- Compare the course admission against the literal line in its own programme section.
do $course_policy$
declare f record; c pipeline.module_comparison_cases; spec jsonb; obs jsonb; case_id bigint;
begin
  select x.course_id,course.provider_id,x.kind,x.audience,x.quote,t.output,x.evidence_id,e.id receipt into strict f
    from catalogue.course_entry_requirements x join catalogue.courses course on course.id=x.course_id
    join pipeline.admin_control_events e on e.detail->>'contract'='pilot_write_v1' and e.detail->>'table'='catalogue.course_entry_requirements' and e.detail->>'row_id'=x.id::text
    join pipeline.reader_job_results t on t.evidence_id=x.evidence_id and t.evidence_sha256=e.detail#>>'{evidence,sha256}' and t.route='page_text_v1' and t.status='ok'
    where x.status='active' and x.quote='Arts (QA) English.' and t.output->>'title' like '%International Baccalaureate%' and t.output ? 'headings' order by e.id limit 1;
  case_id:=public.svc_module_compare_case_v1(f.provider_id,'entry',f.evidence_id,f.receipt,'{"curriculum_heading":"Arts"}');
  select * into strict c from pipeline.module_comparison_cases where id=case_id;
  spec:=jsonb_build_object('entry',jsonb_build_object('policy_rules',jsonb_build_array(jsonb_build_object('course_ids',jsonb_build_array(f.course_id),
    'curriculum_heading','Arts','quote',f.quote,'kind',f.kind,'audience',f.audience))));
  obs:=security.engine_module_observation_v1(c,spec,f.output,'page_text_v1');
  if security.engine_module_comparison_v1('matrix_compare',c.expected,obs)->>'verdict' is distinct from 'agree' then raise exception 'Stored Queen''s course policy failed: % %',c.expected,obs; end if;
  if security.engine_module_observation_v1(c,jsonb_set(spec,'{entry,policy_rules,0,curriculum_heading}','"Smith Commerce"'),f.output,'page_text_v1') is not null then
    raise exception 'Neighbouring programme inherited the Arts line'; end if;
  if security.engine_module_observation_v1(c,jsonb_set(spec,'{entry,policy_rules,0,course_ids}','[]'),f.output,'page_text_v1') is not null then raise exception 'Unbound course received the policy'; end if;
end $course_policy$;

do $matrix$
declare x catalogue.provider_entry_matrix; c pipeline.module_comparison_cases; n bigint; raw jsonb; obs jsonb;
begin
  select x0.* into strict x from catalogue.provider_entry_matrix x0 join pipeline.entry_matrix_runs r on r.id=x0.run_id and r.content_hash=x0.content_hash and r.state='done' and r.rows_admitted>0
    join pipeline.evidence_artifacts a on a.id=x0.evidence_id and a.content_hash=x0.content_hash and a.storage_path is not null
    where x0.status='active' and x0.country_code is not null and x0.qualification_name='GaoKao' and security.engine_entry_column_v1(x0.quote,x0.qualification_name,x0.min_grade) limit 1;
  n:=public.svc_entry_matrix_compare_case_v1(x.id);
  select * into strict c from pipeline.module_comparison_cases where id=n;
  raw:=jsonb_build_object('proven',true,'result',jsonb_build_object('edition',x.edition,'intake_year',x.intake_year,'rows',jsonb_build_array(jsonb_build_object(
    'country_code',x.country_code,'qualification_name',x.qualification_name,'study_level',x.level_label,'course_name',x.course_label,
    'min_grade',x.min_grade,'min_value',x.min_value,'grade_scale',x.grade_scale,'benchmark_band',x.benchmark_band,'quote',x.quote,'conditions',x.conditions))));
  obs:=security.engine_module_observation_v1(c,'{}',raw,'entry_tables_v1');
  if security.engine_module_comparison_v1('matrix_compare',c.expected,obs)->>'verdict' is distinct from 'agree' then raise exception 'Stored matrix column failed'; end if;
  raw:=jsonb_set(raw,'{result,rows,0,min_grade}','"neighbouring grade"');
  if security.engine_module_observation_v1(c,'{}',raw,'entry_tables_v1') is not null then raise exception 'Misaligned table value accepted'; end if;
end $matrix$;
