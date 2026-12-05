-- CF-247 s1677 executed cases. Runs only inside a rolled-back rehearsal after 20261213106700.
create temp table s1677_t (n int, name text, pass boolean, detail jsonb);
do $t$
begin
  insert into s1677_t values (1, 'page_scripts objects are live', to_regclass('pipeline.page_script_reads') is not null
     and to_regprocedure('security.page_scripts_read_v1(uuid,text,text)') is not null and to_regprocedure('public.svc_page_scripts_store_v1(uuid,jsonb,text)') is not null, '{}'::jsonb);
  insert into s1677_t values (2, 'the s1676 lifecycle list is unchanged (withdrawal included)',
     md5(pg_get_functiondef('security.layer1_course_lifecycle_list_v1(uuid)'::regprocedure)) like '7d059e6b%'
     and pg_get_functiondef('security.layer1_course_lifecycle_list_v1(uuid)'::regprocedure) like '%course_lifecycle_proposal_withdrawn%', '{}'::jsonb);
  insert into s1677_t values (3, 'grants: service role only', not has_function_privilege('authenticated', 'security.page_scripts_read_v1(uuid,text,text)', 'execute')
     and has_function_privilege('service_role', 'public.svc_page_scripts_store_v1(uuid,jsonb,text)', 'execute'), '{}'::jsonb);
  insert into s1677_t values (4, 'md5', true, jsonb_build_object('read', md5(pg_get_functiondef('security.page_scripts_read_v1(uuid,text,text)'::regprocedure)),
     'store', md5(pg_get_functiondef('public.svc_page_scripts_store_v1(uuid,jsonb,text)'::regprocedure))));
end $t$;
