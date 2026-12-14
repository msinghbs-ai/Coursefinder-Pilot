CREATE OR REPLACE FUNCTION security.d74_calendar_intakes_v1(p_mapping jsonb, p_year integer, p_output jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select case
    when jsonb_typeof(p_output->'intakes') = 'array'
         and exists (select from jsonb_array_elements(p_output->'intakes') i where i->>'year' = p_year::text) then p_output->'intakes'
    when coalesce(p_mapping->'calendar'->>'default_intakes', '') = 'true' and jsonb_typeof(p_mapping->'calendar'->'periods') = 'object' then
      coalesce((select jsonb_agg(jsonb_build_object('kind', 'calendar_default', 'period', p.key, 'date', p.value, 'year', p_year, 'campus', '',
                                                    'quote', p_mapping->'calendar'->'quotes'->>p.key,
                                                    'evidence_id', coalesce(p_mapping->'calendar'->'evidence'->p.key->>'id', p_mapping->'calendar'->>'evidence_id'),
                                                    'year_basis', 'calendar') order by p.value, p.key)
                  from jsonb_each_text(p_mapping->'calendar'->'periods') p
                 where pg_input_is_valid(p.value, 'date') and extract(year from p.value::date) = p_year), '[]'::jsonb)
    when jsonb_typeof(p_output->'intakes') = 'array' then p_output->'intakes'
    else '[]'::jsonb end
$function$
