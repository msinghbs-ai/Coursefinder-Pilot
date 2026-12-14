CREATE OR REPLACE FUNCTION security.d74_english_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text, components jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cp uuid[];
begin
  if security.d74_proof_source_v1(p_provider, p_job, 'english', p_year) = 'candidates' then
    return query select * from security.d74_english_proofs_from_candidates_v1(p_provider, p_job, p_year);
    return;
  end if;
  -- CF-247 PR N: one proof per page: the container's rows for the pages it proved, the database proof (PR L's stored chunks) for the others
  cp := security.d74_container_pages_v1(p_provider, p_job, 'english', p_year);
  if cardinality(cp) > 0 then
    return query select v.* from security.d74_english_proofs_from_candidates_v1(p_provider, p_job, p_year) v where v.evidence_id = any (cp);
  end if;
  if security.d74_proof_ready_v1(p_provider, p_job, 'english', p_year) then
    return query select v.* from security.d74_proof_rows_english_v1(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));
  else
    return query select v.* from security.d74_english_proofs_v2(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));
  end if;
end $function$
