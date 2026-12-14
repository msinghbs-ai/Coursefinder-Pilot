CREATE OR REPLACE FUNCTION security.d74_english_test_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1844 (S1ENG-057 E1 part two): the D74 proof of each test english.tests names besides IELTS; the same checks as the IELTS proof
  -- (security.d74_english_proofs_v2), the test's score range, bands as printed, on_filled per test
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'english', 'year_sources', null) year_sources,
      security.reader_rule_v1(p_provider, 'english', 'on_filled', null) #>> '{}' on_filled,
      security.reader_rule_v1(p_provider, 'english', 'band_detail', null) #>> '{}' band_detail,
      security.reader_rule_v1(p_provider, 'english', 'quote_len', null) quote_len,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'exclude_patterns', null), 'words') exclude_rx,
      coalesce(security.reader_rule_v1(p_provider, 'english', 'sources', null), '[]'::jsonb) sources,
      array(select case upper(x) when 'TOEFL' then 'TOEFL_IBT' else upper(x) end from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'english', 'tests', null)) = 'array'
                                                                then security.reader_rule_v1(p_provider, 'english', 'tests', null) else '[]'::jsonb end) x) tests,
      security.reader_rule_v1(p_provider, 'english', 'pte_range', null) pte_range,
      security.reader_rule_v1(p_provider, 'english', 'toefl_ibt_range', null) toefl_range,
      security.reader_rule_v1(p_provider, 'english', 'toefl_ibt_band_range', null) toefl_band_range,
      security.reader_rule_v1(p_provider, 'english', 'oet_range', null) oet_range
  ), tests(code, n) as (
    values ('PTE', 2), ('TOEFL_IBT', 3), ('OET', 4)  -- fixed: the tests this reader knows and their row numbers on a page (IELTS is row 1)
  ), pages as materialized (
    select p.* from security.d74_course_pages_v1(p_provider, p_job) p
     where exists (select from cfg where cardinality(array(select unnest(cfg.tests) intersect select unnest(array['PTE', 'TOEFL_IBT', 'OET']))) > 0)
  ), blocks as (
    select p.*, t.code, t.n, security.english_test_named_block_v1(p.printed, t.code) block
      from pages p cross join tests t cross join cfg
     where t.code = any (cfg.tests)
  ), b as (
    select x.*, (x.block->>'overall')::numeric ov,
      case when x.block->>'complete' = 'true' then jsonb_build_object('listening', (x.block->>'listening')::numeric, 'reading', (x.block->>'reading')::numeric,
        'writing', (x.block->>'writing')::numeric, 'speaking', (x.block->>'speaking')::numeric) end comps,
      case x.code when 'PTE' then cfg.pte_range when 'TOEFL_IBT' then cfg.toefl_range end overall_range,
      case x.code when 'PTE' then cfg.pte_range when 'TOEFL_IBT' then cfg.toefl_band_range when 'OET' then cfg.oet_range end band_range
      from blocks x cross join cfg where x.block is not null
  )
  select e.evidence_id, e.n::bigint, e.course_id, e.code, e.ov, e.comps, e.block->>'quote', e.content_hash,
    case
      when e.storage_path is null or e.content_hash is null or e.evidence_sha256 is distinct from e.content_hash then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider, e.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when e.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when e.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when not coalesce(cfg.year_sources ? 'not_required', false)  -- s1846
        and security.d74_year_source_v1(p_provider, p_year, cfg.year_sources, e.block->>'quote', e.source_url, e.printed) is null then 'REPORTING_YEAR_PAGE_UNPROVED'
      when not (cfg.sources ? 'course_page') or coalesce(cfg.band_detail, '') not in ('lowest_only', 'per_band') then 'ENGLISH_SOURCE_NOT_ALLOWED'
      when e.block->>'complete' is distinct from 'true' then 'TEST_BLOCK_INCOMPLETE'
      when cfg.quote_len is null or length(coalesce(e.block->>'quote', '')) not between (cfg.quote_len->>0)::numeric and (cfg.quote_len->>1)::numeric
        then 'TEST_QUOTE_OUTSIDE_NATIVE_RANGE'
      when e.printed is null or not coalesce(security.gdam_printed_v1(e.printed, e.block->>'quote'), false) then 'QUOTE_NOT_ON_PAGE'
      when coalesce((e.block->>'quote') ~* cfg.exclude_rx, false) then 'TEST_PATHWAY_OR_NON_ACADEMIC'
      when e.band_range is null
        or exists (select from jsonb_each_text(e.comps) c(k, v) where c.v::numeric not between (e.band_range->>0)::numeric and (e.band_range->>1)::numeric)
        or (e.code <> 'OET' and (e.overall_range is null or e.ov is null or e.ov not between (e.overall_range->>0)::numeric and (e.overall_range->>1)::numeric))
        then 'TEST_SCORE_OUT_OF_RANGE'
      when cfg.band_detail = 'lowest_only' and (select count(distinct c.v::numeric) from jsonb_each_text(e.comps) c(k, v)) > 1 then 'TEST_BANDS_DIFFER'
      when security.d74_english_on_filled_test_v1(cfg.on_filled, e.course_id, e.code, e.ov, e.comps) is not null
        then security.d74_english_on_filled_test_v1(cfg.on_filled, e.course_id, e.code, e.ov, e.comps)
      else 'ROW_VERIFIED'
    end
  from b e cross join cfg
  order by e.evidence_id, e.n
$function$
