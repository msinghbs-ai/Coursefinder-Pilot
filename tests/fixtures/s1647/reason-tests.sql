-- CF-247 s1647 executed cases. Runs only inside a rolled-back rehearsal after 20261213096000; the crawl rows changed roll back with the transaction.
create temp table s1647_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare cr uuid; a jsonb; b jsonb;
begin
  select c.id into cr from pipeline.ondemand_crawls c where c.id::text like '70cd8230%';
  a := public.svc_ondemand_crawl_reason_v1(cr, 'DIRECT_CHALLENGE:marker:captcha; FIRECRAWL_CHALLENGE:marker:captcha');
  b := public.svc_ondemand_crawl_reason_v1(cr, 'SECOND');
  insert into s1647_t values (1, 'the first reason is kept on the crawl (JCU 70cd8230), a second does not replace it',
    (a->>'recorded')::boolean and not (b->>'recorded')::boolean and (select refused from pipeline.ondemand_crawls where id = cr) like 'DIRECT_CHALLENGE:%', jsonb_build_object('a', a, 'b', b));
  insert into s1647_t values (2, 'grants: owner and service_role; md5', (select proacl::text from pg_proc where oid = 'public.svc_ondemand_crawl_reason_v1(uuid,text)'::regprocedure) = '{postgres=X/postgres,service_role=X/postgres}',
    jsonb_build_object('md5', md5(pg_get_functiondef('public.svc_ondemand_crawl_reason_v1(uuid,text)'::regprocedure))));
end $t$;
