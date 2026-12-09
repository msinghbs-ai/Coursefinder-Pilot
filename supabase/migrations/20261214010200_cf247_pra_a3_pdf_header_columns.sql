-- CF-247 v7.2 PR-A A3 (Platform Admin, approved by name 9 Dec 2026 17:45 AEDT; admin docs/platform/globaled-pim/v7.2/PR-PLAN.md): a table layout
--   block for PDF tables that print no header row. An AER v2 pdf_rows mapping (pipeline.aer_table_mappings, a university's configuration row) may
--   now carry header_columns, the column names by position. The container's entry-tables-v1 route passes them to pdf.ts (pdfTables opts.columns):
--   a ruled table of that width whose first row is not a header is read with those names, a printed header that matches them is read as the
--   header, and any other header-less table is left out by name instead of holding the whole document (CQU's country PDF was held whole on
--   "page 5: a table whose first row is not a header"). With no header_columns nothing changes.
--   security.aer_table_mapping_save_v1 now refuses a header_columns that is not a list of 2 to 20 names (as aer-table-map.ts aerTableMappingProblem).
-- Replaces: security.aer_table_mapping_save_v1 as live on 9 Dec 2026 (prosrc md5 bb889af5e39ed31e4e11ce7a927858c4).
-- Retires: nothing.
-- G1: no job. G2: no operational value (the names are each university's mapping row). G3: no consumer object. Rule 0: no university, column name or
-- country in this file. Nothing dropped or deleted. No spend. The container change takes effect when the reader container is next deployed
-- (cloudflare-reader-deploy, started by hand).
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $m$
declare
  d text;
  s_old constant text := $o$  if v_shape not in ('label_by_level', 'band_ladder', 'heading_panels', 'pdf_rows') then$o$;
  s_new constant text := $o$  -- v7.2 PR-A A3: header_columns, a pdf_rows table's column names by position (for a table that prints no header row)
  if p_mapping ? 'header_columns' and (v_shape is distinct from 'pdf_rows' or jsonb_typeof(p_mapping->'header_columns') is distinct from 'array'
      or jsonb_array_length(p_mapping->'header_columns') not between 2 and 20  -- fixed: mapping shape bounds (as aer-table-map.ts)
      or exists (select 1 from jsonb_array_elements(p_mapping->'header_columns') x where jsonb_typeof(x) <> 'string' or btrim(x #>> '{}') = '' or length(x #>> '{}') > 120)) then
    raise exception 'INVALID_INPUT: header_columns is a pdf_rows list of 2 to 20 column names';
  end if;
  if v_shape not in ('label_by_level', 'band_ladder', 'heading_panels', 'pdf_rows') then$o$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure) <> 'bb889af5e39ed31e4e11ce7a927858c4' then
    raise exception 'security.aer_table_mapping_save_v1 is not the definition this change replaces';
  end if;
  d := pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure);
  if (length(d) - length(replace(d, s_old, ''))) / length(s_old) <> 1 then raise exception 'aer_table_mapping_save_v1: anchor not found once'; end if;
  execute replace(d, s_old, s_new);
end $m$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.aer_table_mapping_save_v1', 'L3 read', 'AER', 'Saves an AER v2 table mapping; v7.2 PR-A A3 checks header_columns', 'active', '{}'::text[], 'v7.2 PR-A A3', 'Platform Admin 9 Dec 2026 17:45')
on conflict do nothing;
