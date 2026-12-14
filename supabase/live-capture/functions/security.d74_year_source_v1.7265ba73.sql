CREATE OR REPLACE FUNCTION security.d74_year_source_v1(p_provider uuid, p_year integer, p_sources jsonb, p_quote text, p_url text, p_printed text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- PR-A A4: the same proof, with no reader job (mapping_year_context then proves nothing)
  select security.d74_year_source_v2(p_provider, null, p_year, p_sources, p_quote, p_url, p_printed)
$function$
