CREATE OR REPLACE FUNCTION security.reader_rule_regex_v1(p_values jsonb, p_form text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  -- s1801: one regular expression from a rule's list. words: \m(a|b)\M from fragments; alternation: (a|b) from fragments; literal_words: \m(a|b)\M from
  -- plain words (escaped). An empty list gives null (no match).
  select case when count(*) = 0 then null
              when p_form = 'alternation' then '(' || string_agg(x, '|' order by o) || ')'
              when p_form = 'literal_words' then '\m(' || string_agg(regexp_replace(x, '([.^$*+?()\[\]{}|\\])', '\\\1', 'g'), '|' order by o) || ')\M'
              else '\m(' || string_agg(x, '|' order by o) || ')\M' end
    from jsonb_array_elements_text(case when jsonb_typeof(p_values) = 'array' then p_values else '[]'::jsonb end) with ordinality t(x, o)
   where btrim(x) <> ''
$function$
