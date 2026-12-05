-- CF-247 s1645 executed cases. Runs only inside a rolled-back rehearsal after 20261213094500. The tested version is active (not a draft), so no version
-- is saved; anything written rolls back with the transaction.
create temp table s1645_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare prov uuid := 'e47a940d-186f-4a17-bb22-2b794b73248c'; job uuid := 'b75c0b3a-c690-4ac6-802c-cdbfed092ede'; ver int; a jsonb; b jsonb; c jsonb; ok boolean;
begin
  select max(v.version) into ver from pipeline.uni_adapter_mapping_versions v where v.provider_id = prov;
  -- 1 the four-argument v1 is v2 with the pilot baseline, result for result
  a := security.uni_adapter_mapping_qualify_v1(prov, ver, job, 's1645 rolled-back test');
  b := security.uni_adapter_mapping_qualify_v2(prov, ver, job, 's1645 rolled-back test', 'pilot');
  insert into s1645_t values (1, 'v1 equals v2 with the pilot baseline', (a - 'baseline') = (b - 'baseline') and b->>'baseline' = 'pilot', jsonb_build_object('v1', a, 'v2_pilot', b));
  -- 2 the admitted baseline compares the job's pages with the admitted values written from them
  c := security.uni_adapter_mapping_qualify_v2(prov, ver, job, 's1645 rolled-back test', 'admitted');
  insert into s1645_t values (2, 'admitted baseline: pages compared, fees read on both sides, result names its baseline, nothing saved for an active version',
    c->>'baseline' = 'admitted' and (c->>'pages')::int > 0 and (c->>'fee_pilot_read')::int > 0 and jsonb_typeof(c->'saved') = 'null', c);
  -- 3 an unknown baseline is refused
  ok := false;
  begin perform security.uni_adapter_mapping_qualify_v2(prov, ver, job, 'x', 'guess'); exception when sqlstate '22023' then ok := true; end;
  insert into s1645_t values (3, 'an unknown baseline is refused (22023)', ok, null);
  -- 4 the page helper lists usable pages for this university and for UTas
  insert into s1645_t values (4, 'mapping_qualify_pages_v1 lists pages with one course and an admitted fee (the tested university > 0; UTas reported)',
    (security.mapping_qualify_pages_v1(prov)->>'count')::int > 0,
    jsonb_build_object('tested', security.mapping_qualify_pages_v1(prov)->'count', 'utas', security.mapping_qualify_pages_v1('719403bc-6957-4d21-af69-2b3b102df578')->'count'));
  -- 5 grants and definitions
  insert into s1645_t values (5, 'grants: v2 owner only like v1; pages helper owner and service_role; md5',
    (select proacl::text from pg_proc where oid = 'security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure) = '{postgres=X/postgres}',
    jsonb_build_object('v1', md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)'::regprocedure)),
                       'v2', md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)),
                       'pages', md5(pg_get_functiondef('security.mapping_qualify_pages_v1(uuid)'::regprocedure)),
                       'pages_acl', (select proacl::text from pg_proc where oid = 'security.mapping_qualify_pages_v1(uuid)'::regprocedure)));
end $t$;
