-- CF-247 s1651 executed cases. Runs only inside a rolled-back rehearsal after 20261213098000. Any cycle started here rolls back with the transaction.
create temp table s1651_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare ade uuid := 'de2201a1-69ee-40ff-b6aa-0e54e535e6c0'; b text := '8a2ea87ea80b'; r jsonb; ok boolean; v_none uuid; v_unbound record; v_due jsonb; v_cy record;
begin
  -- 1 Adelaide: fees v6 was qualified on the build after its confirmation; intakes v4 is from before (not bound)
  r := security.mdg_cycle_module_plan_v1(ade, b);
  insert into s1651_t values (1, 'module plan: a bound module runs, an unbound one is skipped with its reason',
    r->'fees' = '6'::jsonb and jsonb_typeof(r->'intakes') = 'null' and r->'skipped'->>'intakes' like 'NOT_BOUND_TO_BUILD:%', r);
  -- 2 with no build named every active module runs (a manual start that names no build)
  r := security.mdg_cycle_module_plan_v1(ade, null);
  insert into s1651_t values (2, 'module plan with no build: every active module runs', r->'fees' = '6'::jsonb and r->'intakes' = '4'::jsonb, r);
  -- 3 the daily candidates: each has a module on the build; no university without one; the left-out ones carry their reasons
  v_due := security.mdg_daily_cycle_due_v1();
  insert into s1651_t values (3, 'daily candidates run at least one module on the intended build; excluded ones carry reasons',
    (select bool_and(jsonb_typeof(security.mdg_cycle_module_plan_v1((x #>> '{}')::uuid, b)->'fees') = 'number'
                  or jsonb_typeof(security.mdg_cycle_module_plan_v1((x #>> '{}')::uuid, b)->'intakes') = 'number') from jsonb_array_elements(v_due->'candidates') x) is not false
    and (select bool_and(jsonb_typeof(e.value) = 'object') from jsonb_each(v_due->'excluded') e) is not false
    and not exists (select 1 from jsonb_array_elements(v_due->'candidates') x where v_due->'excluded' ? (x #>> '{}')),
    jsonb_build_object('candidates', v_due->'candidates', 'excluded', v_due->'excluded'));
  -- 4 a start over Adelaide on the build runs fees only: one burst, every job tagged fees
  -- (a live cycle's burst of the same domain and country may be draining; then the case runs in another country, which changes nothing else)
  begin r := security.mdg_cycle_start_v1(array[ade], 's1651 rolled-back test', 'fields-v1@' || b, null);
  exception when sqlstate '55000' then
    r := security.mdg_cycle_start_v1(array[ade], 's1651 rolled-back test', 'fields-v1@' || b, (select c.id from ref.countries c where c.iso_alpha2 = 'NZ'));
  end;
  select * into v_cy from pipeline.mdg_cycles where id = (r->>'cycle')::uuid;
  insert into s1651_t values (4, 'a start runs only the modules that run: fees burst only, jobs tagged fees, domains {fees}',
    (select array_agg(k) from jsonb_object_keys(r->'bursts') k) = array['fees'] and v_cy.domains = array['fees']
    and not exists (select 1 from jsonb_each_text(v_cy.job_domains) x where x.value <> 'fees')
    and jsonb_array_length(v_cy.jobs) = (select count(*) from jsonb_object_keys(v_cy.job_domains)),
    r - 'sources' || jsonb_build_object('domains', v_cy.domains));
  -- 5 a named university with no module to run is refused (22023)
  select p.id into v_none from catalogue.providers p where not exists (select 1 from pipeline.mapping_module_state m where m.provider_id = p.id and m.active_version is not null) limit 1;
  ok := false; begin perform security.mdg_cycle_start_v1(array[v_none], 's1651 rolled-back test', 'fields-v1@' || b, null); exception when sqlstate '22023' then ok := true; end;
  insert into s1651_t values (5, 'a university with no module to run is refused', ok, jsonb_build_object('provider', v_none));
  -- 6 the admit: a job tagged with one module admits only that module; a job not named admits both; helper grants
  insert into s1651_t values (6, 'admit gates each job by its module; helper grants owner and service_role only',
    pg_get_functiondef('security.mdg_cycle_admit_v1(uuid)'::regprocedure) like '%v_dom := coalesce(cy.job_domains->>jb, ''both'');%'
    and pg_get_functiondef('security.mdg_cycle_admit_v1(uuid)'::regprocedure) like '%case when v_dom in (''intakes'', ''both'') then security.reader_job_admit_intakes_governed_v1%'
    and (select proacl::text from pg_proc where oid = 'security.mdg_cycle_module_plan_v1(uuid,text)'::regprocedure) = '{postgres=X/postgres,service_role=X/postgres}',
    jsonb_build_object('start', md5(pg_get_functiondef('security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure)),
                       'admit', md5(pg_get_functiondef('security.mdg_cycle_admit_v1(uuid)'::regprocedure)),
                       'due', md5(pg_get_functiondef('security.mdg_daily_cycle_due_v1()'::regprocedure)),
                       'plan', md5(pg_get_functiondef('security.mdg_cycle_module_plan_v1(uuid,text)'::regprocedure))));
end $t$;
