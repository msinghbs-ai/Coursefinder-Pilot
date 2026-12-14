CREATE OR REPLACE FUNCTION security.d74_baseline_v1(p_provider uuid, p_module text, p_year integer)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  sample_size integer:=security.pipeline_num_v1('mapping.qualify_sample_pages',20)::integer;
  admitted integer;
begin
  if p_module='fees' then
    select count(*) into admitted from (select f.id from catalogue.course_fees f join catalogue.courses c
      on c.id=f.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
      where f.status='active' and f.audience='international' and f.fee_year=p_year
        and f.fee_type='provider_current_tuition' and f.evidence_id is not null
      limit sample_size) sample;
    return case when admitted<sample_size then 'sample_only' else 'admitted' end;
  elsif p_module='intakes' then
    select count(*) into admitted from (select i.id from catalogue.course_intakes i join catalogue.courses c
      on c.id=i.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
      where i.status='active' and i.intake_year=p_year and i.start_date is not null and i.evidence_id is not null
      limit sample_size) sample;
    return case when admitted<sample_size then 'sample_only' else 'admitted_subset' end;
  end if;
  raise exception 'D74: unsupported field baseline';
end $function$
