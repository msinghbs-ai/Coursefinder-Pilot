-- CF-247 s1846 (S1-Build, 8 Dec 2026; S1ENG-20261208-057 E2, approved under COORD-20261208-465): an English year source that says no edition
--   is needed. English requirements carry no edition year, and the year is proven on 0 of 166 VU, 0 of 100 UNE and 0 of 20 USyd pages, so
--   every English proof stopped at REPORTING_YEAR_PAGE_UNPROVED.
--   1. english.year_sources accepts "not_required" beside quote, url_path, page_heading and calendar_edition. The fees and intakes year
--      sources are unchanged: the choice is in the English key's allowed list only, and security.d74_year_source_v1 (shared with fees)
--      is not changed.
--   2. security.d74_english_proofs_v2 (IELTS) and security.d74_english_test_proofs_v1 (PTE, TOEFL_IBT, OET) skip the year check when the
--      provider's english.year_sources names "not_required". Every other check stays.
--   3. english.tests accepts "TOEFL" as well as "TOEFL_IBT" for the TOEFL iBT reader (as S1-English-Entry wrote the VU line).
--   Nothing changes until a provider's english.year_sources names "not_required" (the global value is ["url_path"]).
-- Replaces: security.d74_english_proofs_v2 and security.d74_english_test_proofs_v1 as live on 8 Dec 2026 (the year check).
-- Retires: nothing.
-- G1: no job. G2: the choice is a reader rule value. G3: no consumer object. Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $pre$ begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_english_proofs_v2(uuid,uuid,integer)'::regprocedure) <> 'ca2c21e6174fa8316b9d394cdf7f90e4' then
    raise exception 's1846 pre-check: security.d74_english_proofs_v2 is not the body this change was written for';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_english_test_proofs_v1(uuid,uuid,integer)'::regprocedure) <> '717328c20fccfe9ee5bc30bd1b666e74' then
    raise exception 's1846 pre-check: security.d74_english_test_proofs_v1 is not the body this change was written for';
  end if;
end $pre$;

-- 1. the choice, English only
update pipeline.reader_rule_keys
   set allowed = '["quote", "url_path", "page_heading", "calendar_edition", "not_required"]'::jsonb,
       help = coalesce(help, '') || ' not_required (English only, s1846): an English requirement carries no edition year, so the year is not checked; every other check stays.'
 where field = 'english' and rule_key = 'year_sources' and not (allowed ? 'not_required');
do $k$ begin
  if not exists (select from pipeline.reader_rule_keys where field = 'english' and rule_key = 'year_sources' and allowed ? 'not_required') then
    raise exception 's1846: english.year_sources does not accept not_required';
  end if;
  if exists (select from pipeline.reader_rule_keys where field <> 'english' and rule_key = 'year_sources' and allowed ? 'not_required') then
    raise exception 's1846: not_required must stay English only';
  end if;
end $k$;

-- 2 and 3. the proofs
do $e$
declare
  v_def text; e record;
begin
  v_def := pg_get_functiondef('security.d74_english_proofs_v2(uuid,uuid,integer)'::regprocedure);
  for e in select * from (values
    (1, $a$      when security.d74_year_source_v1(p_provider,p_year,cfg.year_sources,e.quote,e.source_url,e.printed) is null then 'REPORTING_YEAR_PAGE_UNPROVED'$a$,
        $a$      when not coalesce(cfg.year_sources ? 'not_required', false)  -- s1846: English carries no edition year when the provider says so
        and security.d74_year_source_v1(p_provider,p_year,cfg.year_sources,e.quote,e.source_url,e.printed) is null then 'REPORTING_YEAR_PAGE_UNPROVED'$a$)
  ) x(n, a, b) loop
    if (length(v_def) - length(replace(v_def, e.a, ''))) / length(e.a) <> 1 then raise exception 's1846: IELTS anchor % not found exactly once', e.n; end if;
    v_def := replace(v_def, e.a, e.b);
  end loop;
  execute v_def;

  v_def := pg_get_functiondef('security.d74_english_test_proofs_v1(uuid,uuid,integer)'::regprocedure);
  for e in select * from (values
    (1, $a$      when security.d74_year_source_v1(p_provider, p_year, cfg.year_sources, e.block->>'quote', e.source_url, e.printed) is null then 'REPORTING_YEAR_PAGE_UNPROVED'$a$,
        $a$      when not coalesce(cfg.year_sources ? 'not_required', false)  -- s1846
        and security.d74_year_source_v1(p_provider, p_year, cfg.year_sources, e.block->>'quote', e.source_url, e.printed) is null then 'REPORTING_YEAR_PAGE_UNPROVED'$a$),
    (2, $a$      array(select upper(x) from jsonb_array_elements_text($a$,
        $a$      array(select case upper(x) when 'TOEFL' then 'TOEFL_IBT' else upper(x) end from jsonb_array_elements_text($a$)  -- s1846: "TOEFL" names the TOEFL iBT reader
  ) x(n, a, b) loop
    if (length(v_def) - length(replace(v_def, e.a, ''))) / length(e.a) <> 1 then raise exception 's1846: test anchor % not found exactly once', e.n; end if;
    v_def := replace(v_def, e.a, e.b);
  end loop;
  execute v_def;
end $e$;

-- read back
do $rb$ begin
  if position($a$cfg.year_sources ? 'not_required'$a$ in pg_get_functiondef('security.d74_english_proofs_v2(uuid,uuid,integer)'::regprocedure)) = 0
     or position($a$cfg.year_sources ? 'not_required'$a$ in pg_get_functiondef('security.d74_english_test_proofs_v1(uuid,uuid,integer)'::regprocedure)) = 0 then
    raise exception 's1846 read-back: a proof does not honour not_required';
  end if;
  if position('not_required' in pg_get_functiondef('security.d74_year_source_v1(uuid,integer,jsonb,text,text,text)'::regprocedure)) > 0 then
    raise exception 's1846 read-back: the shared year source must not change';
  end if;
end $rb$;
