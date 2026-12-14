CREATE OR REPLACE FUNCTION security.page_view_data_path_rx_v1(p_template text, p_slug text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case
    when p_template is null or length(p_template) > 300  -- fixed: template length
      or p_template !~ '^(/([A-Za-z0-9._~-]|\{(year|any|slug)\})+)+/?$'
      or (length(p_template) - length(replace(p_template, '{slug}', ''))) / length('{slug}') <> 1
      or coalesce(p_slug, '') = '' or p_slug ~ '/'
      then null
    else '^' || replace(replace(replace(
           regexp_replace(regexp_replace(lower(p_template), '/+$', ''), '([.^$*+?()\[\]{}|\\])', '\\\1', 'g'),
           '\{year\}', '[0-9]{4}'), '\{any\}', '[^/]+'),
           '\{slug\}', regexp_replace(lower(p_slug), '([.^$*+?()\[\]{}|\\])', '\\\1', 'g')) || '$'
  end
$function$
