-- CF-247 s2332 AdmitNow-EnglishFromPolicy (COORD-S1 release 549; author lane S1-Build-3; S1-Build numbers, merges and deploys). Database only. Generic engine: no university, country, course, phrase or
-- score is written here.
--   A course whose own page prints no English score has no route to one, although its university's policy page gives the score and the switched-on "english" block names the course. One call, named courses only,
--   a preview unless asked to write:
--     security.admit_now_english_from_policy_v1(<course ids>, <reason>, <preview>)
--   The writer is today's (admit_now_english_v1: one receipt a row, reversible by course_english_row_withdraw_v1, both feeds read back). Only its proofs differ:
--   (1) security.english_policy_quote_proof_v1 reads one score from the signed text of a policy copy by the quote the block gives for that test. The quote names that one test, stands on the page word for word,
--       and every number in its score part is accounted for: the overall score and the four parts. Otherwise there is no score.
--   (2) security.admit_now_english_policy_proofs_v1 answers for each named course:
--       own page first: every check of the first fill is asked as it is (admit_now_english_proofs_v1); only its answer NO_ENGLISH_ON_PAGE goes on, and a page whose signed text prints a test beside a number is
--       refused (OWN_PAGE_PRINTS_A_SCORE), so a page the reader missed is never passed over;
--       the course is named by one rule of the block, by exact title or course code. A rule that takes a whole study level never admits, and a title that several active courses have needs the block's own course list;
--       the copy is one the block names: same bytes, own host, open; a newer signed copy of the same address must prove the same score;
--       held by name: a lock, a Layer 4 item, a not-offered item or hold, a score taken back before, a test without a quote or without its four parts, another test when IELTS is not proved.
--   What a block gives for a test: {"overall", "min_each" or "bands", "quote", "evidence_id"}. "quote" is a text, or a list of pieces in page order whose last piece holds the score alone and follows the piece
--   before it directly. IELTS may use the quote of its rule or level. Words for "in each band" are the reader rule english.observation_minimum_patterns, other words for a test english.test_name_words; both may
--   stand in the block's own rules. evidence_id may be left out: the copies of the block are tried in order.
--   Nothing calls this by itself.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule row or schedule. No temporary objects. Nothing is written by this file. Spend: none.
-- Replaces: security.admit_now_english_v1 (md5 2c4debd1), by exact replacements, each found once in the live definition; without the new caller it reads and writes as before
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2332-admit-now-english-from-policy-contract.spec.mjs; rolled-back database test supabase/tests/s2332_admit_now_english_from_policy.sql

do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.admit_now_english_v1(uuid[],text,boolean)', '2c4debd151f4dd7a57b3d09b586ae08e'),
      ('security.admit_now_english_proofs_v1(uuid[])', '31aa6b8d5b0da5f724bbdb37f754084c'),
      ('security.engine_english_bands_v1(jsonb)', 'f7f1bf32fdb1f9f0beaa7e84ef1d92b7'),
      ('security.english_selector_proof_v1(jsonb,text,text)', '932673bc3ffbb7d7adc2b26d7f2d6339')) v(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) is distinct from r.m then raise exception 's2332 pre-flight: % is not the live definition this change reads', r.f; end if;
  end loop;
  if to_regprocedure('security.admit_now_english_from_policy_v1(uuid[],text,boolean)') is not null then raise exception 's2332 pre-flight: the route already exists'; end if;
  perform set_config('s2332.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

-- the newest signed page text of exactly these bytes
create function security.signed_page_text_v1(p_evidence uuid, p_sha text)
 returns table(job_id uuid, txt text)
 language sql stable security definer set search_path to ''
as $function$
  select r.job_id, r.output->>'text' from pipeline.reader_job_results r
   where r.evidence_id = p_evidence and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = p_sha and coalesce(r.output->>'text', '') <> ''
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc, r.reader_version desc limit 1
$function$;

-- other words a page uses for a test: the reader rule english.test_name_words, entries "<test code>=<words>" (the block's own rules, the country's or the global row; not set: none)
create function security.english_test_name_words_v1(p_provider uuid)
 returns table(code text, words text)
 language sql stable security definer set search_path to ''
as $function$
  select split_part(x, '=', 1), btrim(regexp_replace(lower(substr(x, strpos(x, '=') + 1)), '[^[:alnum:]]+', ' ', 'g'))
    from (select security.reader_rule_v1(p_provider, 'english', 'test_name_words', '[]'::jsonb) v) r cross join lateral jsonb_array_elements_text(case when jsonb_typeof(r.v) = 'array' then r.v else '[]'::jsonb end) x
   where strpos(x, '=') > 1 and regexp_replace(substr(x, strpos(x, '=') + 1), '[^[:alnum:]]+', '', 'g') <> ''
$function$;

-- (1) one score, from the block's own quote
create function security.english_policy_quote_proof_v1(p_provider uuid, p_text text, p_quote jsonb, p_test text, p_score jsonb)
 returns jsonb
 language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2332: null-free answer {"ok", "reason", "overall", "components", "passage"}. p_score is a score as engine_english_bands_v1 gives it. The words for "in each band" are the reader rule
-- english.observation_minimum_patterns (the block's own rules, the country's or the global row); no wording about a university is written here
declare
  v_page text := lower(btrim(regexp_replace(coalesce(p_text, ''), '[[:space:]]+', ' ', 'g'))); v_p text[]; v_n integer; v_from integer; v_at integer; v_start integer; i integer; v_pass text; v_q text; v_words text; v_names text[];
  v_max integer := greatest(200, security.pipeline_num_v1('admit_now.english_quote_max_chars', 8000)::integer);
  v_parts constant text[] := string_to_array('listening reading speaking writing', ' ');  -- fixed: the four parts of every test
  k record; v_toks text[] := '{}'; v_overall numeric; v_nums integer := 0; v_wait text[]; v_last text; v_first jsonb := '{}'::jsonb; v_second jsonb := '{}'::jsonb; v_bad1 boolean := false; v_bad2 boolean := false;
  v_used boolean; v_got jsonb; v_pat text; v_min numeric[];
begin
  v_p := case jsonb_typeof(p_quote) when 'array' then array(select x from jsonb_array_elements_text(p_quote) with ordinality z(x, o) order by o)
                                    when 'string' then regexp_split_to_array(p_quote #>> '{}', '[[:space:]]*([.]{3}|…)[[:space:]]*') end;
  v_p := array(select lower(btrim(regexp_replace(x, '[[:space:]]+', ' ', 'g'))) from unnest(v_p) with ordinality z(x, o) where btrim(coalesce(x, '')) <> '' order by o);
  v_n := cardinality(v_p);
  if v_n = 0 then return jsonb_build_object('ok', false, 'reason', 'QUOTE_NOT_GIVEN'); end if;
  v_from := 1;
  for i in 1..v_n loop
    v_at := strpos(substr(v_page, v_from), v_p[i]);
    if v_at = 0 then return jsonb_build_object('ok', false, 'reason', 'QUOTE_NOT_ON_COPY', 'piece', i); end if;
    v_at := v_from + v_at - 1;
    if i = 1 then
      v_start := v_at;
      if v_n > 1 and strpos(substr(v_page, v_at + 1), v_p[1]) > 0 then return jsonb_build_object('ok', false, 'reason', 'QUOTE_PIECE_NOT_UNIQUE', 'piece', 1); end if;
    elsif i = v_n and substr(v_page, v_from, v_at - v_from) ~ '[[:alnum:]]' then  -- the score follows its own label: nothing is passed over between them
      return jsonb_build_object('ok', false, 'reason', 'QUOTE_SCORE_NOT_AFTER_LABEL', 'piece', i);
    end if;
    v_from := v_at + length(v_p[i]);
  end loop;
  v_pass := substr(v_page, v_start, v_from - v_start); v_q := v_p[v_n];
  if length(v_pass) > v_max then return jsonb_build_object('ok', false, 'reason', 'QUOTE_TOO_LONG', 'chars', length(v_pass)); end if;

  -- the one test the whole passage names: by code, by the first part of a code that no other test starts with, by name, or by the words of the reader rule english.test_name_words
  v_words := ' ' || regexp_replace(v_pass, '[^[:alnum:]]+', ' ', 'g') || ' ';
  select coalesce(array_agg(t.code order by t.code), '{}') into v_names from ref.english_tests t
   where t.status = 'active' and (strpos(v_words, ' ' || lower(replace(t.code, '_', ' ')) || ' ') > 0 or strpos(v_words, ' ' || lower(t.name) || ' ') > 0
      or (strpos(v_words, ' ' || lower(split_part(t.code, '_', 1)) || ' ') > 0 and not exists (select 1 from ref.english_tests o where o.code <> t.code and split_part(o.code, '_', 1) = split_part(t.code, '_', 1)))
      or exists (select 1 from security.english_test_name_words_v1(p_provider) y where y.code = t.code and strpos(v_words, ' ' || y.words || ' ') > 0));
  if v_names = '{}' then return jsonb_build_object('ok', false, 'reason', 'QUOTE_NAMES_NO_TEST'); end if;
  if v_names <> array[p_test] then return jsonb_build_object('ok', false, 'reason', 'QUOTE_NAMES_ANOTHER_TEST', 'tests', to_jsonb(v_names)); end if;

  -- the numbers of the score part. "S6, W5.5" counts as the part's own word only where all four letters stand with a number
  if (select count(distinct m[1]) from regexp_matches(v_q, '\m([lrsw])[ :=]*[0-9]', 'g') m) = 4 then
    v_q := regexp_replace(regexp_replace(regexp_replace(regexp_replace(v_q, '\ml[ :=]*([0-9])', 'listening \1', 'g'), '\mr[ :=]*([0-9])', 'reading \1', 'g'), '\ms[ :=]*([0-9])', 'speaking \1', 'g'), '\mw[ :=]*([0-9])', 'writing \1', 'g');
  end if;
  v_toks := array(select m[1] from regexp_matches(v_q, '(\m(?:' || array_to_string(v_parts, '|') || ')\M|(?<![[:alnum:].])[0-9]+(?:[.][0-9]+)?(?![[:alnum:]%]|[.][0-9]))', 'g') m);
  -- the first number is the overall score. After it either each number is followed by its parts ("6.0 speaking") or each part by its number ("speaking 6.0"); a number that no part takes, or a part
  -- without one, ends that way of reading
  v_wait := '{}'; v_last := null; v_used := true;
  foreach v_pat in array v_toks loop
    if v_pat = any (v_parts) then
      if v_last is null or v_first ? v_pat then v_bad1 := true; else v_first := v_first || jsonb_build_object(v_pat, v_last::numeric); v_used := true; end if;
      if v_second ? v_pat or v_pat = any (v_wait) then v_bad2 := true; else v_wait := v_wait || v_pat; end if;
    elsif v_overall is null then v_overall := v_pat::numeric; if cardinality(v_wait) > 0 then v_bad2 := true; end if;
    else
      v_nums := v_nums + 1;
      if not v_used then v_bad1 := true; end if;
      v_last := v_pat; v_used := false;
      if cardinality(v_wait) = 0 then v_bad2 := true; end if;
      v_second := v_second || coalesce((select jsonb_object_agg(w, v_pat::numeric) from unnest(v_wait) w), '{}'::jsonb); v_wait := '{}';
    end if;
  end loop;
  if v_first = '{}'::jsonb and v_second = '{}'::jsonb and cardinality(v_wait) = 0 and v_nums = 1 then
    -- no part named: "in each band", in the words of the reader rule, and no third number
    begin
      for k in select x from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'english', 'observation_minimum_patterns', '[]'::jsonb)) = 'array'
                                                            then security.reader_rule_v1(p_provider, 'english', 'observation_minimum_patterns', '[]'::jsonb) else '[]'::jsonb end) x loop
        v_min := v_min || array(select m[1]::numeric from regexp_matches(v_q, replace(k.x, '{n}', '([0-9]+(?:[.][0-9]+)?)'), 'g') m where m[1] ~ '^[0-9.]+$');
      end loop;
    exception when others then return jsonb_build_object('ok', false, 'reason', 'MINIMUM_PATTERN_INVALID');
    end;
    if (select count(distinct x) from unnest(v_min) x) = 1 and v_min[1] = v_last::numeric then v_got := (select jsonb_object_agg(w, v_min[1]) from unnest(v_parts) w); end if;
  elsif not v_bad1 and v_used and (select count(*) from jsonb_object_keys(v_first)) = 4 then v_got := v_first;
  elsif not v_bad2 and cardinality(v_wait) = 0 and (select count(*) from jsonb_object_keys(v_second)) = 4 then v_got := v_second;
  end if;
  if v_overall is null or v_got is null then return jsonb_build_object('ok', false, 'reason', 'QUOTE_SCORE_NOT_READ', 'read', to_jsonb(v_toks), 'passage', right(v_pass, 400)); end if;  -- fixed: display width
  if v_overall is distinct from (p_score->>'overall')::numeric or exists (select 1 from unnest(v_parts) w where (v_got->>w)::numeric is distinct from (p_score->'bands'->>w)::numeric) then
    return jsonb_build_object('ok', false, 'reason', 'QUOTE_DISAGREES', 'read', jsonb_build_object('overall', v_overall, 'bands', v_got), 'passage', right(v_pass, 400));
  end if;
  return jsonb_build_object('ok', true, 'reason', 'ROW_VERIFIED', 'overall', v_overall, 'components', v_got, 'passage', case when length(v_pass) <= 700 then v_pass else left(v_pass, 300) || ' … ' || right(v_pass, 400) end);  -- fixed: display width
end $function$;

-- (2) what each named course gets, or why not
create function security.admit_now_english_policy_proofs_v1(p_courses uuid[])
 returns table(course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text, detail jsonb)
 language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2332: the same columns as admit_now_english_proofs_v1, for the same writer; evidence_id, url, sha256 and job_id are those of the policy copy, detail names the rule, the level and the own page
declare
  c record; o record; r record; t record; e record; n record; w record; b jsonb; v_lvl jsonb; v_rule jsonb; v_why text; v_say jsonb; v_own uuid; v_hits integer; v_top integer; v_scope jsonb; v_q jsonb; v_a jsonb; v_a2 jsonb; v_s jsonb;
  v_reason text; v_hold text; v_names text; v_all text; v_by_title boolean; v_any integer; v_newer jsonb; v_part constant text := '^[0-9]+([.][0-9]+)?$';
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select string_agg(distinct regexp_replace(x, '([^a-z0-9 ])', '\\\1', 'g'), '|') into v_names
    from ref.english_tests z cross join lateral (values (lower(replace(z.code, '_', ' '))), (lower(split_part(z.code, '_', 1))), (lower(z.name))) y(x) where z.status = 'active';
  for c in select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null order by u loop
    course_id := c.id; test_code := null; overall := null; components := null; quote := null; job_id := null; v_why := null; v_say := null; v_rule := null;
    -- the first fill's own answer for this course: its page is the course's, open, offered, freshly read with the active block, and holds no English score
    select * into o from security.admit_now_english_proofs_v1(array[c.id]) p limit 1;
    provider_id := o.provider_id; evidence_id := o.evidence_id; url := o.url; sha256 := o.sha256; v_own := o.evidence_id;
    if o.reason is distinct from 'NO_ENGLISH_ON_PAGE' then
      reason := case when o.test_code is not null then 'OWN_PAGE_PRINTS_A_SCORE' else o.reason end; detail := jsonb_strip_nulls(jsonb_build_object('own_page', o.reason, 'more', o.detail)); return next; continue;
    end if;
    select k.course_code, k.canonical_title, l.code lv into r from catalogue.courses k left join ref.study_levels l on l.id = k.study_level_id where k.id = c.id;
    select * into w from security.signed_page_text_v1(o.evidence_id, o.sha256);
    v_all := concat_ws('|', v_names, (select string_agg(distinct y.words, '|') from security.english_test_name_words_v1(o.provider_id) y));
    v_say := to_jsonb(regexp_match(regexp_replace(coalesce(w.txt, ''), '[[:space:]]+', ' ', 'g'), '((?:\m[0-9]+[.][0-9]+\M[^0-9]{0,40})\m(?:' || v_all || ')\M|\m(?:' || v_all || ')\M[^0-9]{0,80}[0-9]+(?:[.][0-9]+)?)', 'i'));  -- fixed: a score beside a test's name
    b := security.d74_active_mapping_v1(o.provider_id, 'english')->'english';
    v_why := case
      when w.txt is null then 'PAGE_TEXT_NOT_READ'
      when not security.page_text_complete_v1(o.evidence_id, o.sha256) then 'PAGE_TEXT_NOT_COMPLETE'
      when v_say is not null then 'OWN_PAGE_PRINTS_A_SCORE'
      when exists (select 1 from pipeline.course_offering_items i where i.course_id = c.id and i.status in ('open', 'accepted'))
        or exists (select 1 from pipeline.course_offering_holds h where h.course_id = c.id and h.state = 'held') then 'NOT_OFFERED'
      when b->>'contract' is distinct from 'english_policy_v1' or jsonb_typeof(b->'rules') is distinct from 'array' or jsonb_typeof(b->'levels') is distinct from 'object' or jsonb_typeof(b->'evidence') is distinct from 'array' then 'NO_POLICY_BLOCK'
      when coalesce(b->>'provider_id', o.provider_id::text) <> o.provider_id::text then 'POLICY_BLOCK_OF_ANOTHER_UNIVERSITY'
    end;
    if v_why is null then
      -- the rule that counts for the course: of the lowest precedence, alone, and naming the course by title or code
      v_top := null; v_hits := 0; v_any := 0; v_by_title := false;
      for t in select x.value ru, coalesce((x.value->>'precedence')::integer, 2147483647) pr, m.by_code, m.by_title, case when m.by_code or m.by_title then true else m.proof end verdict
                 from jsonb_array_elements(b->'rules') x
                cross join lateral (select case when jsonb_typeof(x.value->'match') = 'object' then x.value->'match' end mo) y
                cross join lateral (select coalesce(jsonb_typeof(y.mo->'course_codes') = 'array' and y.mo->'course_codes' ? r.course_code, false) by_code,
                                           coalesce(y.mo ? 'exact_titles' and security.english_selector_proof_v1(y.mo - 'course_codes' - 'study_levels', null, r.canonical_title), false) by_title,
                                           case when jsonb_typeof(y.mo->'course_codes') = 'array' and y.mo - 'course_codes' = '{}'::jsonb then false
                                                when x.value->'match' is null and x.value->'default' = 'true'::jsonb then true
                                                else security.english_selector_proof_v1(y.mo - 'course_codes', r.lv, r.canonical_title) end proof) m
                order by 2 loop
        exit when v_top is not null and t.pr > v_top;
        continue when t.verdict is false;
        v_top := t.pr; v_any := v_any + 1;
        if t.by_code or t.by_title then v_hits := v_hits + 1; v_by_title := not t.by_code; v_rule := t.ru;
        else v_say := jsonb_build_object('rule', t.ru->>'rule_id', 'proved', t.verdict); end if;
      end loop;
      v_scope := coalesce((select jsonb_agg(x.value) from (select b->'course_scope' s union all select b->'course_scope_evidence') y cross join lateral jsonb_array_elements(case when jsonb_typeof(y.s) = 'array' then y.s else '[]'::jsonb end) x
                            where x.value->>'course_id' = c.id::text), '[]'::jsonb);
      v_why := case
        when v_any = 0 then 'NO_RULE_NAMES_THE_COURSE'
        when v_any > v_hits then 'RULE_NOT_EXACT'  -- the rule that counts takes a study level, or cannot be proved
        when v_hits > 1 then 'RULES_TIE'
        when exists (select 1 from jsonb_array_elements(v_scope) x where x.value->>'level' is distinct from v_rule->>'level' and x.value->>'level' is not null
                        or upper(coalesce(x.value->>'course_code', r.course_code)) is distinct from upper(r.course_code)) then 'COURSE_LIST_DIFFERS'
        when v_by_title and v_scope = '[]'::jsonb and (select count(*) from catalogue.courses k where k.provider_id = o.provider_id and k.lifecycle_status = 'active' and k.canonical_title = r.canonical_title) > 1 then 'TITLE_NOT_UNIQUE'
        when jsonb_typeof(b->'levels'->(v_rule->>'level')) is distinct from 'object' then 'LEVEL_NOT_IN_BLOCK'
      end;
    end if;
    if v_why is not null then reason := v_why; detail := v_say; return next; continue; end if;

    v_lvl := b->'levels'->(v_rule->>'level'); v_hold := 'IELTS_NOT_IN_LEVEL'; v_any := 0;
    for t in select z.code, v_lvl->z.code s from ref.english_tests z where z.status = 'active' and jsonb_typeof(v_lvl->z.code) = 'object' order by z.code <> 'IELTS', z.code loop
      v_any := v_any + 1; test_code := t.code; evidence_id := null; job_id := null; url := null; sha256 := null; quote := null; v_a := null; v_reason := null; v_newer := null;
      v_s := security.engine_english_bands_v1(jsonb_build_object('test', t.code, 'overall', t.s->'overall', 'min_each', t.s->'min_each', 'bands', coalesce(t.s->'bands', '{}'::jsonb)));
      overall := case when v_s->>'overall' ~ v_part then (v_s->>'overall')::numeric end; components := v_s->'bands';
      v_q := coalesce(t.s->'quote', case when t.code = 'IELTS' then coalesce(v_rule->'quote', v_lvl->'quote') end);
      if overall is null or jsonb_typeof(components) is distinct from 'object' or (select count(*) filter (where x.value ~ v_part) from jsonb_each_text(components) x) <> 4 then v_reason := 'FOUR_PARTS_NOT_GIVEN';  -- fixed: the four parts of every test
      elsif v_q is null then v_reason := 'QUOTE_NOT_GIVEN';
      elsif exists (select 1 from catalogue.course_english_requirements x join ref.english_tests z on z.id = x.english_test_id and z.code = t.code
                     where x.course_id = c.id and x.status = 'withdrawn' and x.overall_score is not distinct from overall and x.component_scores = v_s->'bands') then v_reason := 'SCORE_WITHDRAWN_BEFORE';
      end if;
      if v_reason is null then
        for e in select a.id, a.source_url, a.content_hash, a.captured_at,
                        case when a.id is null or pipeline.evidence_provider_v1(a.entity_id, a.metadata, a.id) is distinct from o.provider_id then 'POLICY_COPY_UNKNOWN'
                             when a.storage_path is null or coalesce(a.content_hash, '') !~ '^[0-9a-f]{64}$' or a.valid_to <= now() then 'POLICY_COPY_NOT_OPEN'
                             when coalesce(x.value->>'sha256', a.content_hash) <> a.content_hash then 'POLICY_COPY_OTHER_BYTES'
                             when security.provider_page_host_v1(o.provider_id, a.source_url) is distinct from 'own' then 'POLICY_COPY_NOT_OWN_HOST' end why
                   from jsonb_array_elements(b->'evidence') with ordinality x(value, ord) left join pipeline.evidence_artifacts a on a.id = case when pg_input_is_valid(x.value->>'id', 'uuid') then (x.value->>'id')::uuid end
                  where coalesce(t.s->>'evidence_id', v_lvl->>'evidence_id', x.value->>'id') = x.value->>'id' order by x.ord loop
          if e.why is null then
            select * into w from security.signed_page_text_v1(e.id, e.content_hash);
            v_a := case when w.txt is null then jsonb_build_object('ok', false, 'reason', 'POLICY_TEXT_NOT_READ') else security.english_policy_quote_proof_v1(o.provider_id, w.txt, v_q, t.code, v_s) end;
          else v_a := jsonb_build_object('ok', false, 'reason', e.why); end if;
          if (v_a->>'ok')::boolean then
            evidence_id := e.id; url := e.source_url; sha256 := e.content_hash; job_id := w.job_id; quote := v_a->>'passage'; v_reason := null;
            -- the newest signed copy of the same address, with other bytes, says the same
            select a.id, z.txt into n from pipeline.evidence_artifacts a cross join lateral security.signed_page_text_v1(a.id, a.content_hash) z
             where lower(a.source_url) = lower(e.source_url) and a.captured_at > e.captured_at and a.content_hash <> e.content_hash and a.storage_path is not null and coalesce(a.valid_to, 'infinity') > now()
               and pipeline.evidence_provider_v1(a.entity_id, a.metadata, a.id) = o.provider_id order by a.captured_at desc limit 1;
            if n.id is not null then
              v_a2 := security.english_policy_quote_proof_v1(o.provider_id, n.txt, v_q, t.code, v_s);
              v_newer := jsonb_build_object('id', n.id, 'says', v_a2->>'reason');
              if not (v_a2->>'ok')::boolean then v_reason := 'POLICY_NEWER_COPY_DIFFERS'; end if;
            end if;
            exit;
          end if;
          -- of several copies the most telling refusal is named: the quote stands on one of them and still fails
          if v_reason is null or v_reason = 'QUOTE_NOT_ON_COPY' then v_reason := v_a->>'reason'; end if;
        end loop;
        if v_a is null then v_reason := 'POLICY_COPY_UNKNOWN'; end if;
      end if;
      if t.code = 'IELTS' then v_hold := v_reason; elsif v_reason is null and v_hold is not null then v_reason := 'IELTS_NOT_PROVED'; end if;
      reason := coalesce(v_reason, 'ROW_VERIFIED');
      detail := jsonb_strip_nulls(jsonb_build_object('rule', v_rule->>'rule_id', 'level', v_rule->>'level', 'own_page', v_own, 'newer_copy', v_newer, 'ielts', case when reason = 'IELTS_NOT_PROVED' then v_hold end,
                                                     'answer', case when reason <> 'ROW_VERIFIED' then v_a - 'ok' end));
      return next;
    end loop;
    if v_any = 0 then test_code := null; overall := null; components := null; quote := null; reason := 'LEVEL_WITHOUT_TESTS'; detail := jsonb_build_object('level', v_rule->>'level'); return next; end if;
  end loop;
end $function$;

-- (3) today's writer takes its proofs from (2) when the new route calls it; for every other caller nothing changes
do $edit$
declare
  d text := pg_get_functiondef('security.admit_now_english_v1(uuid[],text,boolean)'::regprocedure); r record;
begin
  for r in select * from (values
    (1, $a$v_seen jsonb; v_key text; v_list jsonb;
begin$a$, $b$v_seen jsonb; v_key text; v_list jsonb;
  v_policy boolean := coalesce(current_setting('cf.admit_now_english_from', true), '') = 'policy';  -- CF-247 s2332: set by admit_now_english_from_policy_v1 for its own call only
begin$b$),
    (2, $a$for p in select * from security.admit_now_english_proofs_v1(array[v_course]) loop$a$,
        $b$for p in select * from security.admit_now_english_proofs_v1(array[v_course]) where not v_policy union all select * from security.admit_now_english_policy_proofs_v1(array[v_course]) where v_policy loop$b$),
    (3, $a$security.pipeline_num_v1('structured_intake.confidence_verified', 0.9), 'd74:' || p.evidence_id, 'active', now(),$a$,
        $b$security.pipeline_num_v1('structured_intake.confidence_verified', 0.9), case when v_policy then 'policy:' else 'd74:' end || p.evidence_id, 'active', now(),$b$),
    (4, $a$'Admit now, from the course''s own page (s2294)') returning to_jsonb(x) into v_row;$a$,
        $b$case when v_policy then 'Admit now, from the university''s English policy (s2332)' else 'Admit now, from the course''s own page (s2294)' end) returning to_jsonb(x) into v_row;$b$),
    (5, $a$source_requirement_key = 'd74:' || p.evidence_id, status = 'active', last_verified_at = now(), valid_to = null,$a$,
        $b$source_requirement_key = case when v_policy then 'policy:' else 'd74:' end || p.evidence_id, status = 'active', last_verified_at = now(), valid_to = null,$b$),
    (6, $a$|| ' | filled again by Admit now, from the course''s own page (s2294) ' ||$a$,
        $b$|| case when v_policy then ' | filled again by Admit now, from the university''s English policy (s2332) ' else ' | filled again by Admit now, from the course''s own page (s2294) ' end ||$b$),
    (7, $a$'decision', 'COORD-S1 release 476 section 2 (Admit-EnglishNamedCourses)'), auth.uid())$a$,
        $b$'decision', case when v_policy then 'COORD-S1 release 549 (AdmitNow-EnglishFromPolicy)' else 'COORD-S1 release 476 section 2 (Admit-EnglishNamedCourses)' end)
                  || case when v_policy then jsonb_build_object('from', 'english_policy', 'policy', p.detail) else '{}'::jsonb end, auth.uid())$b$)) v(o, a, b) order by o loop
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2332: place % of admit_now_english_v1 is not found exactly once', r.o; end if;
    d := replace(d, r.a, r.b);
  end loop;
  execute d;
end $edit$;

create function security.admit_now_english_from_policy_v1(p_courses uuid[], p_reason text, p_preview boolean default true)
 returns jsonb
 language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2332: English scores for named courses whose own page prints none, from the policy copy that the switched-on English block names. The writer, its limit, receipts and read-back are admit_now_english_v1's
declare v_before text := coalesce(current_setting('cf.admit_now_english_from', true), ''); v_out jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  perform set_config('cf.admit_now_english_from', 'policy', true);
  v_out := security.admit_now_english_v1(p_courses, p_reason, p_preview);
  perform set_config('cf.admit_now_english_from', v_before, true);
  return v_out || jsonb_build_object('route', 'security.admit_now_english_from_policy_v1');
end $function$;
comment on function security.admit_now_english_from_policy_v1(uuid[], text, boolean) is 'CF-247 s2332: named courses whose own page prints no English score get it from the policy copy the switched-on English block names, matched by the block''s exact rule and proved by a quote for each test. A preview unless asked to write.';

revoke all on function security.signed_page_text_v1(uuid, text), security.english_test_name_words_v1(uuid), security.english_policy_quote_proof_v1(uuid, text, jsonb, text, jsonb), security.admit_now_english_policy_proofs_v1(uuid[]), security.admit_now_english_from_policy_v1(uuid[], text, boolean) from public, anon, authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.signed_page_text_v1', 'L2 read', 'Admission', 'The newest signed page text of exactly the given bytes', 'active', '{}'::text[], 's2332', 'COORD-S1 release 549'),
  ('function', 'security.english_test_name_words_v1', 'L2 read', 'Admission', 'Other words a page uses for an English test, from the reader rule english.test_name_words', 'active', '{}'::text[], 's2332', 'COORD-S1 release 549'),
  ('function', 'security.english_policy_quote_proof_v1', 'L4 admit', 'Admission', 'One English score proved by the block''s own quote on a policy copy', 'active', '{}'::text[], 's2332', 'COORD-S1 release 549'),
  ('function', 'security.admit_now_english_policy_proofs_v1', 'L4 admit', 'Admission', 'Named courses: the English score of the policy, or the reason why not', 'active', '{}'::text[], 's2332', 'COORD-S1 release 549'),
  ('function', 'security.admit_now_english_from_policy_v1', 'L4 admit', 'Admission', 'Named courses: English from the policy copy the switched-on block names', 'active', '{}'::text[], 's2332', 'COORD-S1 release 549')
on conflict do nothing;

do $post$
declare v text;
begin
  foreach v in array string_to_array('security.signed_page_text_v1(uuid,text) security.english_test_name_words_v1(uuid) security.english_policy_quote_proof_v1(uuid,text,jsonb,text,jsonb) security.admit_now_english_policy_proofs_v1(uuid[]) security.admit_now_english_from_policy_v1(uuid[],text,boolean)', ' ') loop
    if has_function_privilege('anon', v, 'execute') or has_function_privilege('authenticated', v, 'execute') then raise exception 's2332 read-back: % is open to a caller without the service role', v; end if;
  end loop;
  if (select (length(p.prosrc) - length(replace(p.prosrc, 'v_policy', ''))) / length('v_policy') from pg_proc p where p.oid = 'security.admit_now_english_v1(uuid[],text,boolean)'::regprocedure) <> 9 then
    raise exception 's2332 read-back: the writer does not hold the new way in'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2332.cron') then raise exception 's2332 read-back: the active jobs changed'; end if;
end $post$;
