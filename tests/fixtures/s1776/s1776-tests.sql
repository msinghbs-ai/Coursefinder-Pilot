-- CF-247 s1776 executed cases. Runs only inside a rolled-back rehearsal after 20261213230500 (Federation's entry PDF source, run 1f327610).
create temp table s1776_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare src uuid := '58c60102-e549-4482-be03-7b6358059ada'; run uuid; item0 uuid; p0 int; a0 int; r jsonb; rec jsonb; item1 uuid; c record; g jsonb; keep_in int;
begin
  select id, review_item_id into run, item0 from pipeline.entry_matrix_runs where source_id = src order by created_at desc limit 1;
  select count(*) filter (where status = 'proposed'), count(*) filter (where status = 'active') into p0, a0 from catalogue.provider_entry_matrix where run_id = run;
  select count(*) into keep_in from catalogue.provider_entry_matrix where run_id = run and status = 'proposed' and country_code = 'IN';
  r := public.admin_entry_matrix_reread(array[src], 's1776 rehearsal (rolled back)');
  select count(*) filter (where status = 'superseded' and status_reason like 'read again:%'), count(*) filter (where provenance ? 'reread_pending'),
         count(*) filter (where status = 'active' and provenance ? 'reread_earlier') into c
    from catalogue.provider_entry_matrix where run_id = run;
  insert into s1776_t values (1, 'the request supersedes no proposal: each is marked; the active rows are marked as the earlier reading',
    c.count = 0 and c.count_1 = p0 and c.count_2 = a0, jsonb_build_object('proposed_before', p0, 'active_before', a0, 'superseded', c.count, 'marked', c.count_1, 'active_marked', c.count_2, 'reread', r));
  -- the re-read recorded with one country (India, Bachelor) only
  rec := public.svc_entry_matrix_record(run, jsonb_build_object('rows', jsonb_build_array(jsonb_build_object('country_code', 'IN', 'country_name', 'India', 'study_level', 'Bachelor',
            'qualification_name', 's1776 rehearsal qualification', 'min_grade', '60%', 'min_value', 60, 'grade_scale', 'percentage', 'confidence', 0.9, 'conditions', '{}'::jsonb,
            'quote', 's1776 rehearsal quote 60%')), 'dropped', '[]'::jsonb, 'completeness', jsonb_build_object('status', 'complete', 'matched', 1), 'reader', 'aer-table-map-v1', 'worker', 's1776-rehearsal'), 0, null);
  select review_item_id into item1 from pipeline.entry_matrix_runs where id = run;
  select count(*) filter (where provenance ? 'reread_missing_country' and status = 'proposed'), count(*) filter (where status = 'superseded' and status_reason like 'read again: the re-read gives%'),
         count(*) filter (where provenance ? 'reread_pending') into c from catalogue.provider_entry_matrix where run_id = run;
  insert into s1776_t values (2, 'recorded: the countries the re-read gives again are superseded, the rest kept as proposed on the new item',
    c.count = p0 - keep_in and c.count_1 = keep_in and c.count_2 = 0 and item1 is not null and item1 is distinct from item0
      and ((select proposed_value->>'kept_missing_country' from pipeline.layer4_review_items where id = item1))::int = p0 - keep_in,
    jsonb_build_object('kept', c.count, 'superseded_regiven', c.count_1, 'india_before', keep_in, 'record', rec, 'item', item1));
  g := security.entry_matrix_gate_v1(run);
  insert into s1776_t values (3, 'the gate counts only the new reading as waiting', (g->>'waiting')::int = 1, g - 'flagged' - 'dropped_lost');
  insert into s1776_t values (4, 'approval compares a marked earlier active row of the same run as an earlier reading (10 places)',
    (select count(*) from regexp_matches(pg_get_functiondef('security.entry_matrix_review_apply_v1(uuid,text,jsonb,text,uuid)'::regprocedure), 'reread_earlier', 'g')) = 10, '{}'::jsonb);
  insert into s1776_t values (5, 'md5', true, jsonb_build_object(
    'aer_reread', md5(pg_get_functiondef('security.aer_reread_v1(uuid,text,uuid)'::regprocedure)),
    'admin_reread', md5(pg_get_functiondef('public.admin_entry_matrix_reread(uuid[],text)'::regprocedure)),
    'record', md5(pg_get_functiondef('public.svc_entry_matrix_record(uuid,jsonb,numeric,text)'::regprocedure)),
    'apply', md5(pg_get_functiondef('security.entry_matrix_review_apply_v1(uuid,text,jsonb,text,uuid)'::regprocedure)),
    'gate', md5(pg_get_functiondef('security.entry_matrix_gate_v1(uuid,uuid[])'::regprocedure)),
    'keep', md5(pg_get_functiondef('security.entry_matrix_reread_keep_v1(uuid,boolean)'::regprocedure))));
end $t$;
