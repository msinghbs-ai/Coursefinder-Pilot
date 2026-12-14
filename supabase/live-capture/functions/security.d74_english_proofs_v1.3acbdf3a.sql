CREATE OR REPLACE FUNCTION security.d74_english_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1843: the same proofs as security.d74_english_proofs_v2, without the bands column
  select p.evidence_id, p.row_number, p.course_id, p.overall, p.minimum_band, p.quote, p.sha256, p.reason
    from security.d74_english_proofs_v2(p_provider, p_job, p_year) p
$function$
