CREATE OR REPLACE FUNCTION security.aer_table_mapping_save_v1(p_provider uuid, p_source uuid, p_url_like text, p_mapping jsonb, p_reason text, p_by text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_ver int; v_id uuid; v_shape text := p_mapping->>'shape';
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'PIM Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required'; end if;
  -- s1774: heading_panels (one panel per country under a mapped section heading)
  if v_shape = 'heading_panels' and (jsonb_typeof(p_mapping->'sections') is distinct from 'array' or jsonb_array_length(p_mapping->'sections') = 0
      or exists (select 1 from jsonb_array_elements(p_mapping->'sections') x where coalesce(btrim(x->>'heading_contains'), '') = '' or coalesce(btrim(x->>'study_level'), '') = '')
      or coalesce(btrim(p_mapping->>'panel_heading'), '') = '') then
    raise exception 'INVALID_INPUT: heading_panels needs sections (heading_contains, study_level) and panel_heading';
  end if;
  -- s1775: pdf_rows (a ruled PDF table: levels, and the country from a section bar or a named column)
  if v_shape = 'pdf_rows' and (jsonb_typeof(p_mapping->'levels') is distinct from 'array' or jsonb_array_length(p_mapping->'levels') = 0
      or exists (select 1 from jsonb_array_elements(p_mapping->'levels') x where coalesce(btrim(x->>'header_contains'), '') = '' or coalesce(btrim(x->>'study_level'), '') = '')
      or coalesce(p_mapping->'country'->>'from', '') not in ('section', 'column')
      or (p_mapping->'country'->>'from' = 'column' and coalesce(btrim(p_mapping->'country'->>'header'), '') = '')) then
    raise exception 'INVALID_INPUT: pdf_rows needs levels (header_contains, study_level) and country.from section or column (with its header)';
  end if;
  -- v7.2 PR-A A3: header_columns, a pdf_rows table's column names by position (for a table that prints no header row)
  if p_mapping ? 'header_columns' and (v_shape is distinct from 'pdf_rows' or jsonb_typeof(p_mapping->'header_columns') is distinct from 'array'
      or jsonb_array_length(p_mapping->'header_columns') not between 2 and 20  -- fixed: mapping shape bounds (as aer-table-map.ts)
      or exists (select 1 from jsonb_array_elements(p_mapping->'header_columns') x where jsonb_typeof(x) <> 'string' or btrim(x #>> '{}') = '' or length(x #>> '{}') > 120)) then
    raise exception 'INVALID_INPUT: header_columns is a pdf_rows list of 2 to 20 column names';
  end if;
  if v_shape not in ('label_by_level', 'band_ladder', 'heading_panels', 'pdf_rows', 'json_rows') then raise exception 'INVALID_INPUT: shape is label_by_level, band_ladder, heading_panels, pdf_rows or json_rows'; end if;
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
  end if;
  if v_shape = 'label_by_level' and jsonb_typeof(p_mapping->'levels') is distinct from 'array' then raise exception 'INVALID_INPUT: label_by_level needs levels'; end if;
  -- s1968 (Engine-AER53 D, E): a label_by_level column may be a discipline group (band, served only to a course printing it) and may name the unit
  -- its header prints for a bare score (value_scale with the header words scale_words), as aer-table-map.ts aerTableMappingProblem
  if jsonb_typeof(p_mapping->'levels') = 'array' and exists (select 1 from jsonb_array_elements(p_mapping->'levels') x where
        (x ? 'band' and (v_shape not in ('label_by_level', 'json_rows') or jsonb_typeof(x->'band') <> 'string' or length(btrim(x->>'band')) not between 1 and 40))  -- fixed: mapping shape bounds
     or (x ? 'value_scale' and (v_shape is distinct from 'label_by_level' or coalesce(x->>'value_scale', '') not in ('percentage', 'points', 'aggregate', 'gpa', 'letter', 'rank')
                                 or coalesce(length(btrim(x->>'scale_words')), 0) not between 2 and 40))
     or (x ? 'scale_words' and not x ? 'value_scale')) then
    raise exception 'INVALID_INPUT: a label_by_level or json_rows level''s band is 1 to 40 characters; its value_scale needs scale_words (2 to 40 characters printed in its header)';
  end if;
  -- s2063 Engine-AERBandLadderBoardColumns: value_columns (one board per column, its own country and unit) or one value_header; an optional study_level
  if p_mapping ? 'study_level' and (v_shape not in ('band_ladder', 'json_rows') or jsonb_typeof(p_mapping->'study_level') <> 'string'
      or length(btrim(p_mapping->>'study_level')) not between 1 and 40) then  -- fixed: mapping shape bounds (as aer-table-map.ts)
    raise exception 'INVALID_INPUT: study_level is a band_ladder or json_rows level of 1 to 40 characters';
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
  end if;
  if p_source is null and coalesce(btrim(p_url_like), '') !~ '^https?://' then raise exception 'INVALID_INPUT: a source or an address pattern'; end if;
  if p_source is not null and not exists (select 1 from pipeline.entry_matrix_sources s where s.id = p_source and s.provider_id = p_provider) then
    raise exception 'INVALID_INPUT: the source is not the provider''s';
  end if;
  select coalesce(max(version), 0) + 1 into v_ver from pipeline.aer_table_mappings where provider_id = p_provider;
  insert into pipeline.aer_table_mappings (provider_id, source_id, url_like, version, mapping, reason, created_by)
  values (p_provider, p_source, nullif(btrim(p_url_like), ''), v_ver, p_mapping || jsonb_build_object('reader', 'aer-table-map-v1'), p_reason, left(coalesce(p_by, 'unknown'), 120))
  returning id into v_id;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('aer_container', 'mapping_saved', 'pipeline.aer_table_mappings', jsonb_build_object('id', v_id, 'provider', p_provider, 'source', p_source, 'version', v_ver, 'by', p_by, 'reason', p_reason), null);
  return jsonb_build_object('saved', true, 'id', v_id, 'version', v_ver);
end $function$
