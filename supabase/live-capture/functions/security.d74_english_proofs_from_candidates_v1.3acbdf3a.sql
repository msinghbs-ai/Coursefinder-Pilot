CREATE OR REPLACE FUNCTION security.d74_english_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text, components jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'english', 'on_filled', null) #>> '{}' on_filled
  ), e as (
    select p.*, (p.cand).checks ck, (p.cand).quote quote,
      case when (p.cand).value->>'overall' ~ '^[0-9]+([.][0-9]+)?$' then ((p.cand).value->>'overall')::numeric end overall,
      case when (p.cand).value->>'minimum_band' ~ '^[0-9]+([.][0-9]+)?$' then ((p.cand).value->>'minimum_band')::numeric end minimum_band,
      case when jsonb_typeof((p.cand).value->'components') = 'object' then (p.cand).value->'components' end components
    from security.d74_candidate_pages_v1(p_provider, p_job, 'english', p_year) p
  )
  select e.evidence_id, 1::bigint, e.course_id, e.overall, e.minimum_band, e.quote, e.content_hash,
    case
      when e.storage_path is null or e.content_hash is null or e.evidence_sha256 is distinct from e.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when (e.ck->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when e.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when (e.ck->>'international_view')::boolean is distinct from true then 'INTERNATIONAL_VIEW_UNPROVED'
      when (e.ck->>'year_not_required')::boolean is distinct from true
        and ((e.ck->>'reporting_year')::boolean is distinct from true or (not e.printed_exists and (e.cand).year_source = 'page_heading')) then 'REPORTING_YEAR_PAGE_UNPROVED'
      when (e.ck->>'source_allowed')::boolean is distinct from true then 'ENGLISH_SOURCE_NOT_ALLOWED'
      when (e.ck->>'block_incomplete')::boolean then 'IELTS_BLOCK_INCOMPLETE'
      when (e.ck->>'quote_len')::boolean is distinct from true then 'IELTS_QUOTE_OUTSIDE_NATIVE_RANGE'
      when not e.printed_exists or (e.ck->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when (e.ck->>'excluded')::boolean then 'IELTS_PATHWAY_OR_NON_ACADEMIC'
      when (e.ck->>'band_range')::boolean is distinct from true then 'IELTS_BAND_OUT_OF_RANGE'
      when (e.ck->>'overall_proved')::boolean is distinct from true then 'IELTS_OVERALL_UNPROVED'
      when (e.ck->>'minimum_proved')::boolean is distinct from true then 'IELTS_COMPONENT_MINIMUM_UNPROVED'
      when (e.ck->>'bands_differ')::boolean then 'IELTS_BANDS_DIFFER'
      when security.d74_english_on_filled_v2(cfg.on_filled, e.course_id, e.overall, e.components) is not null
        then security.d74_english_on_filled_v2(cfg.on_filled, e.course_id, e.overall, e.components)
      else 'ROW_VERIFIED'
    end,
    e.components
  from e cross join cfg order by e.evidence_id
$function$
