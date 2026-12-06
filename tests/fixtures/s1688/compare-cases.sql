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
