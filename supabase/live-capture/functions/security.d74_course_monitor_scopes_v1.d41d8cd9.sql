CREATE OR REPLACE FUNCTION security.d74_course_monitor_scopes_v1()
 RETURNS TABLE(link_id uuid, course_id uuid, provider_id uuid, source_url text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select l.id,c.id,p.id,l.url
  from catalogue.course_links l
  join catalogue.courses c on c.id=l.course_id and c.lifecycle_status='active'
  join catalogue.providers p on p.id=c.provider_id and p.lifecycle_status='active'
  join ref.countries co on co.id=p.country_id and co.iso_alpha2='AU'
  where l.status='active' and l.link_type in ('official_course','official') and nullif(btrim(l.url),'') is not null
$function$
