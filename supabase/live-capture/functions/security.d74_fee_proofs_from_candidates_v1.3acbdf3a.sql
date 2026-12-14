CREATE OR REPLACE FUNCTION security.d74_fee_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled
  ), fees as (
    select p.*, (p.cand).checks ck, (p.cand).quote quote,
      case when (p.cand).value->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then ((p.cand).value->>'amount')::numeric end amount,
      coalesce((p.cand).value->>'period', '') fee_period_read
    from security.d74_candidate_pages_v1(p_provider, p_job, 'fees', p_year) p
  )
  select f.evidence_id, 1::bigint, f.course_id, f.amount, f.quote, f.content_hash,
    case
      when f.storage_path is null or f.content_hash is null or f.evidence_sha256 is distinct from f.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when (f.ck->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when f.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when (f.ck->>'international_view')::boolean is distinct from true then 'INTERNATIONAL_VIEW_UNPROVED'
      when (f.ck->>'target_year')::boolean is distinct from true
        or (not f.printed_exists and (f.cand).year_source in ('page_heading', 'mapping_year_context')) then 'TARGET_YEAR_UNPROVED'
      when (f.ck->>'year_disclaimer')::boolean then 'TARGET_YEAR_UNPROVED'
      when not f.printed_exists or (f.ck->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when (f.ck->>'aud_value')::boolean is distinct from true then 'AUD_VALUE_NOT_IN_QUOTE'
      when (f.ck->>'period_allowed')::boolean is distinct from true then 'FEE_BASIS_UNPROVED'
      when (f.ck->>'basis_proved')::boolean is distinct from true then 'FEE_BASIS_UNPROVED'
      when coalesce(cfg.on_filled, 'hold') = 'hold' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international') then 'FIELD_ALREADY_FILLED'
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international' and (row.fee_type <> 'provider_current_tuition' or row.amount = f.amount)) then 'FIELD_ALREADY_FILLED'
      when band.reason <> 'OK' then band.reason
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international' and row.fee_type = 'provider_current_tuition'
        and security.fee_basis_family_v1(row.basis) is distinct from security.fee_basis_family_v1(f.fee_period_read)) then 'FEE_BASIS_CONFLICT'
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international') then 'ROW_SUPERSEDES'
      else 'ROW_VERIFIED'
    end,
    f.fee_period_read
  from fees f cross join cfg cross join lateral (select security.d74_fee_level_reason_v2(f.course_id, f.amount, f.fee_period_read) reason) band
  order by f.evidence_id
$function$
