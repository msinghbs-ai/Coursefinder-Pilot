CREATE OR REPLACE FUNCTION scholarship.value_label(p_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'scholarship'
AS $function$
  select case
    when s.award_value_type = 'percentage' and s.award_percentage is not null then
      case when s.award_value_is_maximum then 'Up to ' else '' end
      || trim(to_char(s.award_percentage, 'FM990.##'), '.') || '%'
      || case when s.award_applies_to_fee_type = 'tuition_fee' then ' of tuition fees' else ' off fees' end
      || case s.award_duration_basis when 'program_duration' then ' for the course' when 'annual_program_duration' then ' for the course' when 'per_semester' then ' a semester' when 'one_off' then ', one-off' else '' end
    when s.award_value_type = 'fixed_amount' and s.award_amount is not null then
      case when s.award_value_is_maximum then 'Up to ' else '' end
      || scholarship.money_prefix(coalesce(s.award_currency_code, 'AUD'))
      || to_char(s.award_amount, 'FM999,999,999')
      || case s.award_duration_basis when 'annual' then ' a year' when 'annual_program_duration' then ' a year for the course' when 'one_off' then ' one-off' when 'per_semester' then ' a semester' when 'program_duration' then ' for the course' else '' end
    when exists (select 1 from scholarship.award_tiers t where t.scholarship_id = s.id and t.tier_code like 'page_tier_%') then s.award_value_text
    else null end
  from scholarship.scholarships s where s.id = p_id
$function$
