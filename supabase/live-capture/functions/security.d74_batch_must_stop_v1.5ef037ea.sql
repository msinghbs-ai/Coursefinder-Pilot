CREATE OR REPLACE FUNCTION security.d74_batch_must_stop_v1(p_written integer, p_invalid integer)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select p_written>0 and p_invalid::numeric*100>p_written::numeric*security.pipeline_num_v1('d74.intake_max_invalid_pct',2)
$function$
