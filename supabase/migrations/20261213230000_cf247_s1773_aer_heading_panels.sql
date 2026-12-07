-- CF-247 s1773 (S2-Build, 7 Dec 2026; COORD-20261207-399, -391/393): the AER v2 mapping reader reads country heading panels (heading_panels).
--   Charles Sturt prints its international entry requirements as one panel per country under "Undergraduate entry requirements", each headed
--   "<Country> Entry Requirements" with one or more requirement lines (India, Nepal and 19 more). The container's html-table-v1 reader proves no table,
--   and the AER v1 country-section reader (frozen) needs two printed levels per country, so the page gave no row for India or Nepal.
--   The reader change is in supabase/functions/coverage-sweep/aer-table-map.ts (shape heading_panels; AER v2 proven-structure source, pre-authorised
--   by the Gate Upgrades charter item 1), shipped to the reader container on its next build. Rows still pass entryMatrixParsed and the admission row
--   rules (svc_entry_matrix_record, Layer 4); nothing is admitted straight.
--   This migration lets security.aer_table_mapping_save_v1 save a heading_panels mapping (sections with heading_contains and study_level, and
--   panel_heading), as data.
-- Replaces: security.aer_table_mapping_save_v1 (958cb498…), one exact insertion before the shape check.
-- Retires: nothing.
-- No table, setting, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure)) not like '958cb498%' then raise exception 's1773 pre-check: aer table mapping save'; end if;
end $pre$;

do $p$
declare d text := pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure);
  o text := $o$  if v_shape not in ('label_by_level', 'band_ladder') then raise exception 'INVALID_INPUT: shape is label_by_level or band_ladder'; end if;$o$;
  n text := $n$  -- s1773: heading_panels (one panel per country under a mapped section heading)
  if v_shape = 'heading_panels' and (jsonb_typeof(p_mapping->'sections') is distinct from 'array' or jsonb_array_length(p_mapping->'sections') = 0
      or exists (select 1 from jsonb_array_elements(p_mapping->'sections') x where coalesce(btrim(x->>'heading_contains'), '') = '' or coalesce(btrim(x->>'study_level'), '') = '')
      or coalesce(btrim(p_mapping->>'panel_heading'), '') = '') then
    raise exception 'INVALID_INPUT: heading_panels needs sections (heading_contains, study_level) and panel_heading';
  end if;
  if v_shape not in ('label_by_level', 'band_ladder', 'heading_panels') then raise exception 'INVALID_INPUT: shape is label_by_level, band_ladder or heading_panels'; end if;$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1773: save anchor not found once'; end if;
  execute replace(d, o, n);
end $p$;
