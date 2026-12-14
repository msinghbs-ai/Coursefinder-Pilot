CREATE OR REPLACE FUNCTION security.d74_other_test_mention_rx_v1(p_provider uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- fixed: the field and the IELTS mention key are structural (IELTS is proved by kind english); the patterns are reader rule rows
  select security.reader_rule_regex_v1(coalesce(jsonb_agg(to_jsonb(t.x) order by k.rule_key, t.o), '[]'::jsonb), 'alternation')
    from pipeline.reader_rule_keys k
    cross join lateral (select security.reader_rule_v1(p_provider, 'english', k.rule_key, null) v) r
    cross join lateral jsonb_array_elements_text(case when jsonb_typeof(r.v) = 'array' then r.v else '[]'::jsonb end) with ordinality t(x, o)
   where k.field = 'english' and k.rule_key like 'mention\_patterns\_%' and k.rule_key <> 'mention_patterns_ielts'
$function$
