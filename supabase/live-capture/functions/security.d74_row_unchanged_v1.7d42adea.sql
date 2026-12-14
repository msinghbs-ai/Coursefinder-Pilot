CREATE OR REPLACE FUNCTION security.d74_row_unchanged_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_evidence uuid, p_row bigint, p_course uuid, p_quote text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare held text;
begin
  select j.judgement_key into held from pipeline.d74_row_judgements j
   where (j.provider_id,j.field,j.reporting_year,j.evidence_id,j.row_number)=(p_provider,p_field,p_year,p_evidence,p_row)
     and j.judged_at > now() - make_interval(hours => greatest(1,security.pipeline_num_v1('d74.rejudge_unchanged_after_hours',24)::integer));
  if held is null then return false; end if;
  return held = security.d74_judgement_key_v1(p_provider,p_job,p_field,p_year,p_evidence,p_row,p_course,p_quote);
end $function$
