-- CF-247 s1656 executed cases. Runs only inside a rolled-back rehearsal after 20261213101000. Every save, domain and cycle row here rolls back.
create temp table s1656_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare ade uuid := 'de2201a1-69ee-40ff-b6aa-0e54e535e6c0'; cqu uuid := 'f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6'; r jsonb; q0 jsonb; ok boolean; v_n int;
begin
  -- 1 Adelaide v7 on job 87bfd05e (C75 subset): fees and intakes judged on their own; a pass of either is saved
  select count(*) into v_n from pipeline.uni_adapter_mapping_versions where provider_id = ade;
  r := security.uni_adapter_mapping_qualify_v2(ade, 7, '87bfd05e-8224-4f42-9e4a-f57d8d404bbb', 's1656 rolled-back test', 'admitted_subset');
  insert into s1656_t values (1, 'per-module judgement: modules_passed listed; passed = any module; saved when a draft passes either',
    jsonb_typeof(r->'modules_passed') = 'array' and (r->>'passed')::boolean = (jsonb_array_length(r->'modules_passed') > 0)
    and jsonb_typeof(r->'fee_basis_agree') = 'number'
    and ((r->>'passed')::boolean is false or jsonb_typeof(r->'saved') <> 'null' or (select state from pipeline.uni_adapter_mapping_versions where provider_id = ade and version = 7) <> 'draft'),
    jsonb_build_object('modules_passed', r->'modules_passed', 'fee_agree', r->'fee_agree', 'fee_basis_agree', r->'fee_basis_agree', 'fee_disagree', r->'fee_disagree',
                       'fee_period_disagree', r->'fee_period_disagree', 'fee_pilot_read', r->'fee_pilot_read', 'subset', r->'subset',
                       'sample', (select jsonb_agg(s->>'verdict') from jsonb_array_elements(coalesce(r->'sample', '[]')) s), 'saved', r->'saved'));
  -- 2 the service refuses a module the qualification did not pass
  select qualification into q0 from pipeline.uni_adapter_mapping_versions where provider_id = ade and version = 6;
  update pipeline.uni_adapter_mapping_versions set qualification = q0 || jsonb_build_object('against_admitted', (q0->'against_pilot') || jsonb_build_object('modules_passed', '["intakes"]'::jsonb))
   where provider_id = ade and version = 6;
  r := security.mapping_module_activate_service_v1(ade, 'fees', 6, 's1656 rolled-back test');
  insert into s1656_t values (2, 'service: MODULE_NOT_PASSED for a module the qualification did not pass', r->>'refused' = 'MODULE_NOT_PASSED', r);
  -- 3 Coordination approves CQU's own content hub; a third-party host is refused and logged
  r := security.provider_extra_domain_service_v1(cqu, 'https://delivery-cqucontenthub.stylelabs.cloud/some/path', 's1656 rolled-back test (COORD-189)');
  ok := (r->>'ok')::boolean is not distinct from true and exists (select 1 from pipeline.provider_extra_domains x where x.provider_id = cqu and x.domain = 'delivery-cqucontenthub.stylelabs.cloud' and x.state = 'approved')
        and exists (select 1 from pipeline.admin_control_events e where e.action = 'extra_domain' and e.detail->>'actor' = 'coordination' and e.detail->>'domain' = 'delivery-cqucontenthub.stylelabs.cloud');
  r := r || jsonb_build_object('third_party', security.provider_extra_domain_service_v1(cqu, 'topuniversities.com', 's1656 rolled-back test'));
  insert into s1656_t values (3, 'extra domain: CQU content hub approved (or refused as third party); topuniversities.com refused THIRD_PARTY_HOST',
    (ok or r->>'refused' = 'THIRD_PARTY_HOST') and r->'third_party'->>'refused' = 'THIRD_PARTY_HOST', r);
  -- 4 a refused daily start is not the day's run
  insert into pipeline.mdg_cycles (id, country_id, provider_ids, reader_version, state, bursts, sources, jobs, report, requested_by, reason, ended_at, started_at)
  values (gen_random_uuid(), (select id from ref.countries where iso_alpha2 = 'AU'), array[ade], 'fields-v1@8a2ea87ea80b', 'ended', '{}', '{}', '[]',
          jsonb_build_object('stop', 'START_REFUSED: s1656 test'), 'mdg-daily-cycle', 's1656 rolled-back test', now(), now());
  r := security.mdg_daily_cycle_due_v1();
  insert into s1656_t values (4, 'a refused daily start does not count as the day''s run',
    (r->>'started_today')::boolean = exists (select 1 from pipeline.mdg_cycles y where y.requested_by = 'mdg-daily-cycle' and coalesce(y.report->>'stop', '') not like 'START_REFUSED%'
                                              and (y.started_at at time zone 'Australia/Melbourne')::date = (now() at time zone 'Australia/Melbourne')::date), r - 'candidates' - 'excluded');
  insert into s1656_t values (5, 'md5s and grants', (select proacl::text from pg_proc where oid = 'security.provider_extra_domain_service_v1(uuid,text,text)'::regprocedure) = '{postgres=X/postgres,service_role=X/postgres}',
    jsonb_build_object('qualify_v2', md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)),
                       'service', md5(pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure)),
                       'due', md5(pg_get_functiondef('security.mdg_daily_cycle_due_v1()'::regprocedure)),
                       'extra_domain', md5(pg_get_functiondef('security.provider_extra_domain_service_v1(uuid,text,text)'::regprocedure))));
end $t$;
