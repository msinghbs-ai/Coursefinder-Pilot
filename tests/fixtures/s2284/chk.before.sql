CREATE OR REPLACE FUNCTION security.reader_rule_check_v1(p_field text, p_key text, p_value jsonb, p_provider uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1801: refuse a value that does not fit its key (kind, accepted choices, at least min_items, regular expressions that compile, campus ids of the provider)
declare k pipeline.reader_rule_keys%rowtype; x text; n int;
begin
  select * into k from pipeline.reader_rule_keys where field = p_field and rule_key = p_key;
  if k.rule_key is null then raise exception 'unknown reader rule %.%', p_field, p_key using errcode = '22023'; end if;
  if p_value is null then raise exception 'a value is needed for %.%', p_field, p_key using errcode = '22023'; end if;
  if k.value_kind = 'enum' then
    if jsonb_typeof(p_value) <> 'string' or not (k.allowed ? (p_value #>> '{}')) then
      raise exception '%.% accepts only %', p_field, p_key, k.allowed using errcode = '22023'; end if;
    return;
  end if;
  if k.value_kind = 'campus_map' then
    if jsonb_typeof(p_value) <> 'object' then raise exception '%.% needs an object of printed name to campus id', p_field, p_key using errcode = '22023'; end if;
    if p_provider is null and p_value <> '{}'::jsonb then raise exception '%.% is set per provider', p_field, p_key using errcode = '22023'; end if;
    for x in select v from jsonb_each_text(p_value) e(nm, v) loop
      if not pg_input_is_valid(x, 'uuid') or not exists (select 1 from catalogue.campuses c where c.id = x::uuid and c.provider_id = p_provider and c.status = 'active') then
        raise exception '%.%: % is not an active campus of this provider', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
    if exists (select 1 from jsonb_object_keys(p_value) nm where nm <> lower(btrim(nm)) or nm = '') then
      raise exception '%.%: printed names are written in lower case, trimmed', p_field, p_key using errcode = '22023'; end if;
    return;
  end if;
  -- CF-247 s2075 (release 57): a map is an object of pattern to text (for example a header pattern to a column role)
  if k.value_kind = 'map' then
    if jsonb_typeof(p_value) <> 'object' then raise exception '%.% needs an object of pattern to value', p_field, p_key using errcode = '22023'; end if;
    for x in select e.key from jsonb_each(p_value) e loop
      if btrim(x) = '' then raise exception '%.%: a pattern is empty', p_field, p_key using errcode = '22023'; end if;
      begin perform '' ~* x; exception when others then raise exception '%.%: % is not a valid regular expression (%)', p_field, p_key, x, sqlerrm using errcode = '22023'; end;
    end loop;
    if exists (select 1 from jsonb_each(p_value) e where jsonb_typeof(e.value) <> 'string' or btrim(e.value #>> '{}') = '') then
      raise exception '%.%: every value is a non-empty text', p_field, p_key using errcode = '22023'; end if;
    if k.allowed is not null and exists (select 1 from jsonb_each_text(p_value) e where not (k.allowed ? e.value)) then
      raise exception '%.% accepts only %', p_field, p_key, k.allowed using errcode = '22023'; end if;
    return;
  end if;
  if jsonb_typeof(p_value) <> 'array' then raise exception '%.% needs a list', p_field, p_key using errcode = '22023'; end if;
  n := jsonb_array_length(p_value);
  if n < k.min_items then raise exception '%.% needs at least % value(s)', p_field, p_key, k.min_items using errcode = '22023'; end if;
  if k.value_kind = 'number_pair' then
    if n <> 2 or jsonb_typeof(p_value -> 0) <> 'number' or jsonb_typeof(p_value -> 1) <> 'number' or (p_value ->> 0)::numeric > (p_value ->> 1)::numeric then
      raise exception '%.% needs two numbers, lowest first', p_field, p_key using errcode = '22023'; end if;
    return;
  end if;
  if exists (select 1 from jsonb_array_elements(p_value) e where jsonb_typeof(e) <> 'string' or btrim(e #>> '{}') = '') then
    raise exception '%.%: every value is a non-empty text', p_field, p_key using errcode = '22023'; end if;
  if (select count(distinct e) from jsonb_array_elements_text(p_value) e) <> n then raise exception '%.%: a value is repeated', p_field, p_key using errcode = '22023'; end if;
  if k.value_kind = 'enum_list' then
    if exists (select 1 from jsonb_array_elements_text(p_value) e where not (k.allowed ? e)) then
      raise exception '%.% accepts only %', p_field, p_key, k.allowed using errcode = '22023'; end if;
  elsif k.value_kind in ('regex_list', 'pattern_list') then
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if k.value_kind = 'pattern_list' and strpos(x, '{n}') = 0 then raise exception '%.%: each form names {n}', p_field, p_key using errcode = '22023'; end if;
      begin
        perform '' ~ replace(x, '{n}', '6');
      exception when others then
        raise exception '%.%: % is not a valid regular expression (%)', p_field, p_key, x, sqlerrm using errcode = '22023';
      end;
    end loop;
    -- v7.2 close item 1: a calendar year heading line names {year}
    if p_field = 'intakes' and p_key = 'calendar_year_heading_patterns' and exists (select 1 from jsonb_array_elements_text(p_value) e where strpos(e, '{year}') = 0) then
      raise exception '%.%: each pattern names {year}', p_field, p_key using errcode = '22023';
    end if;
  elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'heading_sections' then  -- v7.2 PR-A A1
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if strpos(x, '=') = 0 or btrim(substr(x, strpos(x, '=') + 1)) = ''
         or lower(btrim(split_part(x, '=', 1))) !~ '^(start|start_prefix|stop|or|and|skip|audience|max_lines|international_marker|domestic_marker|edition|boundaries|marker_lines|kind:[a-z_]+)$' then
        raise exception '%.%: % must be written "role=phrase" (start, start_prefix, stop, kind:<kind>, or, and, skip, audience, max_lines, international_marker, domestic_marker, edition, boundaries, marker_lines)', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
    x := security.aer_heading_section_problem_v1(security.aer_heading_section_mapping_v1(p_value));
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'period_aliases' then  -- s1841
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if array_length(string_to_array(x, '='), 1) <> 2 or btrim(split_part(x, '=', 1)) = '' or btrim(split_part(x, '=', 2)) = '' then
        raise exception '%.%: % must be written "page phrase=calendar label"', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'date_formats' then
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if strpos(x, 'YYYY') = 0 or (strpos(x, 'DD') = 0) or (strpos(x, 'Mon') = 0 and strpos(x, 'MM') = 0) then  /* CF-247 s2023: a numeric month (MM) too */
        raise exception '%.%: % must print the day (DD), the month (Month, Mon or MM) and the year (YYYY)', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'term_row_layout' then  -- CF-247 s2023
    x := security.term_row_layout_problem_v1(p_value);
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
  elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'course_country_rows' then  -- CF-247 s2269
    x := security.entry_country_rows_rule_v1(p_value) ->> 'problem';
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
  end if;
end $function$
