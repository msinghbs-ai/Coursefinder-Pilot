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
  select * into strict c from pipeline.current_module_comparison_cases where id=n;
  raw:=jsonb_build_object('proven',true,'result',jsonb_build_object('edition',x.edition,'intake_year',x.intake_year,'rows',jsonb_build_array(jsonb_build_object(
    'country_code',x.country_code,'qualification_name',x.qualification_name,'study_level',x.level_label,'course_name',x.course_label,
    'min_grade',x.min_grade,'min_value',x.min_value,'grade_scale',x.grade_scale,'benchmark_band',x.benchmark_band,'quote',x.quote,'conditions',x.conditions))));
  obs:=security.engine_module_observation_v1(c,'{}',raw,'entry_tables_v1');
  if security.engine_module_comparison_v1('matrix_compare',c.expected,obs)->>'verdict' is distinct from 'agree' then raise exception 'Stored matrix column failed'; end if;
  raw:=jsonb_set(raw,'{result,rows,0,min_grade}','"neighbouring grade"');
  if security.engine_module_observation_v1(c,'{}',raw,'entry_tables_v1') is not null then raise exception 'Misaligned table value accepted'; end if;
end $matrix$;

-- The retained Melbourne schedule and same-year 26-week course exercise C77. The temporary registration is rolled back.
do $fees$
declare config jsonb; artifact pipeline.evidence_artifacts; receipt jsonb; rows jsonb; existing_source uuid;
begin
 select * into strict artifact from pipeline.evidence_artifacts where id='22e73be3-6b61-4179-8445-8aa508294004';
 select id into strict existing_source from pipeline.sources where provider_id=artifact.entity_id and url=artifact.source_url and source_type='provider_fee_schedule';
 insert into pipeline.fee_schedule_registrations(schedule_key,provider_cricos,url,fee_year,basis,label,reason)
 values('s1711_fee_rehearsal','00116K',artifact.source_url,2027,'annual','C77 retained schedule','Rolled-back rehearsal');
 config:=public.svc_fee_schedule_registrations_v1()->'s1711_fee_rehearsal';
 rows:='[{"course_cricos":"031944F","amount":50560}]';
 receipt:=security.fee_schedule_source_register_v1('s1711_fee_rehearsal',config,artifact.id,artifact.content_hash,rows);
 if not(receipt @> '{"registered":true,"existing":true,"preview":{"compared":1,"agreed":1}}') or (receipt->>'source_id')::uuid<>existing_source then raise exception 'Failed C77 or duplicated the source: %',receipt; end if;
 receipt:=security.fee_schedule_source_register_v1('s1711_fee_rehearsal',config,artifact.id,artifact.content_hash,jsonb_set(rows,'{0,amount}','80000'));
 if not(receipt @> '{"registered":false,"preview":{"compared":1,"agreed":0}}') then raise exception 'Incorrect same-year total passed: %',receipt; end if;
 receipt:=security.fee_schedule_source_register_v1('s1711_fee_rehearsal',config,artifact.id,artifact.content_hash,rows||rows);
 if not(receipt @> '{"registered":false,"preview":{"compared":0}}') then raise exception 'Repeated code counted as independent agreement: %',receipt; end if;
end $fees$;
do $fresh$
declare orig pipeline.evidence_artifacts; evidence uuid; cfg jsonb; first jsonb; again jsonb; address text; rows jsonb;
begin
 select * into strict orig from pipeline.evidence_artifacts where id='22e73be3-6b61-4179-8445-8aa508294004';
 address:=orig.source_url||'?regression=s1711';
 insert into pipeline.evidence_artifacts(evidence_type,entity_id,source_url,storage_path,content_hash,mime_type,metadata)
 values(orig.evidence_type,orig.entity_id,address,'rollback-only/'||gen_random_uuid(),orig.content_hash,orig.mime_type,orig.metadata) returning id into evidence;
 insert into pipeline.fee_schedule_registrations(schedule_key,provider_cricos,url,fee_year,basis,label,reason)
 values('s1711_fee_new','00116K',address,2027,'annual','Regression fixture','Rolled-back fresh registration and retry');
 cfg:=public.svc_fee_schedule_registrations_v1()->'s1711_fee_new';
 rows:='[{"course_cricos":"031944F","amount":50560}]';
 first:=public.svc_fee_schedule_source_register_v1('s1711_fee_new',cfg,evidence,orig.content_hash,rows);
 again:=public.svc_fee_schedule_source_register_v1('s1711_fee_new',cfg,evidence,orig.content_hash,rows);
 if not(first @> '{"registered":true,"existing":false}') or not(again @> '{"registered":true,"existing":true}') or
   first->>'source_id' is distinct from again->>'source_id' or first->>'qualification_id' is distinct from again->>'qualification_id' then
   raise exception 'Fresh idempotent qualification failed % / %', first,again; end if;
 if (select count(*) from pipeline.admin_control_events where action='fee_schedule_source_register' and detail->>'evidence_id'=evidence::text)<>1 then raise exception 'Expected one audited decision'; end if;
end $fresh$;
