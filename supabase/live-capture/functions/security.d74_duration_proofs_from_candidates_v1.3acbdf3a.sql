CREATE OR REPLACE FUNCTION security.d74_duration_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, duration_value numeric, duration_unit text, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select p.evidence_id, 1::bigint, p.course_id,
    case when (p.cand).value->>'value' ~ '^[0-9]+([.][0-9]+)?$' then ((p.cand).value->>'value')::numeric end, (p.cand).value->>'unit', (p.cand).quote, p.content_hash,
    case
      when p.storage_path is null or p.content_hash is null or p.evidence_sha256 is distinct from p.content_hash then 'RETAINED_HASH_MISMATCH'
      when ((p.cand).checks->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when p.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when coalesce(((p.cand).value->>'n')::int, 0) > 1 then 'DURATION_AMBIGUOUS'
      when not ((p.cand).value->>'value' ~ '^[0-9]+([.][0-9]+)?$') or ((p.cand).value->>'value')::numeric <= 0 then 'DURATION_VALUE_INVALID'
      when (p.cand).value->>'unit' is null or not exists (select from catalogue.courses c where c.duration_unit = (p.cand).value->>'unit') then 'DURATION_UNIT_UNKNOWN'
      when ((p.cand).checks->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p.course_id
                     and l.field in ('duration', 'duration_value', 'duration_unit')) then 'MANUAL_LOCK'
      when exists (select from catalogue.courses c where c.id = p.course_id and c.duration_value is not null) then 'FIELD_ALREADY_FILLED'
      else 'ROW_VERIFIED' end
  from security.d74_candidate_rows_pages_v1(p_provider, p_job, 'duration', p_year) p
  where p.printed_exists  -- D74 reads only pages with stored text
  order by p.evidence_id
$function$
