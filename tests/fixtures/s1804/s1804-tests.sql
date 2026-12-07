-- CF-247 s1804 executed cases. Runs only inside a rolled-back rehearsal after 20261213247000.
create temp table s1804_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare r jsonb; b record; cqu uuid := 'f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6'; csu uuid := 'f34fae5e-b5b9-4c82-a6ca-44bf0803020e';
begin
  insert into s1804_t values (1, 'the mapping check accepts identity.rule course_code with a pattern of one capture group, and refuses it without one',
    (security.uni_adapter_mapping_check_v1('{"page_view":{"type":"none"},"discovery":{"method":"schedule"},"identity":{"rule":"course_code","course_code_pattern":"/courses/(?:view/)?([A-Za-z]{2}[0-9]{2})(?:/|$)"}}'::jsonb)->'errors') = '[]'::jsonb
    and (security.uni_adapter_mapping_check_v1('{"page_view":{"type":"none"},"discovery":{"method":"schedule"},"identity":{"rule":"course_code"}}'::jsonb)->'errors') ? 'identity.course_code_pattern is needed for course_code',
    security.uni_adapter_mapping_check_v1('{"page_view":{"type":"none"},"discovery":{"method":"schedule"},"identity":{"rule":"course_code"}}'::jsonb));
  -- CQU: its active intakes mapping names the pattern (rolled back), so its own course codes bind from the bound page addresses
  update pipeline.uni_adapter_mapping_versions v set mapping = jsonb_set(v.mapping, '{identity,course_code_pattern}', to_jsonb('/courses/(?:view/)?([A-Za-z]{2}[0-9]{2})(?:/|$)'::text), true)
   where v.provider_id = cqu and v.version = (select s.active_version from pipeline.mapping_module_state s where s.provider_id = cqu and s.module = 'intakes');
  r := public.svc_fee_schedule_preview('00219C', 2027, '[{"course_cricos":"CL87","title":"Diploma of Business Studies","amount":30000},{"course_cricos":"CF36","title":"Diploma of Arts","amount":28000},{"course_cricos":"CL91","title":"Bachelor of Nursing","amount":36000}]'::jsonb);
  insert into s1804_t values (2, 'CQU rows bind by the university''s own course code from the bound page; a code on two course pages is a conflict, not bound',
    (r->>'bound')::int = 2 and r->'bound_by'->>'course_code' = '2' and jsonb_array_length(r->'identity_conflicts') = 1 and r->'identity_conflicts'->0->>'conflict' = 'code_on_several_course_pages', r);
  select * into b from security.fee_schedule_bind_v1(csu, '120702B', 'Master of Nursing (Pre-Registration)');
  insert into s1804_t values (3, 'CSU: a CRICOS the course page does not carry, with the title naming a course of another CRICOS, is a conflict for Layer 4',
    b.course_id is null and b.conflict = 'cricos_differs_from_course_page' and b.conflict_course = '52c7b620-01ca-45f7-99a0-7f06d6b84d14', to_jsonb(b));
  select * into b from security.fee_schedule_bind_v1(csu, '120702E', 'Master of Nursing (Pre-Registration)');
  insert into s1804_t values (4, 'a CRICOS printed on the course page binds', b.course_id = '52c7b620-01ca-45f7-99a0-7f06d6b84d14' and b.bound_by = 'cricos', to_jsonb(b));
  insert into s1804_t values (5, 'the qualification schedule route reads the provider''s qualified schedule source', security.mapping_schedule_route_v1(csu) ? 'passed',
    jsonb_build_object('csu', security.mapping_schedule_route_v1(csu), 'cqu', security.mapping_schedule_route_v1(cqu)));
  insert into s1804_t values (6, 'register, apply and qualify carry the changes',
    pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure) like '%schedule_only_bound_rows%'
    and pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure) like '%course_identity_conflicts%'
    and pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure) like '%fee_schedule_route%', '{}'::jsonb);
end $t$;
