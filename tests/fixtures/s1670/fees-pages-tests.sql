-- CF-247 s1670 executed cases. Runs only inside a rolled-back rehearsal after 20261213104000. Nothing here saves (UQ v5 is active).
create temp table s1670_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare uq uuid := 'e55396d2-869a-46ef-9d17-841c7eab1313'; cqu uuid := 'f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6'; r jsonb; ok boolean; v_ver int;
begin
  -- 1 UQ v5 on job 01545296 (admitted): the 26-week courses' annual rate against the live whole-course total agree by duration
  r := security.uni_adapter_mapping_qualify_v2(uq, 5, '01545296-081b-4fbe-840f-7f99a0239d15', 's1670 rolled-back test', 'admitted');
  insert into s1670_t values (1, 'UQ sub-year fees agree by duration (fee_basis_agree > 0, disagreements fall)',
    (r->>'fee_basis_agree')::int > 0 and (r->>'fee_disagree')::int < 37,
    jsonb_build_object('fee_agree', r->'fee_agree', 'fee_basis_agree', r->'fee_basis_agree', 'fee_disagree', r->'fee_disagree', 'fee_pilot_read', r->'fee_pilot_read', 'modules_passed', r->'modules_passed'));
  -- 2 pattern pages for a new view (CQU's latest version)
  select max(version) into v_ver from pipeline.uni_adapter_mapping_versions where provider_id = cqu and mapping->>'url_pattern' is not null;
  r := security.mapping_qualify_pages_v2(cqu, v_ver);
  insert into s1670_t values (2, 'pattern pages: stored HTML matching the version url_pattern on the provider hosts',
    jsonb_typeof(r->'pages') = 'array'
    and not exists (select 1 from jsonb_array_elements_text(r->'pages') p join pipeline.evidence_artifacts e on e.id = p::uuid where e.mime_type <> 'text/html' or e.source_url !~* (r->>'url_pattern')),
    r - 'pages');
  -- 3 the checker accepts page_label with its quote, refuses it without
  ok := (security.uni_adapter_mapping_check_v1(jsonb_build_object('page_view', jsonb_build_object('type', 'none'), 'discovery', jsonb_build_object('method', 'map'), 'identity', jsonb_build_object('rule', 'cricos_on_page'),
          'year_context', jsonb_build_array(jsonb_build_object('source', 'page_label', 're', 'International Course Guide {year}', 'quote', 'International Course Guide 2027'))))->>'ok')::boolean
    and not (security.uni_adapter_mapping_check_v1(jsonb_build_object('page_view', jsonb_build_object('type', 'none'), 'discovery', jsonb_build_object('method', 'map'), 'identity', jsonb_build_object('rule', 'cricos_on_page'),
          'year_context', jsonb_build_array(jsonb_build_object('source', 'page_label', 're', 'International Course Guide {year}'))))->>'ok')::boolean;
  insert into s1670_t values (3, 'checker: page_label with a quote passes; without a quote fails', ok, '{}'::jsonb);
  insert into s1670_t values (4, 'md5s', true, jsonb_build_object(
    'qualify_v2', md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)),
    'check', md5(pg_get_functiondef('security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure)),
    'pages_v2', md5(pg_get_functiondef('security.mapping_qualify_pages_v2(uuid,integer)'::regprocedure))));
end $t$;
