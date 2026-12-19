-- CF-247 s2063 Engine-AERBandLadderBoardColumns: #2 of the v7.4.3 engine plan (Platform Admin 19 Dec 2026 12:34 AEDT, approved by name; admin #3831;
-- COORD-S1 release 42 #3832 item 1). A band_ladder AER table mapping may read value_columns (one column per board or qualification: its printed header is
-- the row's qualification, each with its own ISO alpha-2 country and unit) instead of one value_header, and may set the study_level of its rows. The
-- reader is supabase/functions/coverage-sweep/aer-table-map.ts (aerTableMappingProblem, boardColumnsRead); this migration lets the mapping save accept
-- the same keys with the same bounds. Off unless a mapping sets them. Generic engine only: no university, address, header word, country or value here.
-- Replaces: the band_ladder check of security.aer_table_mapping_save_v1 (one value_header only)
-- Retires: nothing

do $m$
declare d text;
  s_old text := $o$  if v_shape = 'band_ladder' and (p_mapping->'country'->>'from' not in ('url_slug', 'fixed') or coalesce(p_mapping->>'band_header', '') = '' or coalesce(p_mapping->>'value_header', '') = '') then
    raise exception 'INVALID_INPUT: band_ladder needs country.from, band_header and value_header';
  end if;$o$;
  s_new text := $o$  -- s2063 Engine-AERBandLadderBoardColumns: value_columns (one board per column, its own country and unit) or one value_header; an optional study_level
  if p_mapping ? 'study_level' and (v_shape is distinct from 'band_ladder' or jsonb_typeof(p_mapping->'study_level') <> 'string'
      or length(btrim(p_mapping->>'study_level')) not between 1 and 40) then  -- fixed: mapping shape bounds (as aer-table-map.ts)
    raise exception 'INVALID_INPUT: study_level is a band_ladder level of 1 to 40 characters';
  end if;
  if p_mapping ? 'value_columns' and (v_shape is distinct from 'band_ladder' or p_mapping ? 'value_header' or p_mapping ? 'country'
      or coalesce(p_mapping->>'band_header', '') = '' or jsonb_typeof(p_mapping->'value_columns') is distinct from 'array'
      or jsonb_array_length(p_mapping->'value_columns') not between 1 and 20  -- fixed: a table width bound (as aer-table-map.ts)
      or exists (select 1 from jsonb_array_elements(p_mapping->'value_columns') x where jsonb_typeof(x) <> 'object'
                 or coalesce(btrim(x->>'header_contains'), '') = '' or length(x->>'header_contains') > 120
                 or coalesce(x->>'country', '') !~ '^[A-Z]{2}$'
                 or coalesce(x->>'value_scale', '') not in ('percentage', 'points', 'aggregate', 'gpa', 'letter', 'rank'))
      or (select count(distinct lower(btrim(x->>'header_contains'))) from jsonb_array_elements(p_mapping->'value_columns') x) <> jsonb_array_length(p_mapping->'value_columns')) then
    raise exception 'INVALID_INPUT: value_columns is a band_ladder list of 1 to 20 distinct columns (header_contains, ISO alpha-2 country, value_scale), with band_header and without value_header or country';
  end if;
  if v_shape = 'band_ladder' and not p_mapping ? 'value_columns' and (p_mapping->'country'->>'from' not in ('url_slug', 'fixed') or coalesce(p_mapping->>'band_header', '') = '' or coalesce(p_mapping->>'value_header', '') = '') then
    raise exception 'INVALID_INPUT: band_ladder needs country.from, band_header and value_header';
  end if;$o$;
begin
  d := pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure);
  if md5(d) <> '5be67fbce70b854b1248f2b971fffc7c' then raise exception 's2063: aer_table_mapping_save_v1 is not the expected live body'; end if;
  if (length(d) - length(replace(d, s_old, ''))) / length(s_old) <> 1 then raise exception 's2063: aer_table_mapping_save_v1 anchor not found once'; end if;
  execute replace(d, s_old, s_new);
end $m$;

-- read-back
do $rb$
declare d text;
begin
  d := pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure);
  if d !~ 's2063 Engine-AERBandLadderBoardColumns' or d !~ 'value_columns' then raise exception 's2063 read-back: the mapping save does not check value_columns'; end if;
  if d !~ 's1968 \(Engine-AER53 D, E\)' then raise exception 's2063 read-back: the s1968 checks are lost'; end if;
end $rb$;
