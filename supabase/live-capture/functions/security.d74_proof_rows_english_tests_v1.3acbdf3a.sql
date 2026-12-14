CREATE OR REPLACE FUNCTION security.d74_proof_rows_english_tests_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select x.* from security.d74_proof_checkpoint_v1(p_provider, p_job, 'english_tests', p_year) c
   cross join lateral jsonb_to_recordset(c.proof_rows) x(evidence_id uuid, row_number bigint, course_id uuid, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text)
$function$
