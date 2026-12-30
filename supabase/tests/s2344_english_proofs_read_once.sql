-- Guards: CF-247 s2344 EnglishProofs-ReadPageOnce (COORD-S1 release 586 section 3): today's definitions and the new ones side by side on live reading jobs of several universities:
-- the same rows, value for value, and never slower in all. Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
CREATE OR REPLACE FUNCTION security.t2344_old_d74_english_proofs_v2(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text, components jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1752 (ENG-110, COORD-324): the complete named block of the retained page text is preferred (its numbers come from the words naming them);
  -- the fields_v1 reading is kept only when complete (overall and lowest band); a cut or partly labelled block is held IELTS_BLOCK_INCOMPLETE
  -- s1801 (Platform Admin 8 Dec 2026 06:36; E1-E5): every vocabulary and range is a reader rule; the proof checks themselves stay fixed
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'english', 'year_sources', null) year_sources,
      security.reader_rule_v1(p_provider, 'english', 'on_filled', null) #>> '{}' on_filled,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'tests', null), 'literal_words') tests_rx,
      security.reader_rule_v1(p_provider, 'english', 'band_detail', null) #>> '{}' band_detail,
      security.reader_rule_v1(p_provider, 'english', 'quote_len', null) quote_len,
      security.reader_rule_v1(p_provider, 'english', 'overall_range', null) overall_range,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'exclude_patterns', null), 'words') exclude_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'non_academic_patterns', null), 'words') non_academic_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'overall_patterns', null), 'alternation') overall_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'minimum_patterns', null), 'alternation') minimum_rx,
      coalesce(security.reader_rule_v1(p_provider, 'english', 'sources', null), '[]'::jsonb) sources
  ), pages as (
    select p.*,security.ielts_named_block_v2(p.printed, (select security.ielts_block_rules_v2(p_provider))  /* CF-247 s2139: the university's own scope */) block from security.d74_course_pages_v1(p_provider,p_job) p  -- CF-247 PR L: the block rules read once per call
  ), readings as (
    select p.*,
      case when p.block->>'complete'='true' then 'block'
           when jsonb_typeof(p.output->'ielts')='object' and p.output#>>'{ielts,overall}' ~ '^[0-9]([.][05])?$'
            and p.output#>>'{ielts,lowest_band}' ~ '^[0-9]([.][05])?$'
            and not exists (select 1 from jsonb_each_text(case when jsonb_typeof(p.output#>'{ielts,bands}') = 'object' then p.output#>'{ielts,bands}' else '{}'::jsonb end) bx(k, v)
                             where bx.v !~ '^[0-9]+([.][0-9]+)?$' or bx.v::numeric <> (p.output#>>'{ielts,lowest_band}')::numeric) then 'reader'  -- s1964: mixed bands are never one lowest band
           when p.block is not null or jsonb_typeof(p.output->'ielts')='object' then 'incomplete' end source
    from pages p
  ), chosen as (
    select r.*,
      case r.source when 'block' then r.block->>'quote' when 'reader' then r.output#>>'{ielts,quote}' else coalesce(r.block->>'quote',r.output#>>'{ielts,quote}') end quote,
      case r.source when 'block' then (r.block->>'overall')::numeric
        when 'reader' then (r.output#>>'{ielts,overall}')::numeric end overall,
      case r.source when 'block' then (r.block->>'lowest')::numeric
        when 'reader' then (r.output#>>'{ielts,lowest_band}')::numeric end minimum_band,
      -- s1843 (S1ENG-057 E1): the bands as the named block prints them; a reading proved by an every-band rule has that one value for all four
      case r.source when 'block' then jsonb_build_object('listening',(r.block->>'listening')::numeric,'reading',(r.block->>'reading')::numeric,
          'writing',(r.block->>'writing')::numeric,'speaking',(r.block->>'speaking')::numeric)
        when 'reader' then jsonb_build_object('listening',(r.output#>>'{ielts,lowest_band}')::numeric,'reading',(r.output#>>'{ielts,lowest_band}')::numeric,
          'writing',(r.output#>>'{ielts,lowest_band}')::numeric,'speaking',(r.output#>>'{ielts,lowest_band}')::numeric) end components
    from readings r where r.source is not null
  ), patterns as (
    select r.*,replace(trim_scale(overall)::text,'.','[.]')
      ||case when trunc(overall)=overall then '([.]0)?' else '' end overall_number,
      replace(trim_scale(minimum_band)::text,'.','[.]')
      ||case when trunc(minimum_band)=minimum_band then '([.]0)?' else '' end minimum_number
    from chosen r
  )
  select e.evidence_id,1::bigint,e.course_id,e.overall,e.minimum_band,e.quote,e.content_hash,
    case
      when e.storage_path is null or e.content_hash is null or e.evidence_sha256 is distinct from e.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider,e.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when e.bound is distinct from true then coalesce(case when e.course_id is null then security.d74_inactive_course_reason_v1(p_provider, e.evidence_id, security.read_register_code_v1(p_provider, e.output)) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when e.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when not coalesce(cfg.year_sources ? 'not_required', false)  -- s1846: English carries no edition year when the provider says so
        and security.d74_year_source_v1(p_provider,p_year,cfg.year_sources,e.quote,e.source_url,e.printed) is null then 'REPORTING_YEAR_PAGE_UNPROVED'
      when not (cfg.sources ? 'course_page') or coalesce(cfg.band_detail,'') not in ('lowest_only','per_band') then 'ENGLISH_SOURCE_NOT_ALLOWED'
      when e.source='incomplete' then 'IELTS_BLOCK_INCOMPLETE'
      when cfg.quote_len is null or length(coalesce(e.quote,'')) not between (cfg.quote_len->>0)::numeric and (cfg.quote_len->>1)::numeric
        then 'IELTS_QUOTE_OUTSIDE_NATIVE_RANGE'
      when e.printed is null or not coalesce(security.gdam_printed_v1(e.printed,e.quote),false) then 'QUOTE_NOT_ON_PAGE'
      when coalesce(e.quote ~* cfg.exclude_rx,false) then 'IELTS_PATHWAY_OR_NON_ACADEMIC'
      when cfg.overall_range is null or e.overall is null or e.overall not between (cfg.overall_range->>0)::numeric and (cfg.overall_range->>1)::numeric
        or e.minimum_band is null or e.minimum_band not between (cfg.overall_range->>0)::numeric and e.overall then 'IELTS_BAND_OUT_OF_RANGE'
      when e.source='reader' and not coalesce(e.quote ~* cfg.tests_rx and not coalesce(e.quote ~* cfg.non_academic_rx,false) and
        e.quote ~* replace(cfg.overall_rx,'{n}',e.overall_number),false)
        then 'IELTS_OVERALL_UNPROVED'
      when e.source='reader' and not coalesce(e.quote ~* replace(cfg.minimum_rx,'{n}',e.minimum_number),false) then 'IELTS_COMPONENT_MINIMUM_UNPROVED'
      -- s1843: lowest_only never collapses bands that differ; per_band writes them as printed
      when cfg.band_detail='lowest_only' and (select count(distinct x.v::numeric) from jsonb_each_text(e.components) x(k,v))>1 then 'IELTS_BANDS_DIFFER'
      -- s1805 (COORD-20261208-426 item 6): supersede_if_differs supersedes a live IELTS row that differs
      when security.d74_english_on_filled_v2(cfg.on_filled,e.course_id,e.overall,e.components) is not null
        then security.d74_english_on_filled_v2(cfg.on_filled,e.course_id,e.overall,e.components)
      else 'ROW_VERIFIED'
    end,
    e.components
  from patterns e cross join cfg order by e.evidence_id
$function$;
CREATE OR REPLACE FUNCTION security.t2344_old_d74_english_test_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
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
    select p.*, t.code, t.n, security.english_test_named_block_v2(p.printed, t.code, p_provider)  /* CF-247 s2139 */ block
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
      when e.bound is distinct from true then coalesce(case when e.course_id is null then security.d74_inactive_course_reason_v1(p_provider, e.evidence_id, security.read_register_code_v1(p_provider, e.output)) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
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
$function$;
do $t$
declare
  v_t1 timestamptz; v_year int := security.d74_reporting_year_v1(); r record; k text; o text; n text; c int; t timestamptz; v_old numeric := 0; v_new numeric := 0; v_jobs int := 0; v_rows int := 0; v_full int := 0; v_u int; v_us uuid[] := '{}';
begin
  for r in select z.* from (select distinct on (j.provider_id) j.* from (
              select c2.provider_id, q.job_id, count(distinct q.evidence_id) pages, max(m.created_at) made from pipeline.reader_job_item_results q join pipeline.reader_job_manifests m on m.job_id = q.job_id
                join pipeline.coverage_course_pages g on g.evidence_id = q.evidence_id and g.status = 'bound' join catalogue.courses c2 on c2.id = g.course_id
                join catalogue.providers p2 on p2.id = c2.provider_id join ref.provider_types t2 on t2.id = p2.provider_type_id and t2.code = any (security.pipeline_list_v1('d74.proof_provider_types', '[]'::jsonb))
               where q.status = 'ok' and m.created_at > now() - interval '3 days' group by 1, 2) j where j.pages between 2 and 3 order by j.provider_id, j.made desc) z
            order by md5(z.provider_id::text) limit 60 loop
    v_t1 := coalesce(v_t1, clock_timestamp()); exit when clock_timestamp() > v_t1 + interval '55 seconds';
    continue when (select count(*) from security.d74_course_pages_v1(r.provider_id, r.job_id)) not between 1 and 40;
    foreach k in array string_to_array('d74_english_proofs_v2 d74_english_test_proofs_v1', ' ') loop
      t := clock_timestamp();
      execute format('select md5(coalesce(jsonb_agg(to_jsonb(x) order by to_jsonb(x)::text), ''[]'')::text) from security.t2344_old_%s($1, $2, $3) x', k) into o using r.provider_id, r.job_id, v_year;
      v_old := v_old + extract(epoch from clock_timestamp() - t); t := clock_timestamp();
      execute format('select md5(coalesce(jsonb_agg(to_jsonb(x) order by to_jsonb(x)::text), ''[]'')::text), count(*) from security.%s($1, $2, $3) x', k) into n, c using r.provider_id, r.job_id, v_year;
      v_new := v_new + extract(epoch from clock_timestamp() - t);
      if o is distinct from n then raise exception 's2344: % differs for job % of %', k, r.job_id, r.provider_id; end if;
      v_rows := v_rows + c; if c > 0 then v_full := v_full + 1; end if;
    end loop;
    v_jobs := v_jobs + 1; v_us := v_us || r.provider_id;
  end loop;
  if v_full < 4 then raise exception 's2344 setup: only % of % jobs gave rows', v_full, v_jobs; end if;
  if v_new > v_old then raise exception 's2344: slower, % s against % s', round(v_new, 1), round(v_old, 1); end if;
  raise exception 'CF-DBTEST-PASSED s2344: % jobs of % universities, both checks, % rows, the same rows from both; % s before, % s now', v_jobs, (select count(distinct u) from unnest(v_us) u), v_rows, round(v_old, 1), round(v_new, 1);
end $t$;
