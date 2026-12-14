CREATE OR REPLACE FUNCTION security.d74_link_page_refusal_v1(p_provider uuid, p_rules jsonb, p_url text, p_title text, p_text text, p_codes integer, p_year integer)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_url text := split_part(coalesce(p_url, ''), '#', 1);
  v_host text := regexp_replace(lower(coalesce(substring(coalesce(p_url, '') from '^https?://([^/?#:]+)'), '')), '^www\.', '');
  v_path text := coalesce(substring(split_part(coalesce(p_url, ''), '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), '/');
  v_query text := nullif(split_part(split_part(coalesce(p_url, ''), '#', 1), '?', 2), '');
  v_head text := left(concat_ws(E'\n', p_title, p_text), coalesce((p_rules->>'head_chars')::integer, 0));
  v_pref_hit boolean;
  x text; y text;
begin
  if v_host = '' or not exists (select 1 from jsonb_array_elements_text(coalesce(p_rules->'hosts', '[]'::jsonb)) h where h <> '' and (v_host = h or v_host like '%.' || h)) then
    return 'LINK_NOT_OWN_HOST';
  end if;
  if exists (select 1 from jsonb_array_elements_text(coalesce(p_rules->'domestic', '[]'::jsonb)) d where v_url ~* d) then return 'DOMESTIC_VIEW_SELECTED'; end if;
  if exists (select 1 from jsonb_array_elements_text(coalesce(p_rules->'not_found', '[]'::jsonb)) d where v_head ~* d) then return 'LINK_NOT_FOUND_PAGE'; end if;
  if exists (select 1 from jsonb_array_elements_text(coalesce(p_rules->'refuse', '[]'::jsonb)) d where v_url ~* d) then return 'LINK_SEARCH_PAGE'; end if;
  v_pref_hit := exists (select 1 from jsonb_array_elements_text(coalesce(p_rules->'pref', '[]'::jsonb)) d where v_url ~* d);
  -- a query string only as a declared view: the university's own rule, its mapping page_view query, course_link.international_views or the page of record
  if v_query is not null and not v_pref_hit
     and not exists (select 1 from jsonb_array_elements_text(coalesce(p_rules->'query', '[]'::jsonb)) d where v_url ~* d)
     and not exists (select 1 from jsonb_array_elements_text(coalesce(p_rules->'views', '[]'::jsonb)) d where lower(v_query) = d)
     and security.course_link_international_view_v1(split_part(v_url, '?', 1)) is distinct from v_url then
    return 'LINK_QUERY_PAGE';
  end if;
  -- an old-year page: a year path segment, or a year a university's own rule reads from the address
  for y in select m[1] from regexp_matches(v_path, '(?:^|/)((?:19|20)[0-9]{2})(?=/|$)', 'g') m loop  -- fixed: a year path segment is four digits
    if y::integer < p_year then return 'LINK_OLD_YEAR'; end if;
  end loop;
  for x in select jsonb_array_elements_text(coalesce(p_rules->'year', '[]'::jsonb)) loop
    y := substring(v_url from x);
    if y ~ '^[0-9]{4}$' and y::integer < p_year then return 'LINK_OLD_YEAR'; end if;
  end loop;
  if nullif(btrim(coalesce(p_title, '')), '') is null then return 'LINK_NOT_COURSE_PAGE'; end if;
  if coalesce(p_codes, 0) > coalesce((p_rules->>'max_codes')::integer, 0) then return 'LINK_NOT_COURSE_PAGE'; end if;
  if jsonb_array_length(coalesce(p_rules->'pref', '[]'::jsonb)) > 0 and not v_pref_hit then return 'LINK_NOT_PAGE_OF_RECORD'; end if;
  return null;
end $function$
