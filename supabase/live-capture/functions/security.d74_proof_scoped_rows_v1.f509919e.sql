CREATE OR REPLACE FUNCTION security.d74_proof_scoped_rows_v1(p_provider uuid, p_job uuid, p_year integer, p_kind text, p_pages uuid[])
 RETURNS TABLE(evidence_id uuid, proof_rows jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_pages is not null and cardinality(p_pages) = 0 then raise exception 'INVALID_INPUT: no pages' using errcode = '22023'; end if;
  perform set_config('cf.d74_proof_pages', coalesce(array_to_string(p_pages, ','), ''), true);
  if p_kind = 'fees' then
    return query select v.evidence_id, jsonb_agg(to_jsonb(v) order by v.row_number, to_jsonb(v)::text) from security.d74_fee_proofs_v2(p_provider, p_job, p_year) v group by v.evidence_id;
  elsif p_kind = 'english' then
    return query select v.evidence_id, jsonb_agg(to_jsonb(v) order by v.row_number, to_jsonb(v)::text) from security.d74_english_proofs_v2(p_provider, p_job, p_year) v group by v.evidence_id;
  elsif p_kind = 'english_tests' then
    return query select v.evidence_id, jsonb_agg(to_jsonb(v) order by v.row_number, to_jsonb(v)::text) from security.d74_english_test_proofs_v1(p_provider, p_job, p_year) v group by v.evidence_id;
  elsif p_kind = 'intakes' then
    return query select v.evidence_id, jsonb_agg(to_jsonb(v) order by v.row_number, to_jsonb(v)::text) from security.d74_intake_proofs_v1(p_provider, p_job, p_year) v group by v.evidence_id;
  else
    raise exception 'INVALID_INPUT: proof kind %', p_kind using errcode = '22023';
  end if;
  perform set_config('cf.d74_proof_pages', '', true);
end $function$
