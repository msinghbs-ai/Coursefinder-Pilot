CREATE OR REPLACE FUNCTION security.d74_container_pages_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_cur text; v_build text; v_out uuid[];
begin
  if p_field not in ('fees', 'english', 'intakes') then return '{}'::uuid[]; end if;
  if coalesce(security.toolset_setting('pipeline', 'd74.proof_source') #>> '{}', 'db') <> 'container' then return '{}'::uuid[]; end if;
  v_cur := security.d74_rules_sha_v1(p_provider, p_year);
  select j.reader_build into v_build from pipeline.reader_jobs j where j.id = p_job;
  if not coalesce(security.d74_proof_equivalence_clean_v1(p_field, v_build, v_cur), false) then return '{}'::uuid[]; end if;
  select coalesce(array_agg(distinct r.evidence_id), '{}'::uuid[]) into v_out
    from pipeline.reader_job_item_results r
    join pipeline.evidence_artifacts e on e.id = r.evidence_id and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = p_provider
   where r.job_id = p_job and r.route = 'fields_v1' and r.status = 'ok'
     and r.output -> 'd74_proof' ->> 'year' = p_year::text and r.output -> 'd74_proof' ->> 'rules_sha' = v_cur
     and (p_field in ('fees', 'english') or coalesce(r.output -> 'd74_proof' ->> 'version', '') not in ('', 'd74-proof-v1'))
     and not exists (select from pipeline.d74_proved_candidates c where c.evidence_id = r.evidence_id and c.route = r.route and c.reader_version = r.reader_version
                       and c.field = p_field and c.reporting_year = p_year and not c.portable)
     and not exists (select from pipeline.d74_proved_rows c where c.evidence_id = r.evidence_id and c.route = r.route and c.reader_version = r.reader_version
                       and c.field = p_field and c.reporting_year = p_year and not c.portable);
  return v_out;
end $function$
