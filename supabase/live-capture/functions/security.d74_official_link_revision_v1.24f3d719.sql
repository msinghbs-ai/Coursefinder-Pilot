CREATE OR REPLACE FUNCTION security.d74_official_link_revision_v1(p_link uuid, p_evidence uuid)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select p_link::text||':'||coalesce(p_evidence::text,'none')
$function$
