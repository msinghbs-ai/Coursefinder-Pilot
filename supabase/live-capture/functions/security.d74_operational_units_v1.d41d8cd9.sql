CREATE OR REPLACE FUNCTION security.d74_operational_units_v1()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select array['seconds', 'minutes', 'hours', 'batches', 'pages', 'chunks', 'runs', 'rows', 'receipts', 'jobs', 'bytes']::text[]
$function$
