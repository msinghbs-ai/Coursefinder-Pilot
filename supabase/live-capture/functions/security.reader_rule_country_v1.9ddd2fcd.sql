CREATE OR REPLACE FUNCTION security.reader_rule_country_v1(p_provider uuid, p_field text, p_key text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select r.value from pipeline.reader_rules_country r
   where p_provider is not null and r.field = p_field and r.rule_key = p_key and r.state = 'active'
     and r.country_code = (select c.iso_alpha2 from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = p_provider)
$function$
