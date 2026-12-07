-- CF-247 s1775 (S2-Build, 7 Dec 2026; COORD-20261207-399 item 1, PDF_TABLE): the AER v2 mapping reader reads a ruled PDF entry table (pdf_rows).
--   Victoria University and Federation University publish their international entry requirements by country as ruled PDF tables that pdf.ts already
--   proves (ruled-cells-v1). They were last read on 12 Nov by the model run; VU's 8 Nepal rows were held back then (Layer 4 item 07a142f5). The reader
--   container's entry-tables-v1 now reads such a PDF with a pdf_rows mapping (supabase/functions/coverage-sweep/aer-table-map.ts aerPdfRowsRead, the
--   container's server.ts PDF branch through pdf.ts and the s1253 scope retry). Each row is quoted as the proven table line; rows still pass
--   entryMatrixParsed and the admission row rules (svc_entry_matrix_record, Layer 4). Nothing is admitted straight. AER v2 proven-structure source
--   (PDF_TABLE), pre-authorised by the Gate Upgrades charter item 1.
--   1. security.aer_table_mapping_save_v1 accepts the shape pdf_rows (levels with header_contains and study_level; country from section or a column).
--   2. security.aer_container_submit_v1 also submits a stored PDF whose source's current mapping is pdf_rows (HTML only before).
-- Replaces: security.aer_table_mapping_save_v1 (533cefec…) and security.aer_container_submit_v1 (3bef57bd…), one exact replacement each.
-- Retires: nothing.
-- No table, setting, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure)) not like '533cefec%' then raise exception 's1775 pre-check: aer table mapping save'; end if;
  if md5(pg_get_functiondef('security.aer_container_submit_v1(uuid[],text,text)'::regprocedure)) not like '3bef57bd%' then raise exception 's1775 pre-check: aer container submit'; end if;
end $pre$;

do $p$
declare d text := pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure);
  o text := $o$  if v_shape not in ('label_by_level', 'band_ladder', 'heading_panels') then raise exception 'INVALID_INPUT: shape is label_by_level, band_ladder or heading_panels'; end if;$o$;
  n text := $n$  -- s1775: pdf_rows (a ruled PDF table: levels, and the country from a section bar or a named column)
  if v_shape = 'pdf_rows' and (jsonb_typeof(p_mapping->'levels') is distinct from 'array' or jsonb_array_length(p_mapping->'levels') = 0
      or exists (select 1 from jsonb_array_elements(p_mapping->'levels') x where coalesce(btrim(x->>'header_contains'), '') = '' or coalesce(btrim(x->>'study_level'), '') = '')
      or coalesce(p_mapping->'country'->>'from', '') not in ('section', 'column')
      or (p_mapping->'country'->>'from' = 'column' and coalesce(btrim(p_mapping->'country'->>'header'), '') = '')) then
    raise exception 'INVALID_INPUT: pdf_rows needs levels (header_contains, study_level) and country.from section or column (with its header)';
  end if;
  if v_shape not in ('label_by_level', 'band_ladder', 'heading_panels', 'pdf_rows') then raise exception 'INVALID_INPUT: shape is label_by_level, band_ladder, heading_panels or pdf_rows'; end if;$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1775: save anchor not found once'; end if;
  execute replace(d, o, n);
end $p$;

do $p$
declare d text := pg_get_functiondef('security.aer_container_submit_v1(uuid[],text,text)'::regprocedure);
  o text := $o$     and coalesce(e.mime_type, '') !~* 'pdf' and e.storage_path !~* '\.pdf';$o$;
  n text := $n$     and ((coalesce(e.mime_type, '') !~* 'pdf' and e.storage_path !~* '\.pdf')
          -- s1775: a stored PDF is submitted when the source's current mapping (as chosen below) reads PDFs (pdf_rows)
          or (select m0.mapping->>'shape' from pipeline.aer_table_mappings m0
               where m0.provider_id = s.provider_id and m0.state <> 'retired' and (m0.source_id = s.id or (m0.source_id is null and s.url like m0.url_like))
               order by (m0.source_id = s.id) desc nulls last, m0.version desc limit 1) = 'pdf_rows');$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1775: submit anchor not found once'; end if;
  execute replace(d, o, n);
end $p$;
