-- CF-247 s1648 executed cases. Runs only inside a rolled-back rehearsal after 20261213096500. Any activation here rolls back with the transaction.
create temp table s1648_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare ade uuid := 'de2201a1-69ee-40ff-b6aa-0e54e535e6c0'; r jsonb; ok boolean; other record; before int; nact int; nev int;
begin
  -- 1 Adelaide v6 intakes: 208/220 = 0.9455 agreement, below 0.95: refused and logged
  r := security.mapping_module_activate_service_v1(ade, 'intakes', 6, 's1648 rolled-back test');
  insert into s1648_t values (1, 'below the agreement bar: refused AGREEMENT_BELOW, logged', not (r->>'activated')::boolean and r->>'refused' like 'AGREEMENT_BELOW:%'
    and exists (select 1 from pipeline.admin_control_events e where e.action = 'mapping_module_activate_service_v1' and e.detail->>'refused' like 'AGREEMENT_BELOW:%'), r);
  -- 2 a version bound to another build (or none): refused
  select v.provider_id, v.version into other from pipeline.uni_adapter_mapping_versions v
   where v.state in ('qualified', 'active') and coalesce(v.qualification->>'reader_build', '') <> '8a2ea87ea80b' order by v.qualified_at desc nulls last limit 1;
  r := security.mapping_module_activate_service_v1(other.provider_id, 'fees', other.version, 's1648 rolled-back test');
  insert into s1648_t values (2, 'a version bound to another build is refused BOUND_TO_OTHER_BUILD (or NOT_QUALIFIED)', not (r->>'activated')::boolean and (r->>'refused' like 'BOUND_TO_OTHER_BUILD:%' or r->>'refused' like 'NOT_QUALIFIED:%'), r);
  -- 3 Adelaide v6 fees: agreement 201/201 = 1, coverage 201/210 = 0.957: activated, legacy off for the field, logged as coordination
  select count(*) into nact from pipeline.mapping_module_activations;
  r := security.mapping_module_activate_service_v1(ade, 'fees', 6, 's1648 rolled-back test');
  insert into s1648_t values (3, 'passing module activated: state set, activation logged with actor_label coordination, control event written',
    (r->>'activated')::boolean and (select active_version from pipeline.mapping_module_state where provider_id = ade and module = 'fees') = 6
    and exists (select 1 from pipeline.mapping_module_activations x where x.provider_id = ade and x.module = 'fees' and x.version = 6 and x.actor_label = 'coordination' and x.actor is null)
    and exists (select 1 from pipeline.admin_control_events e where e.action = 'mapping_module_activate_service_v1' and (e.detail->>'activated')::boolean), r);
  -- 4 the same again: refused ALREADY_ACTIVE
  r := security.mapping_module_activate_service_v1(ade, 'fees', 6, 's1648 rolled-back test');
  insert into s1648_t values (4, 'a module already active at that version is refused', r->>'refused' = 'ALREADY_ACTIVE', r);
  -- 5 inputs and grants
  ok := false; begin perform security.mapping_module_activate_service_v1(ade, 'english', 6, 'x'); exception when sqlstate '22023' then ok := true; end;
  begin perform security.mapping_module_activate_service_v1(ade, 'fees', 6, ' '); ok := false; exception when sqlstate '22023' then ok := ok and true; end;
  insert into s1648_t values (5, 'an unsupported module or an empty reason is refused (22023); grants owner and service_role only', ok
    and (select proacl::text from pg_proc where oid = 'security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure) = '{postgres=X/postgres,service_role=X/postgres}',
    jsonb_build_object('md5', md5(pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure))));
end $t$;
