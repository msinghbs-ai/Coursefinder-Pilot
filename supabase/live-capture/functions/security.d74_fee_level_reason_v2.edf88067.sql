CREATE OR REPLACE FUNCTION security.d74_fee_level_reason_v2(p_course uuid, p_amount numeric, p_period text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when coalesce(security.fee_basis_family_v1(p_period), 'annual') = 'annual' then security.d74_fee_level_reason_v1(p_course, p_amount)
    else coalesce((
      select case
        when b.floor is null or b.ceiling is null or b.floor > b.ceiling then 'FEE_LEVEL_BAND_MISSING'
        when p_amount not between b.floor and b.ceiling then 'FEE_OUTSIDE_LEVEL_BAND'
        else 'OK' end
      from catalogue.courses c join ref.study_levels l on l.id = c.study_level_id
      cross join lateral (
        select security.pipeline_num_v1('d74.fee_level.' || l.code || '.' || security.fee_basis_family_v1(p_period) || '.min', null) floor,
               security.pipeline_num_v1('d74.fee_level.' || l.code || '.' || security.fee_basis_family_v1(p_period) || '.max', null) ceiling
      ) b
      where c.id = p_course), 'FEE_LEVEL_BAND_MISSING') end
$function$
