CREATE OR REPLACE FUNCTION security.d74_proof_equivalence_report_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with q as (
    select x.id, x.provider_id, x.job_id, x.field, x.evidence_id, x.reader_build, x.rules_sha, x.d74_reason, x.candidate_reason, x.d74_value, x.candidate_value, x.equal, x.compared_at
      from pipeline.d74_proof_equivalence x
    union all
    select x.id, x.provider_id, x.job_id, x.field, x.evidence_id, x.reader_build, x.rules_sha, x.d74_reason, x.candidate_reason, x.d74_value, x.candidate_value, x.equal, x.compared_at
      from pipeline.d74_proof_equivalence_rows x)
  select jsonb_build_object(
    'setting', security.toolset_setting('pipeline', 'd74.proof_source') #>> '{}',
    'scope', security.toolset_setting('pipeline', 'd74.equivalence_scope') #>> '{}',
    'by_field', coalesce((select jsonb_agg(jsonb_build_object('field', z.field, 'reader_build', z.reader_build, 'jobs', z.jobs, 'rows', z.rows, 'differences', z.diff,
                  'universities', z.unis, 'rules_shas', z.shas) order by z.field)
       from (select q.field, q.reader_build, count(distinct q.job_id) jobs, count(*) rows, count(*) filter (where not q.equal) diff,
                    count(distinct q.provider_id) unis, count(distinct q.rules_sha) shas from q group by 1, 2) z), '[]'::jsonb),
    'differences', coalesce((select jsonb_agg(jsonb_build_object('job_id', d.job_id, 'provider_id', d.provider_id, 'field', d.field, 'evidence_id', d.evidence_id,
                  'd74', d.d74_reason, 'container', d.candidate_reason, 'd74_value', d.d74_value, 'container_value', d.candidate_value) order by d.compared_at desc)
       from (select * from q where not q.equal order by q.compared_at desc limit 200) d), '[]'::jsonb))  -- fixed: the report's own page size
$function$
