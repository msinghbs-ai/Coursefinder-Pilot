-- CF-247 s2063 Engine-AERBandLadderBoardColumns: the mapping save accepts board columns with the reader's bounds and refuses every ambiguous form.
-- Synthetic headers only (no university value). Ends by raising CF-DBTEST-PASSED so the transaction rolls back.
do $t$
declare p uuid; ok int := 0; bad text[] := '{}'; m jsonb; r jsonb;
  good jsonb := '{"shape":"band_ladder","band_header":"Rank","table":{"header_contains":["Rank"],"all":true},"study_level":"Undergraduate",
                  "value_columns":[{"header_contains":"Board A","country":"AA","value_scale":"percentage"},{"header_contains":"Board B","country":"BB","value_scale":"gpa"}]}';
begin
  select id into p from catalogue.providers order by id limit 1;
  r := security.aer_table_mapping_save_v1(p, null, 'https://example.test/%', good, 's2063 test', 's2063 test');
  if not (r->>'saved')::boolean then raise exception '(1) a board-column mapping was not saved'; end if;
  if (select mapping->'value_columns' from pipeline.aer_table_mappings where id = (r->>'id')::uuid) is distinct from good->'value_columns' then raise exception '(1) value_columns not stored as given'; end if;
  -- (2) the legacy one-column band ladder still saves
  r := security.aer_table_mapping_save_v1(p, null, 'https://example.test/%', '{"shape":"band_ladder","country":{"from":"fixed","code":"AA"},"band_header":"Rank","value_header":"Score"}', 's2063 test', 's2063 test');
  if not (r->>'saved')::boolean then raise exception '(2) the legacy band ladder no longer saves'; end if;
  -- (3) each ambiguous form is refused
  foreach m in array array[
    good || '{"value_header":"Score"}',                                                     -- both forms
    good || '{"country":{"from":"fixed","code":"AA"}}',                                     -- a page country beside column countries
    good - 'band_header',                                                                    -- no rank column
    good || '{"value_columns":[]}',                                                         -- none
    good || '{"value_columns":[{"header_contains":"Board A","country":"A1","value_scale":"percentage"}]}',  -- not ISO alpha-2
    good || '{"value_columns":[{"header_contains":"Board A","country":"AA"}]}',             -- no unit
    good || '{"value_columns":[{"header_contains":"Board A","country":"AA","value_scale":"none"}]}',        -- a unit not read
    good || '{"value_columns":[{"header_contains":" ","country":"AA","value_scale":"gpa"}]}',               -- blank header
    good || '{"value_columns":[{"header_contains":"Board A","country":"AA","value_scale":"gpa"},{"header_contains":"board a","country":"BB","value_scale":"gpa"}]}',  -- same header twice
    good || '{"study_level":""}',                                                           -- blank level
    '{"shape":"label_by_level","levels":[{"header_contains":"X","study_level":"Bachelor"}],"value_columns":[{"header_contains":"Board A","country":"AA","value_scale":"gpa"}]}'::jsonb,  -- wrong shape
    '{"shape":"label_by_level","levels":[{"header_contains":"X","study_level":"Bachelor"}],"study_level":"Bachelor"}'::jsonb  -- level key on another shape
  ] loop
    begin
      perform security.aer_table_mapping_save_v1(p, null, 'https://example.test/%', m, 's2063 test', 's2063 test');
      bad := bad || m::text;
    exception when others then
      if sqlerrm !~ '^INVALID_INPUT' then raise exception '(3) refused with an unexpected error: %', sqlerrm; end if;
      ok := ok + 1;
    end;
  end loop;
  if cardinality(bad) > 0 then raise exception '(3) saved an ambiguous mapping: %', bad[1]; end if;
  raise exception 'CF-DBTEST-PASSED s2063 board columns: saved 2, refused %', ok;
end $t$;
