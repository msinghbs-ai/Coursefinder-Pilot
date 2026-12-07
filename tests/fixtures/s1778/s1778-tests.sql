-- CF-247 s1778 executed cases. Runs only inside a rolled-back rehearsal after 20261213231400.
create temp table s1778_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare cdu uuid; uwa uuid; r1 jsonb; r2 jsonb; uwa_prov uuid; live0 int; live1 int; study int; v text;
begin
  select id into cdu from pipeline.layer4_review_items where id::text like '9046b207%';
  select id into uwa from pipeline.layer4_review_items where id::text like '0cade68d%';
  select entity_id into uwa_prov from pipeline.layer4_review_items where id = uwa;
  select count(*) into live0 from catalogue.provider_entry_matrix where provider_id = uwa_prov and status = 'active';
  r1 := security.aer_decision_adapter_v1(cdu);
  insert into s1778_t values (1, 'CDU 9046b207 decided by the adapter: 28 admitted, 80 held', r1->>'outcome' = 'decided' and (r1->>'admitted')::int = 28 and (r1->>'held')::int = 80, r1);
  r2 := security.aer_decision_adapter_v1(uwa);
  select count(*) into live1 from catalogue.provider_entry_matrix where provider_id = uwa_prov and status = 'active' and run_id is distinct from (select run_id from pipeline.aer_adapter_decisions where review_item_id = uwa order by id desc limit 1);
  select count(*) into study from jsonb_array_elements(coalesce((select held_rows from pipeline.aer_adapter_decisions where review_item_id = uwa order by id desc limit 1), '[]')) h where h->'why' ? 'label_not_qualification';
  insert into s1778_t values (2, 'UWA 0cade68d holds its Study rows and replaces none of the live rows', study = 8 and (select count(*) from catalogue.provider_entry_matrix where provider_id = uwa_prov and status = 'active') = live0, r2 || jsonb_build_object('study_held', study, 'live_before', live0, 'live_other_runs_after', live1));
  -- A3 for a person below Platform Admin is unchanged: the configuration check is false outside the adapter
  insert into s1778_t values (3, 'outside the adapter the A3 configuration check is false', not security.aer_decision_adapter_caller_v1(), '{}'::jsonb);
  insert into s1778_t values (4, 'rules and settings registered', (select count(*) from pipeline.aer_row_rules) = 7
     and (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key like 'aer.adapter_%' and used_by like 'security.aer_decision_adapter%') = 13, '{}'::jsonb);
  insert into s1778_t values (5, 'md5', true, jsonb_build_object('decide_impl', md5(pg_get_functiondef('security.layer4_review_decide_impl(uuid,text,text,jsonb)'::regprocedure)),
     'adapter', md5(pg_get_functiondef('security.aer_decision_adapter_v1(uuid)'::regprocedure)), 'caller', md5(pg_get_functiondef('security.aer_decision_adapter_caller_v1()'::regprocedure))));
end $t$;
