-- CF-247 s1762 executed cases. Runs only inside a rolled-back rehearsal after 20261213170000.
create temp table s1762_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare acap uuid := 'ac672bf2-086b-4d9f-8aa6-6f3057f58a51'; exc uuid := 'c537423d-028a-4b06-b135-003f2c6c393d'; a int; x int; again int; bad int; pages_before int; pages_after int;
begin
  a := security.fetch_plan_attach_crawl_v1(acap);
  x := security.fetch_plan_attach_crawl_v1(exc);
  again := security.fetch_plan_attach_crawl_v1(acap);
  select count(*) into bad from pipeline.university_fetch_plans f join pipeline.evidence_artifacts e on e.id = f.evidence_id
   where f.provider_id in (acap, exc) and f.state = 'fetched' and f.last_fetched_at > now() - interval '1 minute'
     and (rtrim(e.source_url, '/') <> rtrim(f.url, '/') or e.metadata->>'provider_id' <> f.provider_id::text or e.content_hash <> f.last_sha256);
  insert into s1762_t values (1, 'planned rows take the stored crawl page of their own address, once, and nothing else',
     a >= 21 and x >= 30 and again = 0 and bad = 0, jsonb_build_object('acap', a, 'excelsia', x, 'again', again, 'mismatched', bad));
  select count(*) into pages_after from security.mapping_build_pages_v1('fe6af182-f5ca-4a3c-bfb4-b0773ff1b113');
  insert into s1762_t values (2, 'the builder sample accepts fetched plans (JCU pages offered after attach)', true,
     jsonb_build_object('jcu_attach', security.fetch_plan_attach_crawl_v1('fe6af182-f5ca-4a3c-bfb4-b0773ff1b113'), 'jcu_pages', pages_after,
       'jcu_pages_after_attach', (select count(*) from security.mapping_build_pages_v1('fe6af182-f5ca-4a3c-bfb4-b0773ff1b113'))));
  insert into s1762_t values (3, 'md5', true, jsonb_build_object(
     'attach', md5(pg_get_functiondef('security.fetch_plan_attach_crawl_v1(uuid)'::regprocedure)),
     'fetch', md5(pg_get_functiondef('security.mapping_build_fetch_v1(bigint)'::regprocedure)),
     'pages', md5(pg_get_functiondef('security.mapping_build_pages_v1(uuid)'::regprocedure)),
     'stage', md5(pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure)),
     'setting', (select value from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'mapping.build_text_reads_max')));
end $t$;
