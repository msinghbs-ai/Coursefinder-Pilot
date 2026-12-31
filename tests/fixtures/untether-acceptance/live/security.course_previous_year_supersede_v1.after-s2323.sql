CREATE OR REPLACE FUNCTION security.course_previous_year_supersede_v1(p_course_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_year integer := security.d74_reporting_year_v1();  -- s2323: a year still in force for the course (a start not past) is never taken off
  v_fee_due integer; v_fee_done integer; v_int_due integer; v_int_done integer;
  v_courses uuid[];
begin
  select count(*) into v_fee_due from catalogue.course_fees f
   where f.status = 'active' and f.fee_year < v_year and security.course_year_in_force_v1(f.course_id) >= v_year and (p_course_ids is null or f.course_id = any (p_course_ids))
     and exists (select from catalogue.course_fees n where n.course_id = f.course_id and n.fee_type = f.fee_type and n.audience is not distinct from f.audience
                   and security.fee_basis_family_v1(n.basis) is not distinct from security.fee_basis_family_v1(f.basis)  -- s1967: same basis family only
                   and n.status = 'active' and n.fee_year = v_year);
  with u as (
    update catalogue.course_fees f set status = 'superseded', updated_at = now(),
           notes = coalesce(f.notes || ' | ', '') || 'superseded by the ' || v_year || ' fee of the same course, type and audience (s1764) ' || to_char(now() at time zone 'Australia/Melbourne', 'YYYY-MM-DD')
     where f.status = 'active' and f.fee_year < v_year and security.course_year_in_force_v1(f.course_id) >= v_year and (p_course_ids is null or f.course_id = any (p_course_ids))
       and exists (select from catalogue.course_fees n where n.course_id = f.course_id and n.fee_type = f.fee_type and n.audience is not distinct from f.audience
                     and security.fee_basis_family_v1(n.basis) is not distinct from security.fee_basis_family_v1(f.basis)  -- s1967: same basis family only
                     and n.status = 'active' and n.fee_year = v_year)
    returning f.course_id)
  select count(*), array_agg(distinct u.course_id) into v_fee_done, v_courses from u;

  select count(*) into v_int_due from catalogue.course_intakes i
   where i.status = 'active' and i.intake_year < v_year and security.course_year_in_force_v1(i.course_id) >= v_year and (p_course_ids is null or i.course_id = any (p_course_ids))
     and exists (select from catalogue.course_intakes n where n.course_id = i.course_id and n.status = 'active' and n.intake_year = v_year);
  with u as (
    update catalogue.course_intakes i set status = 'inactive'
     where i.status = 'active' and i.intake_year < v_year and security.course_year_in_force_v1(i.course_id) >= v_year and (p_course_ids is null or i.course_id = any (p_course_ids))
       and exists (select from catalogue.course_intakes n where n.course_id = i.course_id and n.status = 'active' and n.intake_year = v_year)
    returning i.course_id)
  select count(*), coalesce(v_courses, '{}') || coalesce(array_agg(distinct u.course_id), '{}') into v_int_done, v_courses from u;

  if cardinality(v_courses) > 0 then
    perform search.refresh_course_enrichment_scoped_v1(array(select distinct x from unnest(v_courses) x), true);
  end if;
  return jsonb_build_object('reporting_year', v_year, 'fees_superseded', v_fee_done, 'fees_held', v_fee_due - v_fee_done,
                            'intakes_inactive', v_int_done, 'intakes_held', v_int_due - v_int_done, 'courses', coalesce(cardinality(v_courses), 0));
end $function$
