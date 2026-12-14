CREATE OR REPLACE FUNCTION security.d74_proof_compare_rows_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- PR J part 2: D74's proof and the container's proof of one job for intakes, closing dates or durations, side by side (both read-only)
declare k jsonb := security.d74_job_rules_v1(p_provider, p_job, p_field, p_year); n int; d int;
begin
  if p_field not in ('intakes', 'deadline', 'duration') then raise exception 'INVALID_INPUT: field %', p_field using errcode = '22023'; end if;
  if coalesce((k->>'readings')::int, 0) = 0 or (k->>'covered')::int <> (k->>'readings')::int or (k->>'rules_shas')::int <> 1 then
    return jsonb_build_object('compared', false, 'why', 'not_covered', 'detail', k);
  end if;
  if p_field = 'intakes' then
    insert into pipeline.d74_proof_equivalence_rows (provider_id, job_id, field, reporting_year, evidence_id, row_number, reader_build, rules_sha, d74_reason, candidate_reason, d74_value, candidate_value, equal)
    select p_provider, p_job, 'intakes', p_year, coalesce(a.evidence_id, b.evidence_id), coalesce(a.row_number, b.row_number), k->>'reader_build', k->>'rules_sha', a.reason, b.reason,
           case when a.evidence_id is not null then jsonb_build_object('course_id', a.course_id, 'campus_id', a.campus_id, 'start_date', a.start_date, 'label', a.intake_label, 'quote', a.quote) end,
           case when b.evidence_id is not null then jsonb_build_object('course_id', b.course_id, 'campus_id', b.campus_id, 'start_date', b.start_date, 'label', b.intake_label, 'quote', b.quote) end,
           a.reason is not distinct from b.reason and a.course_id is not distinct from b.course_id and a.campus_id is not distinct from b.campus_id
             and a.start_date is not distinct from b.start_date and a.intake_label is not distinct from b.intake_label and a.quote is not distinct from b.quote
      from security.d74_intake_proofs_v1(p_provider, p_job, p_year) a
      full join security.d74_intake_proofs_from_candidates_v1(p_provider, p_job, p_year) b on b.evidence_id = a.evidence_id and b.row_number = a.row_number;
  elsif p_field = 'deadline' then
    insert into pipeline.d74_proof_equivalence_rows (provider_id, job_id, field, reporting_year, evidence_id, row_number, reader_build, rules_sha, d74_reason, candidate_reason, d74_value, candidate_value, equal)
    select p_provider, p_job, 'deadline', p_year, coalesce(a.evidence_id, b.evidence_id), coalesce(a.row_number, b.row_number), k->>'reader_build', k->>'rules_sha', a.reason, b.reason,
           case when a.evidence_id is not null then jsonb_build_object('course_id', a.course_id, 'intake_id', a.intake_id, 'deadline', a.deadline, 'quote', a.quote) end,
           case when b.evidence_id is not null then jsonb_build_object('course_id', b.course_id, 'intake_id', b.intake_id, 'deadline', b.deadline, 'quote', b.quote) end,
           a.reason is not distinct from b.reason and a.course_id is not distinct from b.course_id and a.intake_id is not distinct from b.intake_id
             and a.deadline is not distinct from b.deadline and a.quote is not distinct from b.quote
      from security.d74_deadline_proofs_v1(p_provider, p_job, p_year) a
      full join security.d74_deadline_proofs_from_candidates_v1(p_provider, p_job, p_year) b on b.evidence_id = a.evidence_id and b.row_number = a.row_number;
  else
    insert into pipeline.d74_proof_equivalence_rows (provider_id, job_id, field, reporting_year, evidence_id, row_number, reader_build, rules_sha, d74_reason, candidate_reason, d74_value, candidate_value, equal)
    select p_provider, p_job, 'duration', p_year, coalesce(a.evidence_id, b.evidence_id), coalesce(a.row_number, b.row_number), k->>'reader_build', k->>'rules_sha', a.reason, b.reason,
           case when a.evidence_id is not null then jsonb_build_object('course_id', a.course_id, 'value', a.duration_value, 'unit', a.duration_unit, 'quote', a.quote) end,
           case when b.evidence_id is not null then jsonb_build_object('course_id', b.course_id, 'value', b.duration_value, 'unit', b.duration_unit, 'quote', b.quote) end,
           a.reason is not distinct from b.reason and a.course_id is not distinct from b.course_id and a.duration_value is not distinct from b.duration_value
             and a.duration_unit is not distinct from b.duration_unit and a.quote is not distinct from b.quote
      from security.d74_duration_proofs_v1(p_provider, p_job, p_year) a
      full join security.d74_duration_proofs_from_candidates_v1(p_provider, p_job, p_year) b on b.evidence_id = a.evidence_id and b.row_number = a.row_number;
  end if;
  get diagnostics n = row_count;
  if n = 0 then
    insert into pipeline.d74_proof_equivalence_rows (provider_id, job_id, field, reporting_year, evidence_id, reader_build, rules_sha, equal)
    values (p_provider, p_job, p_field, p_year, null, k->>'reader_build', k->>'rules_sha', true);
  end if;
  select count(*) filter (where not q.equal) into d from pipeline.d74_proof_equivalence_rows q
   where q.job_id = p_job and q.field = p_field and q.rules_sha = k->>'rules_sha' and q.compared_at = now();  -- this call's rows (same transaction)
  return jsonb_build_object('compared', true, 'rows', n, 'differences', d, 'reader_build', k->>'reader_build', 'rules_sha', k->>'rules_sha');
end $function$
