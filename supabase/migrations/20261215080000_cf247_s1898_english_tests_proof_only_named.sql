-- CF-247 s1898 "Skip needless English proofs": other English tests are proved only on pages that name one.
-- APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 18:40 AEDT in the COORD-S1 chat (RULE 0.1), answering "which changes do
-- you approve?": "Skip needless English proofs" (prove other English tests only on pages that name one). Lane S1-Build-Admission. Generic engine
-- work: no university, course, address, pattern, amount, date or period wording is written here (RULE 0.5, 0.7); every pattern is a reader rule row.
--
-- Measured (24 h to 11 Dec 2026 18:41 AEDT): 91,286 proofs of kind english_tests (PTE, TOEFL iBT, OET) gave 106 rows. Every English page was proved
-- twice (security.d74_proof_kinds_v1: english -> {english, english_tests}), whether or not it names any test besides IELTS.
--
-- 1. security.d74_other_test_mention_rx_v1(provider): one case-insensitive alternation of the provider's (else the country's, else the global)
--    English mention patterns of every test other than IELTS: every reader rule key of field english named mention_patterns_<test>, except IELTS's
--    own (today mention_patterns_pte, _toefl_ibt, _oet, _cambridge and _celpip). Read through security.reader_rule_v1, so a provider row replaces
--    the global row. A test added later as a mention_patterns_ key is included with no code change.
-- 2. security.d74_proof_kind_pages_v1: for kind english_tests, only the pages whose stored page text (the page_text_v1 reading of that copy, as
--    security.d74_course_pages_v1 reads it) matches that expression. An IELTS-only page gets one English proof (kind english); a page naming PTE
--    gets both. With no mention patterns at all, every page is proved as before (nothing is silently skipped). Kind english, fees and intakes are
--    unchanged. The English test batch reads the stored proofs of those pages only, as it does today for container-proved pages.
-- 3. Self-test (rolled back): with the live global patterns, an IELTS-only sentence does not match and a sentence naming PTE does.
-- Expected effect: about 90,000 fewer proofs a day; English test rows unchanged (a page that names no other test has no other-test block to prove).
-- G1: no job. G2: no value in code (the patterns are reader rule rows; the field and the IELTS key are structural, marked fixed). G3: no consumer
-- object. Nothing dropped or deleted. Guard: the live body is md5-checked first (read 11 Dec 2026 18:58 AEDT) and each edit is found exactly once.
-- live md5 before: security.d74_proof_kind_pages_v1 bbaff76ae15cc220d2d83c2b83dbcce7.
-- Replaces: security.d74_proof_kind_pages_v1 (English test pages only); in place
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

create or replace function security.d74_other_test_mention_rx_v1(p_provider uuid)
returns text language sql stable security definer set search_path = '' as $fn$
  -- fixed: the field and the IELTS mention key are structural (IELTS is proved by kind english); the patterns are reader rule rows
  select security.reader_rule_regex_v1(coalesce(jsonb_agg(to_jsonb(t.x) order by k.rule_key, t.o), '[]'::jsonb), 'alternation')
    from pipeline.reader_rule_keys k
    cross join lateral (select security.reader_rule_v1(p_provider, 'english', k.rule_key, null) v) r
    cross join lateral jsonb_array_elements_text(case when jsonb_typeof(r.v) = 'array' then r.v else '[]'::jsonb end) with ordinality t(x, o)
   where k.field = 'english' and k.rule_key like 'mention\_patterns\_%' and k.rule_key <> 'mention_patterns_ielts'
$fn$;
comment on function security.d74_other_test_mention_rx_v1(uuid) is 'CF-247 s1898: one alternation of the provider''s (else global) English mention patterns of every test other than IELTS (reader rules mention_patterns_<test>); null when none is set.';
revoke all on function security.d74_other_test_mention_rx_v1(uuid) from public;

do $do$
declare
  v_def text; v_n int; pr jsonb;
  pairs jsonb := jsonb_build_array(
    jsonb_build_array($a$    select case when p_kind = 'english_tests' then '{}'::uuid[] else security.d74_container_pages_v1(p_provider, p_job, p_kind, p_year) end cp)$a$,
                      $b$    select case when p_kind = 'english_tests' then '{}'::uuid[] else security.d74_container_pages_v1(p_provider, p_job, p_kind, p_year) end cp),
  -- CF-247 s1898: the provider's mention patterns of the tests other than IELTS, read once per call (English tests only)
  m as materialized (select case when p_kind = 'english_tests' then security.d74_other_test_mention_rx_v1(p_provider) end rx)$b$),
    jsonb_build_array($a$from security.d74_proof_pages_v1(p_job) pg cross join c where$a$,
                      $b$from security.d74_proof_pages_v1(p_job) pg cross join c cross join m where$b$),
    jsonb_build_array($a$    and not security.d74_page_value_held_v1(p_provider, p_job, p_kind, p_year, pg.evidence_id, pg.sha)  -- no re-proof of held values (11 Dec 2026 08:04)$a$,
                      $b$    and not security.d74_page_value_held_v1(p_provider, p_job, p_kind, p_year, pg.evidence_id, pg.sha)  -- no re-proof of held values (11 Dec 2026 08:04)
    -- CF-247 s1898: other English tests only on pages whose stored text names one (no patterns set: every page, as before)
    and (p_kind <> 'english_tests' or m.rx is null
         or exists (select from pipeline.reader_job_results t
                     where t.evidence_id = pg.evidence_id and t.evidence_sha256 = pg.sha and t.route = 'page_text_v1' and t.status = 'ok'
                       and (t.output->>'text') ~* m.rx))$b$));
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_proof_kind_pages_v1(uuid,uuid,text,integer)'::regprocedure) <> 'bbaff76ae15cc220d2d83c2b83dbcce7' then
    raise exception 's1898: security.d74_proof_kind_pages_v1 is not the expected live body';
  end if;
  v_def := pg_get_functiondef('security.d74_proof_kind_pages_v1(uuid,uuid,text,integer)'::regprocedure);
  for pr in select * from jsonb_array_elements(pairs) loop
    v_n := (length(v_def) - length(replace(v_def, pr->>0, ''))) / length(pr->>0);
    if v_n <> 1 then raise exception 's1898: an edit of security.d74_proof_kind_pages_v1 is not found exactly once (% time(s))', v_n; end if;
    v_def := replace(v_def, pr->>0, pr->>1);
  end loop;
  execute v_def;
  if position('CF-247 s1898' in (select prosrc from pg_proc where oid = 'security.d74_proof_kind_pages_v1(uuid,uuid,text,integer)'::regprocedure)) = 0 then
    raise exception 's1898: security.d74_proof_kind_pages_v1 did not take the edit';
  end if;
end
$do$;

-- 3. self-test with the live global patterns (read only; nothing to roll back)
do $t$
declare v_rx text := security.d74_other_test_mention_rx_v1(null);
begin
  if v_rx is not null then
    if 'Minimum IELTS Academic overall 6.5 with no band below 6.0' ~* v_rx then
      raise exception 's1898 self-test: an IELTS-only sentence matched the other-test mention patterns';
    end if;
    if not ('IELTS Academic 6.5 overall, or PTE Academic 58 overall' ~* v_rx) then
      raise exception 's1898 self-test: a sentence naming PTE did not match the other-test mention patterns';
    end if;
  end if;
end
$t$;
