CREATE OR REPLACE FUNCTION security.reader_rule_in_mapping_v1(p_provider uuid, p_mapping jsonb, p_field text, p_key text, p_default jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1840: security.reader_rule_v1's precedence (provider row, mapping rules block, global row, default) with the given mapping in place of the active one
  select case when p_mapping is null then security.reader_rule_v1(p_provider, p_field, p_key, p_default)
    else coalesce(
      (select r.value from pipeline.reader_rules r
        where r.scope = 'provider' and r.provider_id = p_provider and r.field = p_field and r.rule_key = p_key and r.state = 'active'),
      case when jsonb_typeof(p_mapping -> 'rules' -> p_field) = 'object' and p_mapping -> 'rules' -> p_field ? p_key then p_mapping -> 'rules' -> p_field -> p_key end,
      security.reader_rule_country_v1(p_provider, p_field, p_key),  -- v7.2 close item 5: the provider's country row before the global row
      (select r.value from pipeline.reader_rules r
        where r.scope = 'global' and r.field = p_field and r.rule_key = p_key and r.state = 'active'),
      p_default) end
$function$
