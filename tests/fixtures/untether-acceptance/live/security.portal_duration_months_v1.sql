CREATE OR REPLACE FUNCTION security.portal_duration_months_v1(p_value numeric, p_unit text)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
  select case lower(coalesce(p_unit, '')) when 'year' then p_value * 12 when 'years' then p_value * 12
              when 'month' then p_value when 'months' then p_value
              when 'week' then round(p_value * 12 / 52.0) when 'weeks' then round(p_value * 12 / 52.0)
              when 'semester' then p_value * 6 when 'semesters' then p_value * 6 end  -- fixed: calendar arithmetic
$function$
