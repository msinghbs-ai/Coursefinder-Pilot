-- CF-247 s1676 executed cases. Runs only inside a rolled-back rehearsal after 20261213106200.
create temp table s1676_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare t0 timestamptz; v_ms numeric; r jsonb; v_c uuid; mon uuid := '543b87b8-f0dd-4bc7-80d6-76252cfaabec'; ok boolean;
begin
  t0 := clock_timestamp(); r := security.layer1_course_lifecycle_list_v1(null); v_ms := extract(epoch from clock_timestamp() - t0) * 1000;
  insert into s1676_t values (1, 'the whole list reads in well under a second', v_ms < 500, jsonb_build_object('ms', round(v_ms), 'courses', jsonb_array_length(r)));
  select g.course_id into v_c from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id where c.provider_id = mon and g.status = 'bound' and c.lifecycle_status = 'active'
     and not exists (select 1 from pipeline.admin_control_events e where e.target = g.course_id::text and e.area = 'layer1') limit 1;
  insert into pipeline.admin_control_events (area, action, target, detail, actor) values ('layer1', 'course_lifecycle_proposal', v_c::text, '{"reason":"no_public_page","by":"s1676 test"}', null);
  ok := security.layer1_course_lifecycle_list_v1(mon) @> jsonb_build_array(jsonb_build_object('course_id', v_c));
  insert into pipeline.admin_control_events (area, action, target, detail, actor, created_at) values ('layer1', 'course_lifecycle_proposal_withdrawn', v_c::text, '{"by":"s1676 test"}', null, clock_timestamp() + interval '1 second');
  insert into s1676_t values (2, 'a proposal is listed; a withdrawal closes it', ok and not security.layer1_course_lifecycle_list_v1(mon) @> jsonb_build_array(jsonb_build_object('course_id', v_c)), '{}'::jsonb);
  insert into s1676_t values (3, 'md5', true, jsonb_build_object('list', md5(pg_get_functiondef('security.layer1_course_lifecycle_list_v1(uuid)'::regprocedure))));
end $t$;
