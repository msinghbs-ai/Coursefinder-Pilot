CREATE OR REPLACE FUNCTION security.d74_rules_sha_v1(p_provider uuid, p_year integer)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select security.d74_proof_snapshot_v1(p_provider, p_year, null) ->> 'rules_sha'
$function$
