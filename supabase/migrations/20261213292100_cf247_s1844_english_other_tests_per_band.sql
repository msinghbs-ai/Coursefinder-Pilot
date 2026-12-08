-- CF-247 s1844 (S1-Build, 8 Dec 2026; S1ENG-20261208-057 E1 part two, approved under COORD-20261208-465): PTE, TOEFL iBT and OET minimums,
--   per band, beside IELTS. No reader read them: D74 proved and wrote IELTS only.
--   1. security.english_test_named_block_v1(text, test): a deterministic named-block reader for PTE, TOEFL_IBT and OET, beside
--      security.ielts_named_block_v1. A band takes a value only from words naming it, or from a rule stated for every band. OET has no
--      overall score, so its four bands alone make it complete. Read on live text: VU nursing (PTE 63: L58 R59 W60 S76; TOEFL 91: L22 R22
--      W23 S24; OET L/W 350, R/S 360) and UNE annex 00221 (TOEFL 91: L22 R22 W26 S24; PTE 65: L58 R59 S76 W69).
--   2. Reader rules for each test's score range: english.pte_range [10, 90], english.toefl_ibt_range [0, 120] (total),
--      english.toefl_ibt_band_range [0, 30], english.oet_range [0, 500].
--   3. security.d74_english_test_proofs_v1: the D74 proof of each test that english.tests names (besides IELTS), row 2 (PTE),
--      3 (TOEFL_IBT) or 4 (OET) of the page. It applies the same checks as the IELTS proof, plus the score range. Under band_detail
--      lowest_only, bands that differ are held (TEST_BANDS_DIFFER), as for IELTS (s1843). on_filled is decided per test
--      (security.d74_english_on_filled_test_v1). A course with no row for that test gets one; that adds a row and overwrites nothing.
--   4. security.d74_english_test_batch_v1 writes them. It inserts the course's row for that test, or updates its one row
--      (unique course and test) in place, with a pilot_write_v1 receipt and, for an update, the old values in pipeline.field_supersessions.
--      Gates: bound and read evidence, manual locks, a pending Layer 4 English item, a Layer 4 block. The bands gate
--      (security.gate_english_bands_tg) still applies; a row it holds is not counted as written.
--   5. security.d74_english_batch_v1 (prosrc md5 1c9d6b9f29f17d5d5dca575edf69e50c) runs (4) when no IELTS row is pending, in the
--      same D74 tick.
--   6. Component register: security.d74_english_on_filled_v1 marked retiring (s1843's insert met the existing row).
--   Nothing changes until a provider's english.tests names PTE, TOEFL_IBT or OET (the global value is ["IELTS"]).
-- Replaces: security.d74_english_batch_v1 as live on 8 Dec 2026 (it now also runs the other tests when no IELTS row is pending).
-- Retires: security.d74_english_on_filled_v1 (register fix for s1843; no caller left).
-- G1: no job (the existing D74 tick). G2: the score ranges are reader rules. G3: no consumer object; catalogue.course_english_requirements
--   keeps its shape. Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $pre$ begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure) <> '1c9d6b9f29f17d5d5dca575edf69e50c' then
    raise exception 's1844 pre-check: security.d74_english_batch_v1 is not the body this change was written for';
  end if;
end $pre$;

-- 1. the reader
create or replace function security.english_test_named_block_v1(p_text text, p_test text)
 returns jsonb
 language plpgsql
 immutable
 set search_path to ''
as $function$
-- s1844 (S1ENG-20261208-057 E1 part two): the first complete named PTE, TOEFL iBT or OET score block of a page, read deterministically from its
-- own words, beside security.ielts_named_block_v1. Answers {test, overall, listening, reading, writing, speaking, quote, complete: true};
-- {complete: false, overall, named, quote} when the block names its bands only in part; null when the page has no score for the test.
-- A band takes a value only from words naming it, or from a rule the block states for every band; no default is ever copied. OET has no
-- overall score, so its four bands alone make it complete.
declare
  lab text := case upper(p_test) when 'PTE' then '(?:\mPTE\M|\mPearson Test of English\M)(?:\s+Academic)?'
                                 when 'TOEFL_IBT' then '\mTOEFL(?:\s*[-]?\s*iBT\M|\s+Internet[- ]based(?:\s+Test)?)?'
                                 when 'OET' then '(?:\mOET\M|\mOccupational English Test\M)' end;
  nxt constant text := '\m(IELTS|TOEFL|PTE|Pearson|Cambridge|C1 Advanced|CAE|Duolingo|OET|Occupational English)\M';
  n constant text := '([0-9]{1,3}(?:[.][05])?)(?![0-9]|[.][0-9])';
  comp constant text := '(listening|reading|writing|speaking)';
  t text := coalesce(p_text, ''); start int := 1; pos int; len int; win text; m text[]; vals jsonb; overall numeric; uniform numeric;
  c text; k text; partial jsonb; cut int;
begin
  if lab is null then return null; end if;
  loop
    pos := regexp_instr(t, lab, start, 1, 0, 'i');
    exit when pos = 0;
    len := regexp_instr(t, lab, start, 1, 1, 'i') - pos;
    start := pos + len;
    win := substr(t, pos, 500);  -- fixed: the words that follow the label (one block)
    if substr(win, len + 1) ~* '^\s+(?:preparation|course|centre|test centre|Essentials|Core|Home)\M' then continue; end if;
    -- the block ends at the next test, the end of its line, or a semicolon
    cut := regexp_instr(substr(win, len + 1), nxt, 1, 1, 0, 'i');
    if cut > 0 then win := left(win, len + cut - 1); end if;
    if strpos(win, chr(10)) > 0 then win := left(win, strpos(win, chr(10)) - 1); end if;
    if strpos(win, ';') > 0 then win := left(win, strpos(win, ';') - 1); end if;
    win := btrim(win);
    overall := null; uniform := null; vals := '{}'::jsonb;
    m := regexp_match(win, '(?:overall|total)(?:\s+(?:band|score))?(?:\s+score)?(?:\s+(?:of|is))?\s*:?\s*' || n, 'i');
    if m is null then m := regexp_match(win, n || '\s*(?:[(]\s*)?(?:overall|total)', 'i'); end if;
    if m is null then
      m := regexp_match(substr(win, len + 1), '^\s*(?:[(]?Academic[)]?)?\s*[:-]?\s*(?:(?:a\s+)?minimum(?:\s+score)?(?:\s+of)?\s*)?' || n || '(?!\s+(?:for|in)\s)', 'i');
    end if;
    if m is not null then overall := m[1]::numeric; end if;
    -- a value named for listed bands ("350 in the listening and writing components")
    for m in select regexp_matches(win, n || '\s+(?:in|for)\s+(?:the\s+|each\s+of\s+(?:the\s+)?)?((?:listening|reading|writing|speaking)(?:(?:\s*,\s*(?:and\s+)?|\s+and\s+)(?:listening|reading|writing|speaking))+)', 'gi') loop
      for c in select lower(x[1]) from regexp_matches(m[2], comp, 'gi') x loop vals := vals || jsonb_build_object(c, m[1]::numeric); end loop;
    end loop;
    -- "58 for listening", "6.5 in the writing", "Listening 22", "reading: 59"
    for m in select regexp_matches(win, n || '\s+(?:for|in)\s+(?:the\s+)?' || comp, 'gi') loop
      if not vals ? lower(m[2]) then vals := vals || jsonb_build_object(lower(m[2]), m[1]::numeric); end if;
    end loop;
    for m in select regexp_matches(win, '\m' || comp || '(?:\s+(?:band|score|section|component))?\s*(?:[:=-]|of|at\s+least|minimum)?\s*' || n, 'gi') loop
      if not vals ? lower(m[1]) then vals := vals || jsonb_build_object(lower(m[1]), m[2]::numeric); end if;
    end loop;
    -- a rule stated for every band
    m := regexp_match(win, '(?:no\s+(?:individual\s+)?(?:band|section|component|skill|sub-?score|score|communicative\s+skill)s?(?:\s+score)?\s+(?:less|lower|below)(?:\s+than)?|(?:each|all|every)\s+(?:of\s+the\s+)?(?:bands?|sections?|components?|skills?|sub-?scores?|communicative\s+skills?)(?:\s+(?:score|of|at|minimum|at\s+least))*\s*:?)\s*' || n, 'i');
    if m is null then
      m := regexp_match(win, n || '\s+in\s+(?:each|all|every)(?:\s+(?:four|4))?\s+(?:bands?|sections?|components?|skills?|sub-?scores?|communicative\s+skills?)(?!\s+of)', 'i');
    end if;
    if m is not null then uniform := m[1]::numeric; end if;
    if uniform is not null then
      foreach k in array array['listening', 'reading', 'writing', 'speaking'] loop
        if not vals ? k then vals := vals || jsonb_build_object(k, uniform); end if;
      end loop;
    end if;
    if (select count(*) from jsonb_object_keys(vals)) = 4 and (overall is not null or upper(p_test) = 'OET') then
      return jsonb_build_object('test', upper(p_test), 'complete', true, 'overall', overall, 'quote', win) || vals;
    elsif partial is null and (overall is not null or vals <> '{}'::jsonb) then
      partial := jsonb_build_object('test', upper(p_test), 'complete', false, 'overall', overall, 'quote', win, 'named', vals);
    end if;
  end loop;
  return partial;
end $function$;
comment on function security.english_test_named_block_v1(text, text) is
  'CF-247 s1844 (S1ENG-057 E1 part two): the first complete named PTE, TOEFL_IBT or OET score block of a page, read from its own words: {test, overall, listening, reading, writing, speaking, quote, complete}.';
revoke all on function security.english_test_named_block_v1(text, text) from public, anon, authenticated, service_role;

-- 2. the score ranges are reader rules
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('english', 'pte_range', 'PTE score range', 'Lowest and highest PTE Academic score (overall and each band) a page may state; outside it the row is held TEST_SCORE_OUT_OF_RANGE.',
   'number_pair', null, 2, 'score', 'security.d74_english_test_proofs_v1', true, 41, 'CF-247 s1844'),
  ('english', 'toefl_ibt_range', 'TOEFL iBT total score range', 'Lowest and highest TOEFL iBT total score a page may state.',
   'number_pair', null, 2, 'score', 'security.d74_english_test_proofs_v1', true, 42, 'CF-247 s1844'),
  ('english', 'toefl_ibt_band_range', 'TOEFL iBT section score range', 'Lowest and highest TOEFL iBT section score (listening, reading, writing, speaking) a page may state.',
   'number_pair', null, 2, 'score', 'security.d74_english_test_proofs_v1', true, 43, 'CF-247 s1844'),
  ('english', 'oet_range', 'OET score range', 'Lowest and highest OET sub-test score a page may state.',
   'number_pair', null, 2, 'score', 'security.d74_english_test_proofs_v1', true, 44, 'CF-247 s1844')
on conflict (field, rule_key) do nothing;
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'english', v.k, v.val, 's1844 seed: the published scale of the test', null
  from (values ('pte_range', '[10, 90]'::jsonb), ('toefl_ibt_range', '[0, 120]'::jsonb), ('toefl_ibt_band_range', '[0, 30]'::jsonb), ('oet_range', '[0, 500]'::jsonb)) v(k, val)
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'english' and r.rule_key = v.k and r.state = 'active');
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
select 'reader_rules', k.field || '.' || k.rule_key, k.label, k.help, 'list', r.value, null, null, k.unit, k.sort, 'CF-247 s1844 seed', 'English', k.used_by
  from pipeline.reader_rule_keys k
  join pipeline.reader_rules r on r.scope = 'global' and r.field = k.field and r.rule_key = k.rule_key and r.state = 'active'
 where k.field = 'english' and k.rule_key in ('pte_range', 'toefl_ibt_range', 'toefl_ibt_band_range', 'oet_range')
on conflict (toolset_key, key) do nothing;
do $k$ begin
  if (select count(*) from pipeline.reader_rules where scope = 'global' and field = 'english' and state = 'active'
        and rule_key in ('pte_range', 'toefl_ibt_range', 'toefl_ibt_band_range', 'oet_range')) <> 4 then
    raise exception 's1844: the four score range rules are not seeded';
  end if;
end $k$;

-- 3a. on_filled per test
create or replace function security.d74_english_on_filled_test_v1(p_mode text, p_course uuid, p_test text, p_overall numeric, p_components jsonb)
 returns text
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- s1844: null when the course holds no active row for this test (a row for the test is added, nothing is overwritten); else
  -- FIELD_ALREADY_FILLED, or ROW_SUPERSEDES when on_filled is supersede_if_differs and the live row differs in its overall or bands
  select case
    when not exists (select from catalogue.course_english_requirements r join ref.english_tests t on t.id = r.english_test_id
                      where r.course_id = p_course and r.status = 'active' and t.code = p_test) then null
    when coalesce(p_mode, 'hold') <> 'supersede_if_differs' then 'FIELD_ALREADY_FILLED'
    when exists (select from catalogue.course_english_requirements r join ref.english_tests t on t.id = r.english_test_id
                  where r.course_id = p_course and r.status = 'active' and t.code = p_test
                    and r.overall_score is not distinct from p_overall and r.component_scores = p_components) then 'FIELD_ALREADY_FILLED'
    else 'ROW_SUPERSEDES'
  end
$function$;
comment on function security.d74_english_on_filled_test_v1(text, uuid, text, numeric, jsonb) is
  'CF-247 s1844: the English on_filled decision for one test (PTE, TOEFL_IBT, OET): null when the course has no active row for it, else FIELD_ALREADY_FILLED or ROW_SUPERSEDES.';
revoke all on function security.d74_english_on_filled_test_v1(text, uuid, text, numeric, jsonb) from public, anon, authenticated, service_role;

-- 3b. the proofs
create or replace function security.d74_english_test_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text)
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- s1844 (S1ENG-057 E1 part two): the D74 proof of each test english.tests names besides IELTS; the same checks as the IELTS proof
  -- (security.d74_english_proofs_v2), the test's score range, bands as printed, on_filled per test
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'english', 'year_sources', null) year_sources,
      security.reader_rule_v1(p_provider, 'english', 'on_filled', null) #>> '{}' on_filled,
      security.reader_rule_v1(p_provider, 'english', 'band_detail', null) #>> '{}' band_detail,
      security.reader_rule_v1(p_provider, 'english', 'quote_len', null) quote_len,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'exclude_patterns', null), 'words') exclude_rx,
      coalesce(security.reader_rule_v1(p_provider, 'english', 'sources', null), '[]'::jsonb) sources,
      array(select upper(x) from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'english', 'tests', null)) = 'array'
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
      when security.d74_year_source_v1(p_provider, p_year, cfg.year_sources, e.block->>'quote', e.source_url, e.printed) is null then 'REPORTING_YEAR_PAGE_UNPROVED'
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
comment on function security.d74_english_test_proofs_v1(uuid, uuid, integer) is
  'CF-247 s1844 (S1ENG-057 E1 part two): the D74 proofs of a fields job''s PTE, TOEFL_IBT and OET blocks (rows 2 to 4 of a page), for the tests the provider''s english.tests names; bands as printed.';
revoke all on function security.d74_english_test_proofs_v1(uuid, uuid, integer) from public, anon, authenticated, service_role;

-- 4. the writer for the other tests
create or replace function security.d74_english_test_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
-- s1844 (S1ENG-057 E1 part two): writes the PTE, TOEFL_IBT and OET rows security.d74_english_test_proofs_v1 proved: the course's row for that
-- test is inserted, or its one row (unique course and test) updated in place; each write has a pilot_write_v1 receipt, an update keeps the
-- old values in pipeline.field_supersessions. Called by security.d74_english_batch_v1 when no IELTS row is pending (same lock, same tick).
declare
  batch uuid; item record; selected jsonb; admitted uuid[] := '{}'; row_id uuid; source uuid; test_id uuid; event_id bigint;
  disposition text; before jsonb; v_write text; v_status text;
begin
  with pending as (
    select p.* from security.d74_english_test_proofs_v1(p_provider, p_job, p_year) p
     where security.d74_official_link_recheck_ready_v1(p_provider, p_job, p_year, 'english', p.evidence_id, p.row_number) or not exists (
       select from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
        where (b.provider_id, b.job_id, b.field, b.reporting_year) = (p_provider, p_job, 'english', p_year)
          and (d.evidence_id, d.row_number) = (p.evidence_id, p.row_number))
  ), resolved as (
    select p.course_id, p.test_code, (array_agg(p.evidence_id order by p.evidence_id))[1] chosen,
           count(distinct (p.overall, p.components)) readings
      from pending p where p.reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES') group by p.course_id, p.test_code
  ), picked as (
    select p.evidence_id, p.row_number, p.course_id, p.test_code, p.overall, p.quote, p.sha256, p.components,
      case when r.readings > 1 then 'CONFLICTING_VERIFIED_TEST'
        when p.reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and r.chosen <> p.evidence_id then 'DUPLICATE_VERIFIED_TEST'
        else p.reason end reason
      from pending p left join resolved r on (r.course_id, r.test_code) = (p.course_id, p.test_code) and p.reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES')
     order by p.evidence_id, p.row_number
     limit greatest(0, least(coalesce(p_limit, 0), security.pipeline_num_v1('d74.field_rows_per_batch', 40)::integer))
  )
  select jsonb_agg(to_jsonb(p) order by p.evidence_id, p.row_number) into selected from picked p;
  if selected is null then return jsonb_build_object('state', 'done', 'written', 0, 'reason', 'NO_STRUCTURED_IELTS_ROWS'); end if;
  insert into pipeline.d74_field_batches (provider_id, job_id, field, reporting_year, state)
    values (p_provider, p_job, 'english', p_year, 'running') returning id into batch;
  for item in select * from jsonb_to_recordset(selected) p(evidence_id uuid, row_number bigint, course_id uuid, test_code text,
      overall numeric, quote text, sha256 text, components jsonb, reason text)
  loop
    disposition := item.reason; event_id := null; row_id := null; before := null; v_write := null;
    if disposition in ('ROW_VERIFIED', 'ROW_SUPERSEDES') then
      begin
        select t.id into strict test_id from ref.english_tests t where t.code = item.test_code;
        select to_jsonb(r) into before from catalogue.course_english_requirements r where r.course_id = item.course_id and r.english_test_id = test_id;
        if not exists (select from pipeline.coverage_course_pages p join pipeline.evidence_artifacts e on e.id = p.evidence_id and e.source_url = p.url
                        where p.course_id = item.course_id and p.provider_id = p_provider and p.status = 'bound' and p.read_status = 'read'
                          and p.evidence_id = item.evidence_id) then
          disposition := 'ELR_NATIVE_EVIDENCE_UNBOUND';
        elsif exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = item.course_id
                        and l.field in ('english', 'english_requirements', 'course_english', 'all')) then
          disposition := 'MANUAL_LOCK';
        elsif exists (select from pipeline.layer4_review_items i where i.entity_id = item.course_id and i.field_code = 'course_english' and i.status = 'pending') then
          disposition := 'ENGLISH_WAITING_IN_LAYER4';
        elsif security.layer4_entity_or_parent_blocked('course', item.course_id, 'operational') then
          disposition := 'COURSE_HELD_BY_LAYER4';
        elsif before is not null and before->>'status' = 'active'
              and (before->>'overall_score')::numeric is not distinct from item.overall and before->'component_scores' = item.components then
          disposition := 'FIELD_ALREADY_FILLED';
        elsif before is not null and before->>'status' = 'active' and disposition <> 'ROW_SUPERSEDES' then
          disposition := 'FIELD_ALREADY_FILLED';
        else
          source := security.coverage_sweep_source(p_provider);
          if source is null then
            disposition := 'NATIVE_SOURCE_MISSING';
          elsif before is null then
            v_write := 'insert';
            insert into catalogue.course_english_requirements (course_id, english_test_id, overall_score, component_scores, source_id, evidence_id,
                confidence, source_requirement_key, status, last_verified_at, notes)
              values (item.course_id, test_id, item.overall, item.components, source, item.evidence_id,
                security.pipeline_num_v1('structured_intake.confidence_verified', 0.9), 'd74:' || item.evidence_id, 'active', now(),
                'D74 ' || item.test_code || ' per band (s1844)')
              returning id, status into row_id, v_status;
          else
            v_write := 'supersede';
            update catalogue.course_english_requirements r set overall_score = item.overall, component_scores = item.components, evidence_id = item.evidence_id,
                source_id = source, source_requirement_key = 'd74:' || item.evidence_id, status = 'active',
                confidence = security.pipeline_num_v1('structured_intake.confidence_verified', 0.9), last_verified_at = now(),
                notes = left(coalesce(r.notes, '') || ' | updated in place by D74 (s1844) ' || to_char(now(), 'YYYY-MM-DD'), 1000)
              where r.id = (before->>'id')::uuid and r.status is not distinct from before->>'status'
                and r.overall_score is not distinct from (before->>'overall_score')::numeric and r.component_scores is not distinct from before->'component_scores'
              returning r.id, r.status into row_id, v_status;
            if row_id is null then raise exception 's1844: the % row was not updated (lock, gate or change)', item.test_code; end if;
            insert into pipeline.field_supersessions (field, provider_id, course_id, batch_id, superseded_row_ids, new_row_id, mode, before, after_evidence_id, quote)
              values ('english', p_provider, item.course_id, batch, array[row_id], row_id, 'in_place', before, item.evidence_id, item.quote);
          end if;
          if v_write is not null and v_status = 'active' then
            insert into pipeline.admin_control_events (area, action, target, detail)
              select 'english', 'pilot_write_v1', row_id::text, jsonb_build_object('contract', 'pilot_write_v1', 'by', 'D74',
                'method', 'row_verified', 'table', 'catalogue.course_english_requirements', 'row_id', row_id,
                'provider_id', p_provider, 'course_id', item.course_id, 'source_id', source,
                'batch', batch, 'reader_job_id', p_job, 'write', v_write, 'quote', item.quote, 'before', before,
                'after', jsonb_build_object('course_id', item.course_id, 'english_test_id', test_id,
                  'overall_score', item.overall, 'component_scores', item.components, 'status', 'active',
                  'source_id', source, 'evidence_id', item.evidence_id),
                'evidence', jsonb_build_object('id', e.id, 'sha256', item.sha256, 'url', e.source_url, 'storage_path', e.storage_path))
                from pipeline.evidence_artifacts e where e.id = item.evidence_id and e.content_hash = item.sha256
              returning id into strict event_id;
            admitted := array_append(admitted, item.course_id);
            disposition := 'ADMITTED';
          elsif v_write is not null then
            disposition := 'ENGLISH_BANDS_GATE_HELD';  -- the bands gate kept the row from going live
          end if;
        end if;
      exception when others then
        event_id := null; row_id := null;
        disposition := 'TEST_WRITE_ROLLED_BACK';
      end;
    end if;
    insert into pipeline.d74_row_dispositions (batch_id, evidence_id, row_number, course_id, quote, sha256, reason, receipt_id, proof_ok, proposed_value)
    values (batch, item.evidence_id, item.row_number, item.course_id, item.quote, item.sha256, disposition, event_id,
      item.reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES', 'FIELD_ALREADY_FILLED'),
      jsonb_build_object('test_code', item.test_code, 'overall_score', item.overall, 'component_scores', item.components));
  end loop;
  if cardinality(admitted) > 0 then
    update pipeline.d74_field_batches b set publication = security.gdam_publish_v1(admitted, 'courses', 'english') where b.id = batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $function$;
comment on function security.d74_english_test_batch_v1(uuid, uuid, integer, integer) is
  'CF-247 s1844 (S1ENG-057 E1 part two): D74 writer of proven PTE, TOEFL_IBT and OET rows, bands as printed, with pilot_write_v1 receipts; run by security.d74_english_batch_v1 when no IELTS row is pending.';
revoke all on function security.d74_english_test_batch_v1(uuid, uuid, integer, integer) from public, anon, authenticated, service_role;

-- 5. the IELTS batch runs the other tests when it has nothing pending
do $b$
declare
  v_def text := pg_get_functiondef('security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure);
  v_a text := $a$  if selected is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_IELTS_ROWS'); end if;$a$;
  v_b text := $a$  -- s1844: with no IELTS row pending, the page's other tests (PTE, TOEFL_IBT, OET) the provider's english.tests names
  if selected is null then return security.d74_english_test_batch_v1(p_provider,p_job,p_year,p_limit); end if;$a$;
begin
  if (length(v_def) - length(replace(v_def, v_a, ''))) / length(v_a) <> 1 then raise exception 's1844: the batch anchor is not found exactly once'; end if;
  execute replace(v_def, v_a, v_b);
end $b$;

-- 6. register
insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'security.english_test_named_block_v1', 'Layer 2', 'English', 'Named PTE, TOEFL_IBT and OET score block of a page, read from its own words', 'active', 's1844', 'S1ENG-20261208-057 E1'),
  ('function', 'security.d74_english_test_proofs_v1', 'Layer 2', 'English', 'D74 proofs of PTE, TOEFL_IBT and OET rows, bands as printed', 'active', 's1844', 'S1ENG-20261208-057 E1'),
  ('function', 'security.d74_english_on_filled_test_v1', 'Layer 2', 'English', 'English on_filled decision for one test', 'active', 's1844', 'S1ENG-20261208-057 E1'),
  ('function', 'security.d74_english_test_batch_v1', 'L4 admit', 'English', 'D74 writer of PTE, TOEFL_IBT and OET rows with pilot_write_v1 receipts', 'active', 's1844', 'S1ENG-20261208-057 E1'),
  ('setting', 'reader_rules.english.pte_range', 'L4 admit', 'English', 'Reader rule: PTE score range', 'active', 's1844', 'S1ENG-20261208-057 E1'),
  ('setting', 'reader_rules.english.toefl_ibt_range', 'L4 admit', 'English', 'Reader rule: TOEFL iBT total score range', 'active', 's1844', 'S1ENG-20261208-057 E1'),
  ('setting', 'reader_rules.english.toefl_ibt_band_range', 'L4 admit', 'English', 'Reader rule: TOEFL iBT section score range', 'active', 's1844', 'S1ENG-20261208-057 E1'),
  ('setting', 'reader_rules.english.oet_range', 'L4 admit', 'English', 'Reader rule: OET score range', 'active', 's1844', 'S1ENG-20261208-057 E1')
on conflict do nothing;
update pipeline.component_register
   set status = 'retiring', replaced_by = 'security.d74_english_on_filled_v2', retire_after = current_date + 14,  -- fixed: hygiene.retire_after_days default
       note = coalesce(note || ' | ', '') || 's1843: replaced by security.d74_english_on_filled_v2; no caller left (register fixed in s1844)'
 where kind = 'function' and name = 'security.d74_english_on_filled_v1' and status <> 'retiring';

-- read back
do $rb$
declare v jsonb;
begin
  v := security.english_test_named_block_v1('PTE Academic with a minimum overall score of 63 and the following minimum score in each section of the test: 58 for listening, 59 for reading, 60 for writing and 76 for the speaking component;', 'PTE');
  if v is null or (v->>'overall')::numeric <> 63 or (v->>'speaking')::numeric <> 76 or (v->>'writing')::numeric <> 60 or v->>'complete' <> 'true' then
    raise exception 's1844 read-back: the PTE block was not read band by band: %', v;
  end if;
  v := security.english_test_named_block_v1('TOEFL iBT: 91, with Listening 22, Reading 22, Writing 26, Speaking 24.', 'TOEFL_IBT');
  if v is null or (v->>'overall')::numeric <> 91 or (v->>'writing')::numeric <> 26 or (v->>'speaking')::numeric <> 24 then
    raise exception 's1844 read-back: the TOEFL block was not read band by band: %', v;
  end if;
  v := security.english_test_named_block_v1('OET with a minimum score of 350 in the listening and writing components and a minimum score of 360 in the speaking and reading components;', 'OET');
  if v is null or (v->>'reading')::numeric <> 360 or (v->>'writing')::numeric <> 350 or v->>'complete' <> 'true' then
    raise exception 's1844 read-back: the OET block was not read band by band: %', v;
  end if;
  if security.english_test_named_block_v1('Prepare with our PTE preparation course.', 'PTE') is not null then
    raise exception 's1844 read-back: a preparation course was read as a requirement';
  end if;
  if position('d74_english_test_batch_v1' in pg_get_functiondef('security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) = 0 then
    raise exception 's1844 read-back: the IELTS batch does not run the other tests';
  end if;
  if (select status from pipeline.component_register where kind = 'function' and name = 'security.d74_english_on_filled_v1') is distinct from 'retiring' then
    raise exception 's1844 read-back: security.d74_english_on_filled_v1 is not retiring';
  end if;
end $rb$;
