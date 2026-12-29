-- CF-247 s2272 Reader-JsonRows (approved by name by the Platform Admin on 26 Dec 2026; COORD-S1 release 441 section 1; author lane S1-Build-3; S1-Build numbers,
-- merges and deploys, with the reader build). Generic engine: no country, university, address, field name, qualification, word or mark.
--   Some universities print their entry marks by country in a data answer (JSON) or a spreadsheet beside the page, not in a table of the page. The reader
--   container's entry route (entry_tables_v1) reads such a stored copy by the source's own mapping, shape json_rows (container op-json-rows.ts); its rows go
--   through the same parser (entryMatrixParsed) and the same writer (svc_entry_matrix_record) as every other entry table.
--   This migration: security.aer_table_mapping_save_v1 accepts the shape (records, and one study level or a level list, whose level may be an entry band) and
--   refuses an incomplete one. No mapping
--   is saved here. Until the reader build that carries the shape is live, a json_rows mapping reads nothing (the container refuses an unknown shape).
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: security.aer_table_mapping_save_v1 (five places edited in place; every other line is the live definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2272-reader-json-rows-contract.spec.mjs; rolled-back database test supabase/tests/s2272_reader_json_rows.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure) is distinct from 'a55cefb5d6f93b0c965aacd9c5f840f2' then
    raise exception 's2272 pre-flight: security.aer_table_mapping_save_v1 is not the live definition this change edits'; end if;
end $pre$;

do $edit$
declare d text := pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure); a text; b text;
begin
  a := $a$  if v_shape not in ('label_by_level', 'band_ladder', 'heading_panels', 'pdf_rows') then raise exception 'INVALID_INPUT: shape is label_by_level, band_ladder, heading_panels or pdf_rows'; end if;$a$;
  b := $b$  if v_shape not in ('label_by_level', 'band_ladder', 'heading_panels', 'pdf_rows', 'json_rows') then raise exception 'INVALID_INPUT: shape is label_by_level, band_ladder, heading_panels, pdf_rows or json_rows'; end if;
  -- s2272 Reader-JsonRows: records says where things are (fields, marks, split, refused: lists of lines); the study level is one for all, or by the level printed.
  -- The lines themselves are read and checked by the reader (op-json-rows.ts jsonRowsProblem), which refuses a mapping it cannot use.
  if v_shape = 'json_rows' and (jsonb_typeof(p_mapping->'records') is distinct from 'object'
      or exists (select 1 from jsonb_each(case when jsonb_typeof(p_mapping->'records') = 'object' then p_mapping->'records' else '{}'::jsonb end) x
                  where x.key not in ('fields', 'marks', 'split', 'refused') or jsonb_typeof(x.value) is distinct from 'array'
                     or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(x.value) = 'array' then x.value else '[]'::jsonb end) y where jsonb_typeof(y) <> 'string' or btrim(y #>> '{}') = ''))
      or coalesce(jsonb_array_length(case when jsonb_typeof(p_mapping->'records'->'fields') = 'array' then p_mapping->'records'->'fields' end), 0) = 0
      or coalesce(jsonb_array_length(case when jsonb_typeof(p_mapping->'records'->'marks') = 'array' then p_mapping->'records'->'marks' end), 0) = 0
      or (p_mapping ? 'levels') = (p_mapping ? 'study_level')
      or (p_mapping ? 'levels' and (jsonb_typeof(p_mapping->'levels') is distinct from 'array'
          or coalesce(jsonb_array_length(case when jsonb_typeof(p_mapping->'levels') = 'array' then p_mapping->'levels' end), 0) = 0
          or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_mapping->'levels') = 'array' then p_mapping->'levels' else '[]'::jsonb end) x
                      where coalesce(btrim(x->>'header_contains'), '') = '' or coalesce(btrim(x->>'study_level'), '') = '')))) then
    raise exception 'INVALID_INPUT: json_rows needs records (fields and marks, optional split and refused: lists of lines) and either study_level or levels (header_contains, study_level)';
  end if;$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2272: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$  if p_mapping ? 'study_level' and (v_shape is distinct from 'band_ladder' or$a$;
  b := $b$  if p_mapping ? 'study_level' and (v_shape not in ('band_ladder', 'json_rows') or$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2272: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$        (x ? 'band' and (v_shape is distinct from 'label_by_level' or jsonb$a$;
  b := $b$        (x ? 'band' and (v_shape not in ('label_by_level', 'json_rows') or jsonb$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2272: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$a label_by_level level''s band is 1 to 40 characters;$a$;
  b := $b$a label_by_level or json_rows level''s band is 1 to 40 characters;$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2272: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$'INVALID_INPUT: study_level is a band_ladder level of 1 to 40 characters'$a$;
  b := $b$'INVALID_INPUT: study_level is a band_ladder or json_rows level of 1 to 40 characters'$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2272: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure) is distinct from 'bca88507094264262b3a529bca0abc43' then
    raise exception 's2272 read-back: security.aer_table_mapping_save_v1 is not the definition of this change'; end if;
end $post$;
