CREATE OR REPLACE FUNCTION security.d74_year_source_evidence_v2(p_provider uuid, p_job uuid, p_field text, p_year integer, p_evidence uuid, p_quote text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1801 (R5): which source proved a written row's year, from the row's own evidence (address and stored page text); PR-A A4: with the reader job
  select security.d74_year_source_v2(p_provider, p_job, p_year, security.reader_rule_v1(p_provider, p_field, 'year_sources', null), p_quote, e.source_url,
           (select t.output->>'text' from pipeline.reader_job_item_results t where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash
               and t.route = 'page_text_v1' and t.status = 'ok' order by t.recorded_at desc limit 1))
    from pipeline.evidence_artifacts e where e.id = p_evidence
$function$
