CREATE OR REPLACE FUNCTION security.d74_proof_key_v1(p_provider uuid, p_kind text, p_year integer)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select md5(concat_ws('|', 'd74-proof-key-v1', x.p->>'kind', x.p->>'year', x.p->>'code', x.p->>'settings', x.p->>'rules', x.p->>'country_rules',
                       x.p->>'mapping', x.p->>'calendar'))
    from (select security.d74_proof_key_parts_v1(p_provider, p_kind, p_year) p) x
$function$
