CREATE OR REPLACE FUNCTION security.d74_english_proofs_v2(p_provider uuid, p_job uuid, p_year integer)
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
    select p.*,security.ielts_named_block_v2(p.printed, (select security.ielts_block_rules_v1())) block from security.d74_course_pages_v1(p_provider,p_job) p  -- CF-247 PR L: the block rules read once per call
  ), readings as (
    select p.*,
      case when p.block->>'complete'='true' then 'block'
           when jsonb_typeof(p.output->'ielts')='object' and p.output#>>'{ielts,overall}' ~ '^[0-9]([.][05])?$'
            and p.output#>>'{ielts,lowest_band}' ~ '^[0-9]([.][05])?$' then 'reader'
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
      when e.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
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
$function$
