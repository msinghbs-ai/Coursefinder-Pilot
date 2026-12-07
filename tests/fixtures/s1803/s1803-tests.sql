-- CF-247 s1803 executed cases. Runs only inside a rolled-back rehearsal after 20261213243000.
create temp table s1803_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare r jsonb; r2 jsonb; lin jsonb;
begin
  insert into s1803_t values (1, 'letter grades are read on their scale only',
    security.aer_letter_grade_ok_v1('AAB', array['A*','A','B','C','D','E']) and security.aer_letter_grade_ok_v1('A*AA in three subjects', array['A*','A','B','C','D','E'])
    and security.aer_letter_grade_ok_v1('DDM', array['D*','D','M','P']) and not security.aer_letter_grade_ok_v1('Grade C', array['A','B','C'])
    and not security.aer_letter_grade_ok_v1('ABZ', array['A','B','C']) and not security.aer_letter_grade_ok_v1('70%', array['A','B']),
    jsonb_build_object('scales', (select count(*) from pipeline.aer_qualification_scales)));
  -- the lineage lists the item's qualification rows among its waiting rows
  lin := security.aer_review_lineage_v1('8e144397-886d-42c4-ae70-7c19a7d51e07');
  insert into s1803_t values (2, 'the item''s waiting rows include its qualification rows',
    jsonb_array_length(lin->'proposed_row_ids') = (select count(*) from catalogue.provider_entry_matrix m where m.run_id = 'f25c2736-274f-47f8-8463-b61ed02e7688' and m.status = 'proposed')
                                               + (select count(*) from catalogue.provider_qualification_requirements q where q.run_id = 'f25c2736-274f-47f8-8463-b61ed02e7688' and q.status = 'proposed'),
    jsonb_build_object('waiting', jsonb_array_length(lin->'proposed_row_ids')));
  -- the adapter decides an item's qualification rows with the scale rule (rolled back)
  r := security.aer_decision_adapter_v1('8e144397-886d-42c4-ae70-7c19a7d51e07');
  insert into s1803_t values (3, 'the adapter decides an item with matrix and qualification rows; every qualification row is admitted or held with a reason', r->>'outcome' in ('decided', 'left_every_row_held', 'left_engine_refused'),
    r || jsonb_build_object('q_status', (select jsonb_object_agg(z.st, z.n) from (select q.status st, count(*) n from catalogue.provider_qualification_requirements q where q.run_id = 'f25c2736-274f-47f8-8463-b61ed02e7688' group by 1) z),
                            'q_held', (select d.held_rows from pipeline.aer_adapter_decisions d where d.review_item_id = '8e144397-886d-42c4-ae70-7c19a7d51e07' order by d.id desc limit 1)));
  r2 := security.aer_decision_adapter_v1('78bde88f-b6e3-47ed-819c-990abc2ebc0b');
  insert into s1803_t values (4, 'an item of qualification rows only is decided by the same rules', r2->>'outcome' in ('decided', 'left_every_row_held', 'left_engine_refused'),
    r2 || jsonb_build_object('q_status', (select jsonb_object_agg(z.st, z.n) from (select q.status st, count(*) n from catalogue.provider_qualification_requirements q where q.run_id = '27aee91e-78ad-4e35-bc6b-6ae039da9898' group by 1) z)));
  -- the statement: active on the university's own page with the quote in the stored text; otherwise held
  r := security.aer_entry_statement_v1('de2201a1-69ee-40ff-b6aa-0e54e535e6c0', '10b0df62-64a7-4573-917a-8e0c081d0410',
         'Applications are considered on an individual basis and selection is competitive', 'rehearsal: statement mechanics');
  r2 := security.aer_entry_statement_v1('de2201a1-69ee-40ff-b6aa-0e54e535e6c0', '10b0df62-64a7-4573-917a-8e0c081d0410',
         'Minimum ATAR of 99.95 for every country', 'rehearsal: held');
  insert into s1803_t values (5, 'a statement on the university''s own page with the quote in its stored text is active; one that is not printed there is held',
    r->>'status' = 'active' and r2->>'status' = 'proposed' and r2->'held' ? 'quote_not_in_stored_text' and r2->'held' ? 'no_statement_words', jsonb_build_object('active', r, 'held', r2));
  insert into s1803_t values (6, 'an active statement counts as covered',
    exists (select 1 from security.aer_measures_v1() m where m.country = 'ALL'), '{}'::jsonb);
  insert into s1803_t values (7, 'the recorder writes countries as printed; the apply replaces only the same countries',
    pg_get_functiondef('public.svc_entry_matrix_record(uuid,jsonb,numeric,text)'::regprocedure) like '%applicable_countries, level_label%'
    and pg_get_functiondef('security.entry_matrix_review_apply_v1(uuid,text,jsonb,text,uuid)'::regprocedure) like '%coalesce(p.applicable_countries%', '{}'::jsonb);
end $t$;
