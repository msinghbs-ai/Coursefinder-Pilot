CREATE OR REPLACE FUNCTION security.d74_proof_checkpoint_v1(p_provider uuid, p_job uuid, p_kind text, p_year integer)
 RETURNS TABLE(evidence_id uuid, proof_rows jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with k as materialized (select security.d74_proof_key_v1(p_provider, p_kind, p_year) inputs_key)  -- CF-247 s1897: keyed to what this kind's proof reads
  select c.evidence_id, c.proof_rows from pipeline.d74_proof_checkpoints c cross join k
    join pipeline.evidence_artifacts e on e.id = c.evidence_id and coalesce(e.content_hash, '') = c.evidence_sha256
   where c.job_id = p_job and c.kind = p_kind and c.reporting_year = p_year and c.inputs_key = k.inputs_key
$function$
