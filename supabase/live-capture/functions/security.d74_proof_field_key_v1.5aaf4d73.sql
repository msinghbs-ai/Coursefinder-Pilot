CREATE OR REPLACE FUNCTION security.d74_proof_field_key_v1(p_provider uuid, p_field text, p_year integer)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select md5(string_agg(k.kind || '=' || security.d74_proof_key_v1(p_provider, k.kind, p_year), ',' order by k.kind))
    from unnest(security.d74_proof_kinds_v1(p_field)) k(kind)
$function$
