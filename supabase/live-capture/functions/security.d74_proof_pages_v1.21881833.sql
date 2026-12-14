CREATE OR REPLACE FUNCTION security.d74_proof_pages_v1(p_job uuid)
 RETURNS TABLE(evidence_id uuid, sha text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select distinct r.evidence_id, coalesce(e.content_hash, '')
    from pipeline.reader_job_item_results r join pipeline.evidence_artifacts e on e.id = r.evidence_id
   where r.job_id = p_job and r.status = 'ok'
$function$
