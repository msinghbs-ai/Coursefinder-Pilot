CREATE OR REPLACE FUNCTION security.d74_fee_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- PR-A A5: the same proof as security.d74_fee_proofs_v2, without the printed period (kept for the mapping census and sample readers)
  select v.evidence_id, v.row_number, v.course_id, v.amount, v.quote, v.sha256, v.reason from security.d74_fee_proofs_v2(p_provider, p_job, p_year) v
$function$
