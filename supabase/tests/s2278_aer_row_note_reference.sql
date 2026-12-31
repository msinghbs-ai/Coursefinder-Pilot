-- Guards: CF-247 s2278 AER-RowNoteReference (COORD-S1 releases 253 and 450 section 4). Run after its migration in one transaction, then rolled back. Invented mapping lines only.
--   (A) a pdf_rows mapping with complete notes is saved, with shown, with refused and with both; (B) each incomplete or unknown form is refused by name;
--   (C) a pdf_rows mapping with no notes is saved as before. Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '60s';  -- fixed: below the Management API's answer limit
do $t$
declare p uuid := gen_random_uuid(); r jsonb; q record; v_ok int := 0; v_no int := 0;
  m jsonb := '{"shape":"pdf_rows","country":{"from":"column","header":"Land"},"levels":[{"header_contains":"Score","study_level":"x"}],"qualification_header":"Award"}';
  n jsonb := '{"pointer":"Look at {label}","labels":["Remark 1","Remark 2"],"shown":["Needs a second paper."],"refused":["Not taken."],"stop":["Printed by"]}';
begin
  begin select x.id into p from catalogue.providers x order by x.id limit 1; exception when undefined_table or invalid_schema_name then null; end;
  for q in select * from (values
      ('no notes', m, null),
      ('all lists', m || jsonb_build_object('notes', n), null),
      ('shown only', m || jsonb_build_object('notes', n - 'refused' - 'stop'), null),
      ('refused only', m || jsonb_build_object('notes', n - 'shown'), null),
      ('notes is no object', m || '{"notes":["x"]}', 'notes is for pdf_rows'),
      ('no qualification column', (m - 'qualification_header') || jsonb_build_object('notes', n), 'notes is for pdf_rows'),
      ('a level column', m || jsonb_build_object('notes', n, 'level_header', 'Course'), 'notes is for pdf_rows'),
      ('another shape', '{"shape":"label_by_level","levels":[{"header_contains":"a","study_level":"b"}],"qualification_header":"Award"}'::jsonb || jsonb_build_object('notes', n), 'notes is for pdf_rows'),
      ('no pointer', m || jsonb_build_object('notes', n - 'pointer'), 'notes.pointer'),
      ('a pointer with no label', m || jsonb_build_object('notes', n || '{"pointer":"Look"}'), 'notes.pointer'),
      ('a pointer with two', m || jsonb_build_object('notes', n || '{"pointer":"{label} {label}"}'), 'notes.pointer'),
      ('no labels', m || jsonb_build_object('notes', n - 'labels'), 'notes needs labels'),
      ('nothing read by a person', m || jsonb_build_object('notes', n - 'shown' - 'refused'), 'notes needs labels'),
      ('an empty list', m || jsonb_build_object('notes', n || '{"labels":[]}'), 'lists of 1 to 20 texts'),
      ('an empty text', m || jsonb_build_object('notes', n || '{"shown":[" "]}'), 'lists of 1 to 20 texts'),
      ('a number', m || jsonb_build_object('notes', n || '{"stop":[1]}'), 'lists of 1 to 20 texts'),
      ('an unknown key', m || jsonb_build_object('notes', n || '{"other":["x"]}'), 'lists of 1 to 20 texts'),
      ('a label twice', m || jsonb_build_object('notes', n || '{"labels":["Remark 1","Remark 1 "]}'), 'each label is named once'),
      ('shown and refused', m || jsonb_build_object('notes', n || '{"refused":["needs a  second paper."]}'), 'each label is named once')) v(n, m, want) loop
    begin
      r := security.aer_table_mapping_save_v1(p, null, 'https://s2278-test.invalid/%', q.m, 's2278 rolled-back proof', 's2278 test');
      if q.want is not null then raise exception 's2278: % was saved', q.n; end if;
      v_ok := v_ok + 1;
    exception when others then
      if sqlerrm like 's2278:%' or q.want is null or strpos(sqlerrm, q.want) = 0 then raise exception 's2278 %: %', q.n, sqlerrm; end if;
      v_no := v_no + 1;
    end;
  end loop;
  if v_ok <> 4 or v_no <> 15 then raise exception 's2278: % saved and % refused, expected 4 and 15', v_ok, v_no; end if;
  raise exception 'CF-DBTEST-PASSED s2278: % mappings saved, % refused by name', v_ok, v_no;
end $t$;
