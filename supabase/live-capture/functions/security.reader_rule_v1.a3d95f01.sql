CREATE OR REPLACE FUNCTION security.reader_rule_v1(p_provider uuid, p_field text, p_key text, p_default jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1801: the provider row, else the active mapping's rules block (mapping->'rules'->field->key, a provider row; GOLD1), else the global row, else the default
  select coalesce(
    (select r.value from pipeline.reader_rules r
      where r.scope = 'provider' and r.provider_id = p_provider and r.field = p_field and r.rule_key = p_key and r.state = 'active'),
    (select m.mapping -> 'rules' -> p_field -> p_key
       from (select security.d74_active_mapping_v1(p_provider, x.module) mapping, x.o
               from unnest(case p_field when 'all' then array['fees', 'intakes', 'english'] else array[p_field] end) with ordinality x(module, o)
              where p_provider is not null and p_field in ('fees', 'intakes', 'english', 'all')) m
      where jsonb_typeof(m.mapping -> 'rules' -> p_field) = 'object' and m.mapping -> 'rules' -> p_field ? p_key
      order by m.o limit 1),
    -- v7.2 close item 5: the provider's country row (pipeline.reader_rules_country) before the global row
    security.reader_rule_country_v1(p_provider, p_field, p_key),
    (select r.value from pipeline.reader_rules r
      where r.scope = 'global' and r.field = p_field and r.rule_key = p_key and r.state = 'active'),
    p_default)
$function$
