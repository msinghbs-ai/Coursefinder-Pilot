CREATE OR REPLACE FUNCTION security.fee_amount_forms_rx_v1(p_amount numeric, p_provider uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select '(?:' || string_agg(replace(regexp_replace(
           replace(replace(replace(f, '{trim}', g.trim_g), '{whole}', g.whole_g),
                   '{cents2}', lpad(((abs(p_amount) * 100)::bigint % 100)::text, 2, '0')),
           '([.^$*+?()\[\]{}|\\])', '\\\1', 'g'), chr(1), '[ ' || chr(160) || chr(8239) || ']?'), '|' order by o) || ')(?![0-9.])'
    from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'amount_forms', null)) = 'array'
                                        then security.reader_rule_v1(p_provider, 'fees', 'amount_forms', null) else '[]'::jsonb end) with ordinality t(f, o)
   cross join lateral (
     -- reader fix (a): a boundary before every group of three whole-part digits; digits after a decimal point are never grouped
     select regexp_replace(trim_scale(p_amount)::text, '(?<![.][0-9]{0,20})([0-9])(?=(?:[0-9]{3})+(?![0-9]))', '\1' || chr(1), 'g') trim_g,
            regexp_replace(trunc(p_amount)::bigint::text, '([0-9])(?=(?:[0-9]{3})+(?![0-9]))', '\1' || chr(1), 'g') whole_g
   ) g
   where p_amount is not null and (strpos(f, '{trim}') > 0 or strpos(f, '{whole}') > 0)
  having count(*) > 0
$function$
