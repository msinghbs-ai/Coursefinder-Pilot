CREATE OR REPLACE FUNCTION security.d74_course_field_state_v1(p_course uuid, p_field text, p_year integer)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select md5(coalesce(case p_field
    when 'fees' then (select string_agg(f.id::text||':'||f.status||':'||coalesce(f.amount::text,'')||':'||coalesce(f.basis,'')||':'||coalesce(f.updated_at::text,''),',' order by f.id)
      from catalogue.course_fees f where f.course_id=p_course and f.audience='international' and f.fee_type='provider_current_tuition' and f.fee_year=p_year)
    when 'english' then (select string_agg(e.id::text||':'||coalesce(e.status,'')||':'||coalesce(e.overall_score::text,'')||':'||coalesce(e.component_scores::text,''),',' order by e.id)
      from catalogue.course_english_requirements e where e.course_id=p_course)
    when 'intakes' then (select string_agg(i.id::text||':'||coalesce(i.status,'')||':'||coalesce(i.start_date::text,'')||':'||coalesce(i.campus_id::text,'')||':'||coalesce(i.intake_label,''),',' order by i.id)
      from catalogue.course_intakes i where i.course_id=p_course and i.intake_year=p_year)
  end,''))
$function$
