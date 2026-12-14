CREATE OR REPLACE FUNCTION security.gdam_printed_v1(p_quote text, p_words text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select coalesce(btrim(p_words), '') <> '' and strpos(lower(regexp_replace(replace(coalesce(p_quote, ''), ',', ''), '\s+', ' ', 'g')),
                                                       lower(regexp_replace(replace(btrim(p_words), ',', ''), '\s+', ' ', 'g'))) > 0
$function$
