CREATE OR REPLACE FUNCTION security.d74_proof_ready_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- CF-247 PR N: only the pages the database proves for each kind
  with k as materialized (
    select (select jsonb_object_agg(x.kind, security.d74_proof_key_v1(p_provider, x.kind, p_year)) from unnest(security.d74_proof_kinds_v1(p_field)) x(kind)) inputs_keys,  -- CF-247 s1897: each kind's proof key
           now() - make_interval(mins => security.pipeline_num_v1('d74.proof_checkpoint_max_age_minutes', 120)::integer) fresh)
  select not exists (
    select from unnest(security.d74_proof_kinds_v1(p_field)) kd(kind) cross join lateral security.d74_proof_kind_pages_v1(p_provider, p_job, kd.kind, p_year) pg cross join k
     where not exists (select from pipeline.d74_proof_checkpoints c
                        where (c.job_id, c.kind, c.reporting_year, c.evidence_id, c.evidence_sha256, c.inputs_key) = (p_job, kd.kind, p_year, pg.evidence_id, pg.sha, k.inputs_keys->>kd.kind)
                          and c.proved_at >= k.fresh and c.proved_at >= security.d74_page_text_at_v1(pg.evidence_id, pg.sha)))  -- CF-247 s1913
$function$
