CREATE OR REPLACE FUNCTION security.d74_proof_snapshot_v1(p_provider uuid, p_year integer, p_year_context jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- PR J: the rules the container's page checks read (d74-proof.ts), exactly as D74's SQL checks read them, with their sha-256; and the provider's printed
-- CRICOS register (D74's printed_code identity: any registration of an active course). The register is not part of rules_sha (identity is re-checked live).
declare r jsonb; regs jsonb; yc jsonb;
begin
  if p_provider is null or p_year is null then return null; end if;
  yc := case when jsonb_typeof(p_year_context) = 'array' then p_year_context else security.d74_active_mapping_v1(p_provider, 'fees') -> 'year_context' end;
  r := jsonb_build_object(
    'v', 1, 'year', p_year,
    'page_heading_chars', greatest(1, security.pipeline_num_v1('reader.page_heading_chars', 300)::int),
    'calendar_editions', coalesce((select jsonb_agg(distinct d.edition_year order by d.edition_year) from pipeline.calendar_qualify_decisions d
                                    where d.provider_id = p_provider and d.verdict = 'approved' and d.withdrawn_at is null and d.edition_year is not null), '[]'::jsonb),
    'year_context', case when jsonb_typeof(yc) = 'array' then yc else '[]'::jsonb end,
    'domestic_view_patterns', coalesce(security.reader_rule_v1(p_provider, 'all', 'domestic_view_patterns', null), '[]'::jsonb),
    'fees', jsonb_build_object(
      'allowed_periods', coalesce(security.reader_rule_v1(p_provider, 'fees', 'allowed_periods', null), '[]'::jsonb),
      'basis_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'basis_patterns', null), 'words'),
      'aud_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'aud_markers', null), 'alternation'),
      'foreign_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'foreign_currency_codes', null), 'literal_words'),
      'year_sources', coalesce(security.reader_rule_v1(p_provider, 'fees', 'year_sources', null), '[]'::jsonb),
      'year_disclaimer_patterns', coalesce(security.reader_rule_v1(p_provider, 'fees', 'year_disclaimer_patterns', null), '[]'::jsonb),
      'amount_forms', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'amount_forms', null)) = 'array'
                           then security.reader_rule_v1(p_provider, 'fees', 'amount_forms', null) else '[]'::jsonb end,
      'period_patterns', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null)) = 'array'
                              then security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null) else '[]'::jsonb end),
    'english', jsonb_build_object(
      'year_sources', coalesce(security.reader_rule_v1(p_provider, 'english', 'year_sources', null), '[]'::jsonb),
      'tests_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'tests', null), 'literal_words'),
      'band_detail', security.reader_rule_v1(p_provider, 'english', 'band_detail', null) #>> '{}',
      'quote_len', security.reader_rule_v1(p_provider, 'english', 'quote_len', null),
      'overall_range', security.reader_rule_v1(p_provider, 'english', 'overall_range', null),
      'exclude_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'exclude_patterns', null), 'words'),
      'non_academic_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'non_academic_patterns', null), 'words'),
      'overall_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'overall_patterns', null), 'alternation'),
      'minimum_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'minimum_patterns', null), 'alternation'),
      'sources', coalesce(security.reader_rule_v1(p_provider, 'english', 'sources', null), '[]'::jsonb)),
    -- PR J part 2: the intake (and closing date) and duration rules, and the active intakes mapping's calendar block (security.d74_calendar_intakes_v1)
    'intakes', jsonb_build_object(
      'date_formats', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null)) = 'array'
                           then security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null) else '[]'::jsonb end,
      'year_sources', coalesce(security.reader_rule_v1(p_provider, 'intakes', 'year_sources', null), '[]'::jsonb),
      'calendar', security.d74_active_mapping_v1(p_provider, 'intakes') -> 'calendar'),
    'duration', jsonb_build_object(
      'patterns', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'duration_patterns', null)) = 'array'
                       then security.reader_rule_v1(p_provider, 'all', 'duration_patterns', null) else '[]'::jsonb end,
      'unit_words', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'duration_unit_words', null)) = 'array'
                         then security.reader_rule_v1(p_provider, 'all', 'duration_unit_words', null) else '[]'::jsonb end),
    -- security.ielts_named_block_v1 reads the global rows (provider null)
    'ielts_block', jsonb_build_object(
      'groups', case when jsonb_typeof(security.reader_rule_v1(null, 'english', 'ielts_band_group_patterns', null)) = 'array'
                     then security.reader_rule_v1(null, 'english', 'ielts_band_group_patterns', null) else '[]'::jsonb end,
      'conn', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'band_list_connectors', null), 'alternation'),
      'skip_rx', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'ielts_label_skip_patterns', null), 'alternation'),
      'end_rx', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'ielts_block_end_names', null), 'words'),
      -- CF-247 universal English reader: a score printed before the name
      'lead', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'score_lead_patterns', null), 'alternation'),
      'owner_rx', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'score_lead_owner_patterns', null), 'alternation')));
  r := r || jsonb_build_object('rules_sha', encode(sha256(convert_to(r::text, 'UTF8')), 'hex'));
  select coalesce(jsonb_object_agg(z.code, z.ids), '{}'::jsonb) into regs from (
    select upper(btrim(cr.registration_code)) code, jsonb_agg(distinct c.id order by c.id) ids
      from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active'
     where lower(cr.scheme) = 'cricos' and nullif(btrim(cr.registration_code), '') is not null
     group by 1) z;
  return r || jsonb_build_object('registrations', regs);
end $function$
