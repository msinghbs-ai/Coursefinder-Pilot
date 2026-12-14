CREATE OR REPLACE FUNCTION security.d74_proof_compare_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- PR J: D74's proof and the container's proof of one job, side by side (both read-only); every row recorded, equal only when reason and value agree
declare k jsonb := security.d74_job_rules_v1(p_provider, p_job, p_field, p_year); n int; d int;
begin
  if coalesce((k->>'readings')::int, 0) = 0 or (k->>'covered')::int <> (k->>'readings')::int or (k->>'rules_shas')::int <> 1 then
    return jsonb_build_object('compared', false, 'why', 'not_covered', 'detail', k);
  end if;
  if p_field = 'fees' then
    insert into pipeline.d74_proof_equivalence (provider_id, job_id, field, reporting_year, evidence_id, reader_build, rules_sha, d74_reason, candidate_reason, d74_value, candidate_value, equal)
    select p_provider, p_job, 'fees', p_year, coalesce(a.evidence_id, b.evidence_id), k->>'reader_build', k->>'rules_sha', a.reason, b.reason,
           case when a.evidence_id is not null then jsonb_build_object('course_id', a.course_id, 'amount', a.amount, 'quote', a.quote, 'period', a.period) end,
           case when b.evidence_id is not null then jsonb_build_object('course_id', b.course_id, 'amount', b.amount, 'quote', b.quote, 'period', b.period) end,
           a.reason is not distinct from b.reason and a.course_id is not distinct from b.course_id and a.amount is not distinct from b.amount
             and a.quote is not distinct from b.quote and a.period is not distinct from b.period
      from security.d74_fee_proofs_v2(p_provider, p_job, p_year) a
      full join security.d74_fee_proofs_from_candidates_v1(p_provider, p_job, p_year) b on b.evidence_id = a.evidence_id and b.row_number = a.row_number;
  else
    insert into pipeline.d74_proof_equivalence (provider_id, job_id, field, reporting_year, evidence_id, reader_build, rules_sha, d74_reason, candidate_reason, d74_value, candidate_value, equal)
    select p_provider, p_job, 'english', p_year, coalesce(a.evidence_id, b.evidence_id), k->>'reader_build', k->>'rules_sha', a.reason, b.reason,
           case when a.evidence_id is not null then jsonb_build_object('course_id', a.course_id, 'overall', a.overall, 'minimum_band', a.minimum_band, 'quote', a.quote, 'components', a.components) end,
           case when b.evidence_id is not null then jsonb_build_object('course_id', b.course_id, 'overall', b.overall, 'minimum_band', b.minimum_band, 'quote', b.quote, 'components', b.components) end,
           a.reason is not distinct from b.reason and a.course_id is not distinct from b.course_id and a.overall is not distinct from b.overall
             and a.minimum_band is not distinct from b.minimum_band and a.quote is not distinct from b.quote
             and (select coalesce(jsonb_object_agg(x.k, x.v::numeric), '{}'::jsonb) from jsonb_each_text(coalesce(a.components, '{}'::jsonb)) x(k, v))
                 is not distinct from (select coalesce(jsonb_object_agg(x.k, x.v::numeric), '{}'::jsonb) from jsonb_each_text(coalesce(b.components, '{}'::jsonb)) x(k, v))
      from security.d74_english_proofs_v2(p_provider, p_job, p_year) a
      full join security.d74_english_proofs_from_candidates_v1(p_provider, p_job, p_year) b on b.evidence_id = a.evidence_id and b.row_number = a.row_number;
  end if;
  get diagnostics n = row_count;
  if n = 0 then  -- nothing to judge on either side: the job is compared and agrees
    insert into pipeline.d74_proof_equivalence (provider_id, job_id, field, reporting_year, evidence_id, reader_build, rules_sha, equal)
    values (p_provider, p_job, p_field, p_year, null, k->>'reader_build', k->>'rules_sha', true);
  end if;
  select count(*) filter (where not q.equal) into d from pipeline.d74_proof_equivalence q
   where q.job_id = p_job and q.field = p_field and q.rules_sha = k->>'rules_sha' and q.compared_at = now();  -- this call's rows (same transaction)
  return jsonb_build_object('compared', true, 'rows', n, 'differences', d, 'reader_build', k->>'reader_build', 'rules_sha', k->>'rules_sha');
end $function$
