CREATE OR REPLACE FUNCTION security.d74_proof_equivalence_clean_v1(p_field text, p_build text, p_rules_sha text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- PR J: by d74.equivalence_scope. rules_sha: at least d74.equivalence_min_jobs jobs of the field on this build and rules sha-256, all equal. build: at least
  -- that many jobs of the field on this build across universities, none unequal, and at least one equal job on this rules sha-256.
  with q as (
    select x.job_id, x.equal, x.rules_sha from pipeline.d74_proof_equivalence x where x.field = p_field and x.reader_build = p_build
    union all
    select x.job_id, x.equal, x.rules_sha from pipeline.d74_proof_equivalence_rows x where x.field = p_field and x.reader_build = p_build
  ), scope as (select coalesce(security.toolset_setting('pipeline', 'd74.equivalence_scope') #>> '{}', 'rules_sha') s)
  select case when (select s from scope) = 'build'
    then (select count(distinct q.job_id) >= security.pipeline_num_v1('d74.equivalence_min_jobs', 20)::int and bool_and(q.equal) from q)
         and exists (select from q where q.rules_sha = p_rules_sha and q.equal)
    else (select count(distinct q.job_id) >= security.pipeline_num_v1('d74.equivalence_min_jobs', 20)::int and bool_and(q.equal) from q where q.rules_sha = p_rules_sha) end
$function$
