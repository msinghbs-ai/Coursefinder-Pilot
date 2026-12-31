CREATE OR REPLACE FUNCTION security.intake_wording_fp_v1(p_course uuid, p_evidence uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_w text; v_src text;
begin
  select w.wording, w.source into v_w, v_src
    from security.intake_page_wording_v2(p_course, p_evidence, (select e.source_url from pipeline.evidence_artifacts e where e.id = p_evidence)) w;
  return md5(case when v_src = 'signed_text' then 'signed_text|' else '' end
             || coalesce((select string_agg(s, '|' order by s) from (select distinct s from unnest(string_to_array(v_w, ' | ')) s) z), ''));
end
$function$
