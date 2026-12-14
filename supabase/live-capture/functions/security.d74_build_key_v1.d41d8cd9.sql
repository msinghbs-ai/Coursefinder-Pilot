CREATE OR REPLACE FUNCTION security.d74_build_key_v1()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select md5(coalesce(string_agg(p.proname || ':' || md5(p.prosrc), ',' order by p.proname, p.oid), '') || '|' || coalesce(security.pilot_write_validator_md5_v1(), '-'))
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'security' and p.proname like 'd74\_%'
$function$
