CREATE OR REPLACE FUNCTION security.d74_proof_kind_pages_v1(p_provider uuid, p_job uuid, p_kind text, p_year integer)
 RETURNS TABLE(evidence_id uuid, sha text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with c as materialized (
    select case when p_kind = 'english_tests' then '{}'::uuid[] else security.d74_container_pages_v1(p_provider, p_job, p_kind, p_year) end cp),
  -- CF-247 s1898: the provider's mention patterns of the tests other than IELTS, read once per call (English tests only)
  m as materialized (select case when p_kind = 'english_tests' then security.d74_other_test_mention_rx_v1(p_provider) end rx)
  select pg.evidence_id, pg.sha from security.d74_proof_pages_v1(p_job) pg cross join c cross join m where not (pg.evidence_id = any (c.cp))
    and not security.d74_page_value_held_v1(p_provider, p_job, p_kind, p_year, pg.evidence_id, pg.sha)  -- no re-proof of held values (11 Dec 2026 08:04)
    -- CF-247 s1898: other English tests only on pages whose stored text names one (no patterns set: every page, as before)
    and (p_kind <> 'english_tests' or m.rx is null
         or exists (select from pipeline.reader_job_results t
                     where t.evidence_id = pg.evidence_id and t.evidence_sha256 = pg.sha and t.route = 'page_text_v1' and t.status = 'ok'
                       and (t.output->>'text') ~* m.rx))
$function$
