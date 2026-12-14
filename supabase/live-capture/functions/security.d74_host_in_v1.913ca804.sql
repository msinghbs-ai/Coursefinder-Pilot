CREATE OR REPLACE FUNCTION security.d74_host_in_v1(p_url text, p_hosts text[])
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select coalesce(cardinality(p_hosts), 0) > 0 and exists (
    select from unnest(p_hosts) h,
      lateral (select regexp_replace(lower(coalesce(substring(p_url from '^https?://([^/?#:]+)'), '')), '^www\.', '') ph) x
     where x.ph <> '' and (x.ph = h or x.ph like '%.' || h))
$function$
