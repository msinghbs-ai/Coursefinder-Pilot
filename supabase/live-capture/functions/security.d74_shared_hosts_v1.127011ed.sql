CREATE OR REPLACE FUNCTION security.d74_shared_hosts_v1(p_provider uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with mine as (select h from unnest(security.provider_hosts_v1(p_provider)) h where h <> ''),
  theirs as (
    select regexp_replace(lower(coalesce(substring(o.website from '^(?:https?://)?([^/?#:]+)'), '')), '^www\.', '') h
      from catalogue.providers o where o.id <> p_provider and o.lifecycle_status = 'active'
    union
    select regexp_replace(lower(d.domain), '^(https?://)?(www\.)?', '')
      from pipeline.provider_extra_domains d join catalogue.providers o on o.id = d.provider_id and o.lifecycle_status = 'active'
     where d.provider_id <> p_provider and d.state = 'approved')
  select coalesce(array_agg(distinct t.h), '{}'::text[]) from theirs t
   where t.h <> '' and exists (select from mine m where t.h = m.h or t.h like '%.' || m.h or m.h like '%.' || t.h)
$function$
