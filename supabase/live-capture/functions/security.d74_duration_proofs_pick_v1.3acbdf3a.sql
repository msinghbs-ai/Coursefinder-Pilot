CREATE OR REPLACE FUNCTION security.d74_duration_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, duration_value numeric, duration_unit text, quote text, sha256 text, reason text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if security.d74_proof_source_v1(p_provider, p_job, 'duration', p_year) = 'candidates' then
    return query select * from security.d74_duration_proofs_from_candidates_v1(p_provider, p_job, p_year);
  else
    return query select * from security.d74_duration_proofs_v1(p_provider, p_job, p_year);
  end if;
end $function$
