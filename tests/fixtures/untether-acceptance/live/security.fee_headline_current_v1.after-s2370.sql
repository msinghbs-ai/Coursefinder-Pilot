CREATE OR REPLACE FUNCTION security.fee_headline_current_v1(p_course uuid, p_year integer, p_headline jsonb)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_typeof(p_headline) = 'object' and (p_headline->>'year')::int >= p_year and exists (
    select from catalogue.course_fees r where r.course_id = p_course and r.status = 'active' and r.fee_type = 'provider_current_tuition' and r.fee_year = (p_headline->>'year')::int
       and r.amount = (p_headline->>'amount')::numeric and trim(r.currency_code) = p_headline->>'currency' and p_headline->>'basis' in (r.basis, api.website_v2_fee_basis(r.basis))), false)
$function$
