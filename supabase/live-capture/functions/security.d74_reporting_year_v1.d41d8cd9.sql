CREATE OR REPLACE FUNCTION security.d74_reporting_year_v1()
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select extract(year from (now() at time zone 'Australia/Melbourne'))::integer
         + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::integer
$function$
