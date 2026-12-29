-- Guards: CF-247 s2272 Reader-JsonRows (COORD-S1 release 441 section 1). Run after its migration in one transaction, then rolled back. Invented mapping lines only.
--   (A) a complete json_rows mapping is saved, with one study level and with a level list; (B) each incomplete or unknown form is refused by name;
--   (C) the shapes before it are saved and refused as before. Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '60s';  -- fixed: below the Management API's answer limit
do $t$
declare p uuid := gen_random_uuid(); r jsonb; q record; v_ok int := 0; v_no int := 0; v_rec jsonb := '{"fields":["list=","country=Land","qualification=Award","mark=Score"],"marks":["percentage=([0-9.]+)%"]}';
begin
  begin select x.id into p from catalogue.providers x order by x.id limit 1; exception when undefined_table or invalid_schema_name then null; end;
  for q in select * from (values
      ('one level', jsonb_build_object('shape', 'json_rows', 'records', v_rec, 'study_level', 'Undergraduate'), null),
      ('levels', jsonb_build_object('shape', 'json_rows', 'records', v_rec || '{"split":["mark=;"],"refused":["^NA$"]}', 'levels', '[{"header_contains":"one","study_level":"Undergraduate"}]'::jsonb), null),
      ('a level that is a band', jsonb_build_object('shape', 'json_rows', 'records', v_rec, 'levels', '[{"header_contains":"one","study_level":"Undergraduate","band":"1"}]'::jsonb), null),
      ('band ladder as before', '{"shape":"band_ladder","country":{"from":"fixed"},"band_header":"b","value_header":"v","study_level":"Undergraduate"}'::jsonb, null),
      ('no records', '{"shape":"json_rows","study_level":"Undergraduate"}'::jsonb, 'json_rows needs records'),
      ('no marks', jsonb_build_object('shape', 'json_rows', 'records', v_rec - 'marks', 'study_level', 'Undergraduate'), 'json_rows needs records'),
      ('empty fields', jsonb_build_object('shape', 'json_rows', 'records', v_rec || '{"fields":[]}', 'study_level', 'Undergraduate'), 'json_rows needs records'),
      ('a line that is no text', jsonb_build_object('shape', 'json_rows', 'records', v_rec || '{"marks":[1]}', 'study_level', 'Undergraduate'), 'json_rows needs records'),
      ('an unknown list', jsonb_build_object('shape', 'json_rows', 'records', v_rec || '{"other":["x"]}', 'study_level', 'Undergraduate'), 'json_rows needs records'),
      ('no level', jsonb_build_object('shape', 'json_rows', 'records', v_rec), 'json_rows needs records'),
      ('an empty band', jsonb_build_object('shape', 'json_rows', 'records', v_rec, 'levels', '[{"header_contains":"one","study_level":"Undergraduate","band":" "}]'::jsonb), 'band is 1 to 40 characters'),
      ('a band on another shape', '{"shape":"pdf_rows","country":{"from":"section"},"levels":[{"header_contains":"a","study_level":"b","band":"1"}]}'::jsonb, 'band is 1 to 40 characters'),
      ('both levels', jsonb_build_object('shape', 'json_rows', 'records', v_rec, 'study_level', 'Undergraduate', 'levels', '[{"header_contains":"one","study_level":"x"}]'::jsonb), 'json_rows needs records'),
      ('empty levels', jsonb_build_object('shape', 'json_rows', 'records', v_rec, 'levels', '[]'::jsonb), 'json_rows needs records'),
      ('study level elsewhere', '{"shape":"label_by_level","levels":[{"header_contains":"a","study_level":"b"}],"study_level":"Undergraduate"}'::jsonb, 'study_level is a band_ladder or json_rows level'),
      ('unknown shape', '{"shape":"other_rows"}'::jsonb, 'shape is label_by_level')) v(n, m, want) loop
    begin
      r := security.aer_table_mapping_save_v1(p, null, 'https://s2272-test.invalid/%', q.m, 's2272 rolled-back proof', 's2272 test');
      if q.want is not null then raise exception 's2272: % was saved', q.n; end if;
      v_ok := v_ok + 1;
    exception when others then
      if sqlerrm like 's2272:%' or q.want is null or strpos(sqlerrm, q.want) = 0 then raise exception 's2272 %: %', q.n, sqlerrm; end if;
      v_no := v_no + 1;
    end;
  end loop;
  raise exception 'CF-DBTEST-PASSED s2272: % mappings saved, % refused by name', v_ok, v_no;
end $t$;
