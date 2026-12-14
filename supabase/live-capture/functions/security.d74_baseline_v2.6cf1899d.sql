CREATE OR REPLACE FUNCTION security.d74_baseline_v2(p_provider uuid, p_module text, p_year integer, p_version integer)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  sample_size integer:=security.pipeline_num_v1('mapping.qualify_sample_pages',20)::integer;
  base text:=security.d74_baseline_v1(p_provider,p_module,p_year);
  pages uuid[];
  overlap integer;
begin
  if base='sample_only' then return base; end if;
  select coalesce(array_agg(x::uuid),'{}') into pages
    from jsonb_array_elements_text(coalesce(security.mapping_qualify_pages_v2(p_provider,p_version)->'pages','[]'::jsonb)) x
   where pg_input_is_valid(x,'uuid');
  if p_module='fees' then
    select count(distinct f.evidence_id) into overlap
      from catalogue.course_fees f
      join catalogue.courses c on c.id=f.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
     where f.status='active' and f.audience='international' and f.fee_year=p_year
       and f.fee_type='provider_current_tuition' and f.evidence_id=any(pages);
  elsif p_module='intakes' then
    select count(distinct i.evidence_id) into overlap
      from catalogue.course_intakes i
      join catalogue.courses c on c.id=i.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
     where i.status='active' and i.intake_year=p_year and i.start_date is not null and i.evidence_id=any(pages);
  else
    return base;
  end if;
  return case when coalesce(overlap,0)<sample_size then 'sample_only' else base end;
end $function$
