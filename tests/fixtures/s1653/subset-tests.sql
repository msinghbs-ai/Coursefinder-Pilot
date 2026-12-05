-- CF-247 s1653 executed cases. Runs only inside a rolled-back rehearsal after 20261213099500. Any save or update here rolls back.
create temp table s1653_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare mon uuid := '543b87b8-f0dd-4bc7-80d6-76252cfaabec'; ade uuid := 'de2201a1-69ee-40ff-b6aa-0e54e535e6c0'; r jsonb; ok boolean; q0 jsonb; base jsonb;
begin
  -- 1 Monash, a finished fields_v1 job on the build: the subset block and the sample with verdicts
  r := security.uni_adapter_mapping_qualify_v2(mon, 5, '543dec7f-e0e9-4de2-b1c2-0c192d51a8be', 's1653 rolled-back test', 'admitted_subset');
  insert into s1653_t values (1, 'admitted_subset: subset figures and a checked sample of mapping-only rows',
    r->>'baseline' = 'admitted_subset' and jsonb_typeof(r->'subset'->'admitted_rows') = 'number' and jsonb_typeof(r->'subset'->'matched_rows') = 'number'
    and (r->'subset'->>'matched_rows')::int <= (r->'subset'->>'admitted_rows')::int and jsonb_typeof(r->'sample') = 'array'
    and jsonb_array_length(r->'sample') <= 10
    and not exists (select 1 from jsonb_array_elements(r->'sample') s where s->>'verdict' not in ('ok', 'ok_calendar', 'quote_not_on_page', 'date_not_in_quote', 'no_page_text')),
    jsonb_build_object('subset', r->'subset', 'sample', r->'sample', 'passed', r->'passed', 'fee_agree', r->'fee_agree', 'fee_pilot_read', r->'fee_pilot_read'));
  -- 1b the Monash v5 job (year context fixed): the sample is drawn and checked
  r := security.uni_adapter_mapping_qualify_v2(mon, 5, '6a7ba7b0-e57f-4b47-ac9b-b452d2b81417', 's1653 rolled-back test', 'admitted_subset');
  insert into s1653_t values (11, 'admitted_subset on the v5 job: figures and sample', jsonb_typeof(r->'subset') = 'object' and jsonb_typeof(r->'sample') = 'array',
    jsonb_build_object('subset', r->'subset', 'sample', r->'sample', 'passed', r->'passed'));
  -- 2 the admitted baseline keeps its figures and carries no subset
  r := security.uni_adapter_mapping_qualify_v2(mon, 5, '543dec7f-e0e9-4de2-b1c2-0c192d51a8be', 's1653 rolled-back test', 'admitted');
  insert into s1653_t values (2, 'admitted baseline unchanged: no subset or sample', r->>'baseline' = 'admitted' and jsonb_typeof(r->'subset') = 'null' and jsonb_typeof(r->'sample') = 'null'
    and jsonb_typeof(r->'intake_agree') = 'number', jsonb_build_object('intake_agree', r->'intake_agree', 'intake_compared', r->'intake_compared'));
  -- 3 an unknown baseline is refused
  ok := false; begin perform security.uni_adapter_mapping_qualify_v2(mon, 5, '543dec7f-e0e9-4de2-b1c2-0c192d51a8be', 'x', 'other'); exception when sqlstate '22023' then ok := true; end;
  insert into s1653_t values (3, 'an unknown baseline is refused (22023)', ok, '{}'::jsonb);
  -- 4 the service reads a subset result: a failed sample refuses, a pending one refuses, figures come from the subset block
  select qualification into q0 from pipeline.uni_adapter_mapping_versions where provider_id = ade and version = 6;
  base := jsonb_build_object('baseline', 'admitted_subset', 'job', 'test', 'subset', jsonb_build_object('admitted_rows', 100, 'matched_rows', 96, 'pages_admitted', 50, 'pages_admitted_mapping_none', 2));
  update pipeline.uni_adapter_mapping_versions set qualification = q0 || jsonb_build_object('against_admitted', base || jsonb_build_object('sample', '[{"verdict":"ok"},{"verdict":"quote_not_on_page"}]'::jsonb)) where provider_id = ade and version = 6;
  r := security.mapping_module_activate_service_v1(ade, 'intakes', 6, 's1653 rolled-back test');
  ok := r->>'refused' = 'SAMPLE_CHECK_FAILED' and (r->>'agreement')::numeric = 0.96 and (r->>'coverage')::numeric = 0.96;
  update pipeline.uni_adapter_mapping_versions set qualification = q0 || jsonb_build_object('against_admitted', base || jsonb_build_object('sample', '[{"verdict":"no_page_text"}]'::jsonb)) where provider_id = ade and version = 6;
  r := security.mapping_module_activate_service_v1(ade, 'intakes', 6, 's1653 rolled-back test');
  ok := ok and r->>'refused' = 'SAMPLE_PENDING';
  update pipeline.uni_adapter_mapping_versions set qualification = q0 || jsonb_build_object('against_admitted', jsonb_set(base, '{subset,matched_rows}', '90') || jsonb_build_object('sample', '[{"verdict":"ok"}]'::jsonb)) where provider_id = ade and version = 6;
  r := security.mapping_module_activate_service_v1(ade, 'intakes', 6, 's1653 rolled-back test');
  insert into s1653_t values (4, 'service: SAMPLE_CHECK_FAILED, SAMPLE_PENDING, and agreement from the subset block (90/100 below 0.95)',
    ok and r->>'refused' like 'AGREEMENT_BELOW: 0.9000%', r || jsonb_build_object('md5', jsonb_build_object(
      'qualify_v2', md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)),
      'service', md5(pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure)))));
end $t$;
