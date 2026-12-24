CREATE OR REPLACE FUNCTION security.d74_fee_proofs_v2(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1801 (Platform Admin 8 Dec 2026 06:36): every vocabulary is a reader rule (security.reader_rule_v1: R1 periods, R2 basis wording, R3 AUD markers,
  -- R4 foreign codes, R5 year sources, R6 domestic addresses, R10 on_filled); the proof checks themselves stay fixed.
  -- PR-A A5: also returns the period the reader gave; a period outside the annual family is proved by fees.period_patterns and banded by its own
  -- settings; a fee is compared only with live fees of its own period family (never converted). PR-A A4: the year proof has the reader job.
  with cfg as materialized (
    select array(select jsonb_array_elements_text(security.reader_rule_v1(p_provider, 'fees', 'allowed_periods', null))) periods,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'basis_patterns', null), 'words') basis_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'aud_markers', null), 'alternation') aud_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'foreign_currency_codes', null), 'literal_words') foreign_rx,
      security.reader_rule_v1(p_provider, 'fees', 'year_sources', null) year_sources,
      security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled
  ), fees as (
    select p.*,p.output->'fee' fee,p.output#>>'{fee,quote}' quote,
      case when p.output#>>'{fee,amount}' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (p.output#>>'{fee,amount}')::numeric end amount,
      coalesce(p.output#>>'{fee,period}',p.output->>'fee_period','') fee_period_read,
      p.output#>>'{fee,period_quote}' fee_period_quote,
      -- CF-247 s2006: the course's own fee page, configured as a companion (s1997), proving the same one course
      (p.bound is distinct from true and security.d74_fee_companion_bound_v1(p_provider, p.evidence_id, p.source_url, p.course_id)) companion
    from security.d74_course_pages_v1(p_provider,p_job) p
    where jsonb_typeof(p.output->'fee')='object'
  )
  select f.evidence_id,1::bigint,f.course_id,f.amount,f.quote,f.content_hash,
    case
      when f.storage_path is null or f.content_hash is null or f.evidence_sha256 is distinct from f.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider,f.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when f.bound is distinct from true and not f.companion then 'OFFICIAL_COURSE_BINDING_MISSING'
      when f.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      -- v7.2 writers (Platform Admin 11 Dec 2026 11:20, "Keep 2026 labelled"): the university's own international page, bound to the course, prints
      -- only an earlier year's fee (the quote prints that year and is on the page): the reporting year is not published; the earlier value stays
      when f.fee->>'year' ~ '^[0-9]{4}$' and (f.fee->>'year')::integer < p_year
        and coalesce(security.gdam_printed_v1(f.quote, f.fee->>'year'), false)
        and f.printed is not null and coalesce(security.gdam_printed_v1(f.printed, f.quote), false) then 'FEE_YEAR_NOT_PUBLISHED'
      when f.fee->>'year' is distinct from p_year::text
        or security.d74_quote_other_year_only_v1(f.quote,p_year)  -- s1959 F: a quote printing another year never borrows the target year
        or (f.fee->>'year_basis' is distinct from 'fee_schedule'  -- CF-247 s2151: a page fee with no printed year takes its year from the fee list below
            and security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources,f.quote,f.source_url,f.printed) is null) then 'TARGET_YEAR_UNPROVED'
      -- CF-247 s2151 (release 115b): the year of a page fee printed with no year comes only from the university's registered fee list
      when f.fee->>'year_basis' = 'fee_schedule' and not coalesce((security.fee_page_schedule_year_v1(p_provider,f.course_id,p_year,f.amount)->>'ok')::boolean,false)
        then coalesce(security.fee_page_schedule_year_v1(p_provider,f.course_id,p_year,f.amount)->>'reason','TARGET_YEAR_UNPROVED')
      -- s1823 (COORD-20261208-448): a page that says its fee is not for the target year (reader rule fees.year_disclaimer_patterns) never proves it
      when exists(select from jsonb_array_elements_text(coalesce(security.reader_rule_v1(p_provider, 'fees', 'year_disclaimer_patterns', null), '[]'::jsonb)) dx
        where coalesce(f.printed, '') ~* replace(dx, '{year}', p_year::text)) then 'TARGET_YEAR_UNPROVED'
      when f.printed is null or not coalesce(security.gdam_printed_v1(f.printed,f.quote),false) then 'QUOTE_NOT_ON_PAGE'
      when f.amount is null or f.amount<=0 or coalesce(f.quote ~* cfg.foreign_rx,false)
        or not coalesce(replace(f.quote,',','') ~* (cfg.aud_rx||security.fee_amount_forms_rx_v1(f.amount,p_provider)),false)
        then 'AUD_VALUE_NOT_IN_QUOTE'
      -- CF-247 s2006: a companion amount is first-year by its own wording (s1997, s2000), or it is held
      when f.companion and not security.d74_fee_first_year_v1(p_provider, f.quote) then 'FEE_BASIS_UNPROVED'
      when not (f.fee_period_read = any (cfg.periods)) then 'FEE_BASIS_UNPROVED'
      -- s1967 Engine-FirstYearFeeBasis step 1: an annual reading whose quote or period quote prints another period's wording is unproved
      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual'
        and security.d74_fee_other_period_v1(p_provider,f.quote,f.fee_period_quote) then 'FEE_BASIS_UNPROVED'
      -- PR-A A5: the annual family is proved by fees.basis_patterns; any other printed period by its own fees.period_patterns wording
      -- v7.2 close item 6: or the reader's period quote (fee.period_quote), printed on the same stored page, carries the basis wording
      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and not coalesce(f.quote ~* cfg.basis_rx,false)
        and not security.d74_fee_first_year_v1(p_provider, f.quote)  -- CF-247 s2006: first-year wording proves a first-year basis
        and not coalesce(f.fee_period_quote ~* cfg.basis_rx and security.gdam_printed_v1(f.printed,f.fee_period_quote)
          and security.d74_period_quote_owned_v1(f.printed,f.quote,f.fee_period_quote,cfg.aud_rx),false) then 'FEE_BASIS_UNPROVED'
      when security.fee_basis_family_v1(f.fee_period_read) is distinct from 'annual'
        and not security.d74_fee_period_proved_v1(p_provider,f.fee_period_read,f.quote,
          case when coalesce(security.gdam_printed_v1(f.printed,f.fee_period_quote),false) and security.d74_period_quote_owned_v1(f.printed,f.quote,f.fee_period_quote,cfg.aud_rx)
            and not coalesce(f.quote ~* cfg.basis_rx,false) then f.fee_period_quote end) then 'FEE_BASIS_UNPROVED'
      when coalesce(cfg.on_filled,'hold')='hold' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international') then 'FIELD_ALREADY_FILLED'
      -- s1805 (COORD-20261208-426 item 6): supersede_if_differs holds the same amount, and supersedes a different one once the level check passes
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international' and (row.fee_type<>'provider_current_tuition' or row.amount=f.amount)) then 'FIELD_ALREADY_FILLED'
      when band.reason<>'OK' then band.reason
      -- s1829 (COORD-20261208-460, P0); PR-A A5: a live tuition row of another period family (a course total, a semester fee) is a conflict for a
      -- person, never a supersede
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international' and row.fee_type='provider_current_tuition'
        and security.fee_basis_family_v1(row.basis) is distinct from security.fee_basis_family_v1(f.fee_period_read)) then 'FEE_BASIS_CONFLICT'
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international') then 'ROW_SUPERSEDES'
      else 'ROW_VERIFIED'
    end,
    -- CF-247 s2006: a stated first-year fee is first_year, never annual
    case when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and security.d74_fee_first_year_v1(p_provider, f.quote)
         then 'first_year' else f.fee_period_read end
  from fees f cross join cfg cross join lateral(select security.d74_fee_level_reason_v2(f.course_id,f.amount,f.fee_period_read) reason) band
  order by f.evidence_id
$function$
