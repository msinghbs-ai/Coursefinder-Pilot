CREATE OR REPLACE FUNCTION security.d74_english_test_proofs_ck_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if security.d74_proof_ready_v1(p_provider, p_job, 'english', p_year) then
    return query select * from security.d74_proof_rows_english_tests_v1(p_provider, p_job, p_year);
  else
    return query select * from security.d74_english_test_proofs_v1(p_provider, p_job, p_year);
  end if;
end $function$
