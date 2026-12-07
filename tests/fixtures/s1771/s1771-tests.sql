-- CF-247 s1771 executed cases. Runs only inside a rolled-back rehearsal after 20261213190000.
create temp table s1771_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare anu uuid; run uuid; g jsonb; again jsonb; offhost int;
begin
  select id into anu from catalogue.providers where display_name = 'Australian National University';
  select r.id into run from pipeline.university_runs r where r.provider_id = anu order by r.started_at desc limit 1;
  g := security.university_run_plan_gate_v1(run);
  insert into s1771_t values (1, 'ANU: the plan stage plans its official links and bound pages; the 0.9 gate passes',
     coalesce((g->>'passed')::boolean, false) and (g->>'planned_courses')::int >= 0.9 * (g->>'linked_courses')::int and (g->>'min')::numeric = 0.9, g);
  again := security.university_run_plan_links_v1(anu);
  select count(*) into offhost from pipeline.university_fetch_plans f where f.provider_id = anu and f.created_at > now() - interval '1 minute'
     and security.provider_page_host_v1(anu, f.url) <> 'own';
  insert into s1771_t values (2, 'a second pass plans nothing new; no off-host address is planned',
     (again->>'planned_from_links')::int = 0 and offhost = 0, again || jsonb_build_object('off_host', offhost));
  insert into s1771_t values (3, 'md5', true, jsonb_build_object(
     'links', md5(pg_get_functiondef('security.university_run_plan_links_v1(uuid)'::regprocedure)),
     'gate', md5(pg_get_functiondef('security.university_run_plan_gate_v1(uuid)'::regprocedure))));
end $t$;
