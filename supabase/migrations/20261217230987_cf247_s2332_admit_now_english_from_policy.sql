-- CF-247 s2332 AdmitNow-EnglishFromPolicy (COORD-S1 releases 549 and 556 sections 3 and 4; author lane S1-Build-3; S1-Build numbers, merges and deploys). Database and one reader container operation. Generic
-- engine: no university, country, course, phrase or score is written here.
--   A course whose own page prints no English score has no route to one, although its university's policy page gives the score and the switched-on "english" block names the course. And a course that shows a
--   general score of its level keeps it, although the policy gives that course another. Three calls, named courses only, each a preview unless asked to write:
--     security.admit_now_english_from_policy_v1(<course ids>, <reason>, <preview>)            fills an empty course
--     security.admit_now_english_from_policy_replace_v1(<course ids>, <reason>, <preview>)    old score off and proved score on, in one step with two receipts, or nothing
--     security.admit_now_english_add_tests_v1(<course ids>, <reason>, <preview>)              adds a test of the course's own page beside the live ones
--   (1) Reading is the container's: operation english_policy (op-english-policy.ts), on the route of s2264 (ondemand-reader-callback, action ops_read), its signed answer stored once. It reads one score from the
--       policy copy by the quote the block gives for that test, with the place of every number; and it reads the course's own page for a score or for words that point to another rule. The database reads no page
--       and no quote: it compares the answer with the block. No signed answer of the confirmed reader build: NO_SIGNED_READING.
--   (2) A page text counts only from its own job, item and result, read by a build on the confirmations list (security.signed_page_text_v1).
--   (3) security.english_policy_readings_v1 lists, for each named course, the readings its answer rests on; the requests of the operation are the same list.
--   (4) security.admit_now_english_policy_proofs_v1 answers for each course:
--       own page first: every check of the first fill is asked as it is (admit_now_english_proofs_v1); only NO_ENGLISH_ON_PAGE goes on, and the container's reading of the own page must be clear;
--       so must every entry page of the course's own (rule aer.companion_pages), proved to be for international students or not: a page that prints a score or points to a rule, or that nobody has read, holds the course
--       (OWN_ENTRY_PAGE_PRINTS_A_SCORE, OWN_ENTRY_PAGE_POINTS_TO_A_RULE, OWN_ENTRY_PAGE_NOT_READ; S1-Acceptance, 31 December 16:16);
--       the course is named by one rule of the block, by exact title or course code. A rule that takes a whole study level never admits; a title that several active courses have needs the block's own course list;
--       the copy is one the block names: same bytes, own host, open, with its year and audience stated in its own words. The newest stored copy of the same address must prove the same score: unread or different, refused;
--       held by name: a lock, a Layer 4 item, a not-offered item or hold, a score taken back before, a test without a quote or without its four parts, another test when IELTS is not proved.
--   (5) The writer is today's (admit_now_english_v1: one receipt a row, reversible, both feeds read back). Only its proofs differ. One fault of it is mended: a row filled again from the course's own page kept the
--       note of the score before it, so both feeds called it a policy score.
--   (6) Replacing: only a score set from a policy or its concordance gives way, never a person's, a locked one or one read from the course's own page; every live test must be proved again, so nothing is only taken
--       down. A course without a page of its own: only when no part of any score goes down. security.admit_now_english_policy_put_back_v1 puts the old score back.
--   (7) security.admit_now_english_add_tests_v1(<course ids>, <reason>, <preview>): a course that shows one test and whose own page prints another gets the missing one, when every live test is proved again with the
--       same overall score and, where the live row holds the four parts, the same parts. The live rows are not touched (release 560 section 2).
--   What a block gives for a test: {"overall", "min_each" or "bands", "quote", "evidence_id"}. "quote" is a text, or a list of pieces in page order whose last piece holds the score alone and follows the piece
--   before it directly. IELTS may use the quote of its rule or level. evidence_id may be left out: the copies of the block are tried in order. Each entry of "evidence" states "year", "year_quote",
--   "audience_quote", "years_aside" (the copy's words that print a year which is not the rule's, a list) and "other_audience_quotes" (the copy's words for other students, a list); a quote may be null and a list
--   empty (the copy prints none), but each must be stated. The year and audience words stand before the score, with no other year and no other audience between them. Four rule keys hold words:
--   english.observation_minimum_patterns (today's), english.test_name_words, english.own_page_rule_patterns and english.other_audience_patterns (the last two new, without a value: until one is set, every course is held by name).
--   A year the block sets aside still holds where it stands at the score, and the words for other students count whether or not the block names them: what a block leaves out never opens a score.
--   Nothing calls either route by itself.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting or schedule; three rule keys are registered, no rule value is set. No temporary objects. No catalogue value is written. Spend: none.
-- Replaces: security.admit_now_english_v1 (md5 2c4debd1), by exact replacements, each found once in the live definition; without the new callers it reads and writes as before, but for that note; security.untether_op_version_v1,
--   _field_v1, _cases_v1, _shape_v1 and _reads_rows_v1 (one line each)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2332-admit-now-english-from-policy-contract.spec.mjs; rolled-back database test supabase/tests/s2332_admit_now_english_from_policy.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.admit_now_english_v1(uuid[],text,boolean)', '2c4debd151f4dd7a57b3d09b586ae08e'),
      ('security.admit_now_english_proofs_v1(uuid[])', '5694b1c9685351ff6d10b1012465cf1c'),
      ('security.course_english_row_withdraw_v1(uuid[],text,text,uuid,text)', 'b2868cbf5dd530c49d2bd939a887495b'),
      ('security.engine_english_bands_v1(jsonb)', 'f7f1bf32fdb1f9f0beaa7e84ef1d92b7'),
      ('security.english_selector_proof_v1(jsonb,text,text)', '932673bc3ffbb7d7adc2b26d7f2d6339')) v(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) is distinct from r.m then raise exception 's2332 pre-flight: % is not the live definition this change reads', r.f; end if;
  end loop;
  if to_regprocedure('security.admit_now_english_from_policy_v1(uuid[],text,boolean)') is not null then raise exception 's2332 pre-flight: the route already exists'; end if;
  if security.untether_op_version_v1('entry_clause') is distinct from 1 then raise exception 's2332 pre-flight: the lists of the reading operations are not in place'; end if;
  perform set_config('s2332.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('english', 'test_name_words', 'English policy: other names of a test', 'Other words a page uses for a test, "<test code>=<words>" (whole words, case ignored). A test is always known by its code and its name. No row: no other name counts.', 'text_list', null, 0, 'names',
   'reader operation english_policy (s2332)', true, 630, 'CF-247 s2332 AdmitNow-EnglishFromPolicy (COORD-S1 release 556)'),
  ('english', 'own_page_rule_patterns', 'English policy: own page points to another rule', 'Regular expressions (case ignored) for words of a course''s own page that point to another English rule without printing a score, for example a named level or a registration body. Such a course does not take the general score of the policy. No row: every course is held (OWN_PAGE_RULE_WORDS_NOT_SET).', 'regex_list', null, 0, 'patterns',
   'reader operation english_policy (s2332)', true, 631, 'CF-247 s2332 AdmitNow-EnglishFromPolicy (COORD-S1 release 556)'),
  ('english', 'other_audience_patterns', 'English policy: words for other students', 'Regular expressions (case ignored) for the words with which a policy page opens its part for students who are not international, for example a heading for domestic students. Where they stand between the words for international students and a score, or before a score whose block names no audience, the score is held. No row: every score is held (OTHER_AUDIENCE_WORDS_NOT_SET).', 'regex_list', null, 0, 'patterns',
   'reader operation english_policy (s2332)', true, 632, 'CF-247 s2332 AdmitNow-EnglishFromPolicy (COORD-S1 release 556)')
on conflict (field, rule_key) do nothing;

-- (2) the newest page text of exactly these bytes, tied to its own job, item and result and to a confirmed reader build
create function security.signed_page_text_v1(p_evidence uuid, p_sha text)
 returns table(job_id uuid, txt text)
 language sql stable security definer set search_path to ''
as $function$
  select r.job_id, r.output->>'text' from pipeline.reader_job_results r
   where r.evidence_id = p_evidence and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = p_sha and coalesce(r.output->>'text', '') <> ''
     and exists (select 1 from pipeline.reader_job_items i where i.job_id = r.job_id and i.evidence_id = r.evidence_id and i.route = r.route and i.status = 'ok' and i.result_reader_version = r.reader_version and i.fenced)
     and exists (select 1 from pipeline.reader_build_confirmations b where b.build = r.reader_build)
   order by r.recorded_at desc, r.reader_version desc limit 1
$function$;

-- (1) the operation's keys, digests and answer shape, as the other reading operations have them
create function security.untether_english_policy_keys_v1(p_provider uuid)
 returns jsonb language sql stable security definer set search_path to ''
as $function$
  select jsonb_strip_nulls(jsonb_build_object('english.observation_minimum_patterns', security.reader_rule_v1(p_provider, 'english', 'observation_minimum_patterns', null),
           'english.test_name_words', security.reader_rule_v1(p_provider, 'english', 'test_name_words', null), 'english.own_page_rule_patterns', security.reader_rule_v1(p_provider, 'english', 'own_page_rule_patterns', null),
           'english.other_audience_patterns', security.reader_rule_v1(p_provider, 'english', 'other_audience_patterns', null)))
$function$;
create function security.untether_english_policy_ref_v1(p_keys jsonb, p_copy text, p_input jsonb)
 returns jsonb language sql stable set search_path to ''
as $function$
  -- what one reading is proved on: the digest of the page text, the question and the rule keys
  select jsonb_build_object('kind', 'english_policy', 'copy', p_copy, 'key', encode(sha256(convert_to(concat_ws('|', p_input->>'ask', p_input->>'test'), 'UTF8')), 'hex'),
           'registration', encode(sha256(convert_to(p_input::text, 'UTF8')), 'hex'), 'rules', encode(sha256(convert_to(p_keys::text, 'UTF8')), 'hex')) where p_copy is not null
$function$;
create function security.untether_english_policy_shape_v1(p_answer jsonb)
 returns jsonb language sql immutable set search_path to ''
as $function$
  -- the reason to hold with its detail, a clear own page, or the score with its passage and place; a number without its span gives null
  select case
    when p_answer is null or p_answer -> 'ok' is distinct from 'true'::jsonb or not (p_answer -> 'result' ? 'hold') then null
    when jsonb_typeof(p_answer #> '{result,hold}') = 'string' then
      jsonb_build_object('ask', p_answer #> '{result,ask}', 'reason', p_answer #> '{result,hold}', 'words', (select left(x ->> 'text', 300) from jsonb_array_elements(p_answer -> 'spans') x where x ->> 'id' = p_answer #>> '{result,detail,span}' limit 1))  -- fixed: display width
        || case when jsonb_typeof(p_answer #> '{result,detail}') = 'object' then (p_answer #> '{result,detail}') - 'span' else '{}'::jsonb end
    when p_answer #>> '{result,ask}' = 'own_page' then case when p_answer #> '{result,clear}' = 'true'::jsonb then jsonb_build_object('ask', 'own_page', 'clear', true) end
    else (select jsonb_build_object('ask', 'score', 'test', p_answer #> '{result,test}', 'overall', p_answer #> '{result,overall}', 'components', p_answer #> '{result,components}', 'start', (x ->> 'start')::int + 1,
                                    'length', (x ->> 'end')::int - (x ->> 'start')::int, 'passage', x -> 'text', 'year', p_answer #> '{result,year}', 'audience', p_answer #> '{result,audience}', 'aside', coalesce(p_answer #> '{result,aside}', '[]'::jsonb))
            from jsonb_array_elements(p_answer -> 'spans') x
           where x ->> 'id' = p_answer #>> '{result,span}' and btrim(coalesce(x ->> 'text', '')) <> '' and (x ->> 'end')::int > (x ->> 'start')::int
             and (select count(*) from jsonb_array_elements(p_answer -> 'spans') y join lateral (select case when y ->> 'id' = 'overall' then p_answer #>> '{result,overall}' else p_answer #>> array['result', 'components', y ->> 'id'] end v) z on true
                   where y ->> 'id' = any (string_to_array('overall listening reading speaking writing', ' ')) and z.v is not null and pg_input_is_valid(y ->> 'text', 'numeric') and (y ->> 'text')::numeric = z.v::numeric) = 5) end  -- fixed: the overall score and the four parts
$function$;
create function security.untether_english_policy_answer_v1(p_ref jsonb)
 returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- the stored signed answer for exactly this text, question and rules, of the reader build that is confirmed now
  select security.untether_english_policy_shape_v1(a.answer) from pipeline.untether_op_answers a
   where a.operation = 'english_policy' and a.copy_digest = p_ref ->> 'copy' and a.registration = p_ref ->> 'registration' and a.rule_set_version = p_ref ->> 'rules' and a.reader_build = security.reader_build_intended_v1() ->> 'build'
$function$;

-- (3) the one rule of the block that names a course, or why none does
create function security.english_policy_rule_v1(p_block jsonb, p_course uuid)
 returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2332: {"reason"} or {"rule_id", "level", "quote"}. The rule that counts is the one of the lowest precedence, alone, and it names the course by its exact title or its code
declare r record; t record; v_top integer; v_hits integer := 0; v_any integer := 0; v_by_title boolean := false; v_rule jsonb; v_say jsonb; v_scope jsonb; v_why text;
begin
  select k.provider_id pid, k.course_code, k.canonical_title, l.code lv into r from catalogue.courses k left join ref.study_levels l on l.id = k.study_level_id where k.id = p_course;
  if p_block->>'contract' is distinct from 'english_policy_v1' or jsonb_typeof(p_block->'rules') is distinct from 'array' or jsonb_typeof(p_block->'levels') is distinct from 'object' or jsonb_typeof(p_block->'evidence') is distinct from 'array' then
    return jsonb_build_object('reason', 'NO_POLICY_BLOCK'); end if;
  if coalesce(p_block->>'provider_id', r.pid::text) <> r.pid::text then return jsonb_build_object('reason', 'POLICY_BLOCK_OF_ANOTHER_UNIVERSITY'); end if;
  for t in select x.value ru, coalesce((x.value->>'precedence')::integer, 2147483647) pr, m.by_code, m.by_title, case when m.by_code or m.by_title then true else m.proof end verdict
             from jsonb_array_elements(p_block->'rules') x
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
    if t.by_code or t.by_title then v_hits := v_hits + 1; v_by_title := not t.by_code; v_rule := t.ru; else v_say := jsonb_build_object('rule', t.ru->>'rule_id', 'proved', t.verdict); end if;
  end loop;
  v_scope := coalesce((select jsonb_agg(x.value) from (select p_block->'course_scope' s union all select p_block->'course_scope_evidence') y cross join lateral jsonb_array_elements(case when jsonb_typeof(y.s) = 'array' then y.s else '[]'::jsonb end) x
                        where x.value->>'course_id' = p_course::text), '[]'::jsonb);
  v_why := case
    when v_any = 0 then 'NO_RULE_NAMES_THE_COURSE'
    when v_any > v_hits then 'RULE_NOT_EXACT'  -- the rule that counts takes a study level, or cannot be proved
    when v_hits > 1 then 'RULES_TIE'
    when exists (select 1 from jsonb_array_elements(v_scope) x where x.value->>'level' is distinct from v_rule->>'level' and x.value->>'level' is not null
                    or upper(coalesce(x.value->>'course_code', r.course_code)) is distinct from upper(r.course_code)) then 'COURSE_LIST_DIFFERS'
    when v_by_title and v_scope = '[]'::jsonb and (select count(*) from catalogue.courses k where k.provider_id = r.pid and k.lifecycle_status = 'active' and k.canonical_title = r.canonical_title) > 1 then 'TITLE_NOT_UNIQUE'
    when jsonb_typeof(p_block->'levels'->(v_rule->>'level')) is distinct from 'object' then 'LEVEL_NOT_IN_BLOCK' end;
  if v_why is not null then return jsonb_strip_nulls(jsonb_build_object('reason', v_why, 'more', v_say)); end if;
  return jsonb_build_object('rule_id', v_rule->>'rule_id', 'level', v_rule->>'level', 'quote', v_rule->'quote');
end $function$;

-- (3) the course's own entry pages, whether or not they prove their audience or their identity: the copies whose heading names it, and the newest copy of such an address that nobody has read yet
create function security.english_entry_pages_v1(p_provider uuid, p_course uuid)
 returns setof uuid
 language plpgsql stable security definer set search_path to ''
as $function$
-- the unread copies are read once for a university in a transaction (kept in cf.english_entry_unread, as s2331 keeps its list): the readings ask for every course
declare v_rule jsonb := security.reader_rule_v1(p_provider, 'aer', 'companion_pages', null); v_pat text[]; v_key text; v_memo jsonb;
begin
  if jsonb_typeof(v_rule) is distinct from 'array' then return; end if;
  v_pat := array(select btrim(x) from jsonb_array_elements_text(v_rule) x where btrim(x) <> '');
  if cardinality(v_pat) = 0 then return; end if;
  v_key := p_provider || ':' || md5(v_rule::text);
  v_memo := nullif(current_setting('cf.english_entry_unread', true), '')::jsonb;
  if v_memo->>'key' is distinct from v_key then
    with e as materialized (select a.id, a.content_hash, lower(split_part(a.source_url, '#', 1)) address, a.captured_at from pipeline.evidence_artifacts a
                             where a.entity_id = p_provider and a.storage_path is not null and a.evidence_type is distinct from 'provider_course_page_text' and a.source_url ~ any (v_pat)),
         n as materialized (select distinct on (e.address) e.* from e order by e.address, e.captured_at desc nulls last, e.id),
         u as materialized (select n.* from n where not exists (select 1 from pipeline.reader_job_results r where r.evidence_id = n.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = n.content_hash)),
         o as materialized (select u.id, r.output->'headings' h from u join e on e.address = u.address and e.id <> u.id
                              join pipeline.reader_job_results r on r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash),
         w as (select distinct o.id, x.name from o cross join lateral unnest(security.entry_companion_names_v1(jsonb_build_object('headings', o.h))) x(name))
    select jsonb_build_object('key', v_key, 'names', coalesce(jsonb_object_agg(z.name, z.ids), '{}'::jsonb)) into v_memo from (select w.name, jsonb_agg(w.id) ids from w where w.name is not null group by w.name) z;
    perform set_config('cf.english_entry_unread', v_memo::text, true);
  end if;
  return query
    select k from security.entry_companion_copies_v1(p_provider, p_course) k
    union
    select x::uuid from catalogue.courses c cross join lateral jsonb_array_elements_text(coalesce(v_memo->'names'->security.course_identity_title_key_v1(c.canonical_title), '[]'::jsonb)) x where c.id = p_course and c.provider_id = p_provider;
end $function$;

-- (3) the readings a course's answer rests on
create function security.english_policy_readings_v1(p_courses uuid[])
 returns table(course_id uuid, purpose text, test_code text, ord integer, evidence_id uuid, url text, sha256 text, text_job uuid, why text, score jsonb, rule jsonb, keys jsonb, input jsonb, ref jsonb)
 language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2332: one row a reading. purpose own_page: the course's own page; entry_page: an entry page of its own; policy: the copy the block names (ord: its place in the block); newest: the newest stored copy of that address when it holds other bytes,
-- read or not. A row with a reason (why) and no ref cannot be asked. No page text is returned here
declare c record; t record; e record; n record; b jsonb; v_rule jsonb; v_lvl jsonb; v_s jsonb; v_q jsonb; v_keys jsonb; v_tests jsonb; v_year integer := security.d74_reporting_year_v1(); v_in jsonb; v_txt jsonb := '{}'::jsonb; v_part constant text := '^[0-9]+([.][0-9]+)?$';
begin
  select jsonb_agg(jsonb_build_object('code', z.code, 'name', z.name) order by z.code) into v_tests from ref.english_tests z where z.status = 'active';
  for c in select k.id, k.provider_id pid, g.evidence_id ev, a.source_url, a.content_hash from (select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null) x join catalogue.courses k on k.id = x.id
             left join lateral (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = k.id and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) g on true
             left join pipeline.evidence_artifacts a on a.id = g.evidence_id order by k.id loop
    course_id := c.id; purpose := 'own_page'; test_code := null; ord := 0; evidence_id := c.ev; url := c.source_url; sha256 := c.content_hash; text_job := null; why := null; score := null; rule := null; keys := null; input := null; ref := null;
    b := security.d74_active_mapping_v1(c.pid, 'english')->'english'; v_rule := security.english_policy_rule_v1(b, c.id);
    if v_rule ? 'reason' then why := v_rule->>'reason'; rule := v_rule; return next; continue; end if;
    v_keys := security.untether_english_policy_keys_v1(c.pid); rule := v_rule; keys := v_keys;
    if c.ev is null then why := 'NO_BOUND_PAGE';
    else
      select s.job_id, encode(sha256(convert_to(s.txt, 'UTF8')), 'hex') d into n from security.signed_page_text_v1(c.ev, c.content_hash) s;
      text_job := n.job_id; input := jsonb_build_object('ask', 'own_page', 'tests', v_tests); ref := security.untether_english_policy_ref_v1(v_keys, n.d, input);
      why := case when n.d is null then 'PAGE_TEXT_NOT_READ' when not security.page_text_complete_v1(c.ev, c.content_hash) then 'PAGE_TEXT_NOT_COMPLETE' end;
    end if;
    return next;
    purpose := 'entry_page'; input := jsonb_build_object('ask', 'own_page', 'tests', v_tests);
    for e in select a.id, a.source_url, a.content_hash from security.english_entry_pages_v1(c.pid, c.id) k join pipeline.evidence_artifacts a on a.id = k where k is distinct from c.ev order by a.id loop
      select s.job_id, encode(sha256(convert_to(s.txt, 'UTF8')), 'hex') d into n from security.signed_page_text_v1(e.id, e.content_hash) s;
      ord := ord + 1; evidence_id := e.id; url := e.source_url; sha256 := e.content_hash; text_job := n.job_id; ref := security.untether_english_policy_ref_v1(v_keys, n.d, input);
      why := case when n.d is null or not security.page_text_complete_v1(e.id, e.content_hash) then 'OWN_ENTRY_PAGE_NOT_READ' end;
      return next;
    end loop;
    v_lvl := b->'levels'->(v_rule->>'level');
    for t in select z.code, v_lvl->z.code s from ref.english_tests z where z.status = 'active' and jsonb_typeof(v_lvl->z.code) = 'object' order by z.code <> 'IELTS', z.code loop
      v_s := security.engine_english_bands_v1(jsonb_build_object('test', t.code, 'overall', t.s->'overall', 'min_each', t.s->'min_each', 'bands', coalesce(t.s->'bands', '{}'::jsonb)));
      v_q := coalesce(t.s->'quote', case when t.code = 'IELTS' then coalesce(nullif(v_rule->'quote', 'null'::jsonb), v_lvl->'quote') end);
      if jsonb_typeof(v_q) = 'string' then v_q := to_jsonb(regexp_split_to_array(v_q #>> '{}', '[[:space:]]*([.]{3}|…)[[:space:]]*')); end if;
      test_code := t.code; score := v_s; purpose := 'policy'; evidence_id := null; url := null; sha256 := null; text_job := null; input := null; ref := null; ord := 0;
      why := case when coalesce(v_s->>'overall', '') !~ v_part or jsonb_typeof(v_s->'bands') is distinct from 'object' or (select count(*) filter (where x.value ~ v_part) from jsonb_each_text(v_s->'bands') x) <> 4 then 'FOUR_PARTS_NOT_GIVEN'  -- fixed: the four parts of every test
                  when jsonb_typeof(v_q) is distinct from 'array' or v_q = '[]'::jsonb then 'QUOTE_NOT_GIVEN' end;
      if why is not null then return next; continue; end if;
      for e in select x.ord, x.value en, a.id, a.source_url, a.content_hash, a.captured_at,
                      case when a.id is null or pipeline.evidence_provider_v1(a.entity_id, a.metadata, a.id) is distinct from c.pid then 'POLICY_COPY_UNKNOWN'
                           when a.storage_path is null or coalesce(a.content_hash, '') !~ '^[0-9a-f]{64}$' or a.valid_to <= now() then 'POLICY_COPY_NOT_OPEN'
                           when coalesce(x.value->>'sha256', a.content_hash) <> a.content_hash then 'POLICY_COPY_OTHER_BYTES'
                           when security.provider_page_host_v1(c.pid, a.source_url) is distinct from 'own' then 'POLICY_COPY_NOT_OWN_HOST'
                           when not x.value ? 'year' or not x.value ? 'year_quote' or jsonb_typeof(x.value->'years_aside') is distinct from 'array' then 'POLICY_YEAR_NOT_STATED'
                           when x.value->>'year' is distinct from v_year::text then 'POLICY_YEAR_NOT_THIS_YEAR'
                           when not x.value ? 'audience_quote' or jsonb_typeof(x.value->'other_audience_quotes') is distinct from 'array' then 'POLICY_AUDIENCE_NOT_STATED' end pw
                 from jsonb_array_elements(b->'evidence') with ordinality x(value, ord) left join pipeline.evidence_artifacts a on a.id = case when pg_input_is_valid(x.value->>'id', 'uuid') then (x.value->>'id')::uuid end
                where coalesce(t.s->>'evidence_id', v_lvl->>'evidence_id', x.value->>'id') = x.value->>'id' order by x.ord loop
        purpose := 'policy'; ord := e.ord; evidence_id := e.id; url := e.source_url; sha256 := e.content_hash; text_job := null; input := null; ref := null; why := e.pw;
        if why is null then
          input := jsonb_build_object('ask', 'score', 'test', t.code, 'tests', v_tests, 'quote', v_q, 'year', v_year, 'year_quote', e.en->'year_quote', 'audience_quote', e.en->'audience_quote', 'years_aside', e.en->'years_aside', 'other_audience_quotes', e.en->'other_audience_quotes');
          if not v_txt ? e.id::text then v_txt := v_txt || jsonb_build_object(e.id::text, (select jsonb_build_object('job', s.job_id, 'd', encode(sha256(convert_to(s.txt, 'UTF8')), 'hex')) from security.signed_page_text_v1(e.id, e.content_hash) s)); end if;
          text_job := (v_txt #>> array[e.id::text, 'job'])::uuid; ref := security.untether_english_policy_ref_v1(v_keys, v_txt #>> array[e.id::text, 'd'], input);
          why := case when ref is null then 'POLICY_TEXT_NOT_READ' end;
        end if;
        return next;
        if e.pw is not null then continue; end if;
        -- the newest stored copy of the address counts, whether or not somebody has read it
        select a.id, a.source_url, a.content_hash into n from pipeline.evidence_artifacts a
         where lower(a.source_url) = lower(e.source_url) and a.storage_path is not null and a.captured_at > e.captured_at and pipeline.evidence_provider_v1(a.entity_id, a.metadata, a.id) = c.pid order by a.captured_at desc, a.id limit 1;
        if n.id is not null and n.content_hash is distinct from e.content_hash then
          purpose := 'newest'; evidence_id := n.id; url := n.source_url; sha256 := n.content_hash; text_job := null; ref := null;
          if not v_txt ? n.id::text then v_txt := v_txt || jsonb_build_object(n.id::text, (select jsonb_build_object('job', s.job_id, 'd', encode(sha256(convert_to(s.txt, 'UTF8')), 'hex')) from security.signed_page_text_v1(n.id, n.content_hash) s)); end if;
          text_job := (v_txt #>> array[n.id::text, 'job'])::uuid; ref := security.untether_english_policy_ref_v1(v_keys, v_txt #>> array[n.id::text, 'd'], input);
          why := case when ref is null then 'POLICY_NEWER_COPY_NOT_READ' end;
          return next;
        end if;
      end loop;
    end loop;
  end loop;
end $function$;

create function security.untether_english_policy_requests_v1(p_provider uuid)
 returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
 language sql stable security definer set search_path to ''
as $function$
  -- every reading the switched-on block of one university still rests on, each once; intake_id (the lists' shared column) holds the course for its own page and the university for a policy copy.
  -- today is null: the database has no reading of its own
  with r as materialized (select * from security.english_policy_readings_v1(array(select c.id from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active'))),
       one as (select distinct on (x.ref ->> 'copy', x.ref ->> 'registration', x.ref ->> 'rules') x.* from r x where x.ref is not null and x.why is null order by x.ref ->> 'copy', x.ref ->> 'registration', x.ref ->> 'rules', x.evidence_id, x.course_id)
  select o.evidence_id, case when o.input ->> 'ask' = 'own_page' then o.course_id else p_provider end, s.txt, o.keys, o.input, o.ref, null::jsonb from one o cross join lateral security.signed_page_text_v1(o.evidence_id, o.sha256) s
$function$;

do $lists$
declare r record; v_def text;
begin
  for r in select * from (values
    ('security.untether_op_version_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'english_policy' then 1 when $b$),
    ('security.untether_op_field_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'english_policy' then 'english' when $b$),
    ('security.untether_op_cases_v1(text,uuid)', $a$  case p_operation
$a$, $b$  case p_operation
    when 'english_policy' then return query select * from security.untether_english_policy_requests_v1(p_provider);
$b$),
    ('security.untether_op_shape_v1(text,jsonb)', $a$select case p_operation when $a$, $b$select case p_operation when 'english_policy' then security.untether_english_policy_shape_v1(p_answer)
                          when $b$),
    ('security.untether_op_reads_rows_v1(text,jsonb)', $a$select coalesce(case p_operation when $a$, $b$select coalesce(case p_operation when 'english_policy' then p_reading ? 'overall' or p_reading ? 'clear'
                                   when $b$)) x(f, a, b) loop
    v_def := pg_get_functiondef(r.f::regprocedure);
    if (length(v_def) - length(replace(v_def, r.a, ''))) / length(r.a) <> 1 then raise exception 's2332: % does not hold the place to change exactly once', r.f; end if;
    execute replace(v_def, r.a, r.b);
  end loop;
end $lists$;

-- (4) what each named course gets, or why not
create function security.admit_now_english_policy_proofs_v1(p_courses uuid[])
 returns table(course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text, detail jsonb)
 language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2332: the same columns as admit_now_english_proofs_v1, for the same writer; evidence_id, url, sha256 and job_id are those of the policy copy, detail names the rule, the level, the own page and the newer copy.
-- Every score here is the block's own, and it stands only where the container's signed answer gives the same numbers
declare
  c record; o record; own record; e record; t record; r record; v_a jsonb; v_txt text; v_reason text; v_hold text; v_why text; v_say jsonb; v_newer jsonb; v_any integer; v_year integer := security.d74_reporting_year_v1();
  v_replace boolean := coalesce(current_setting('cf.admit_now_english_from', true), '') = 'policy_replace';
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  for c in select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null order by u loop
    course_id := c.id; test_code := null; overall := null; components := null; quote := null; job_id := null; v_why := null; v_say := null; detail := null;
    -- the first fill's own answer for this course: its page is the course's, open, offered, freshly read with the active block, and holds no English score
    select * into o from security.admit_now_english_proofs_v1(array[c.id]) p limit 1;
    provider_id := o.provider_id; evidence_id := o.evidence_id; url := o.url; sha256 := o.sha256;
    if o.reason is distinct from 'NO_ENGLISH_ON_PAGE' and not (v_replace and o.reason = 'NO_BOUND_PAGE') then
      reason := case when o.test_code is not null then 'OWN_PAGE_PRINTS_A_SCORE' else o.reason end; detail := jsonb_strip_nulls(jsonb_build_object('own_page', o.reason, 'more', o.detail)); return next; continue;
    end if;
    select * into own from security.english_policy_readings_v1(array[c.id]) x where x.purpose = 'own_page';
    v_a := security.untether_english_policy_answer_v1(own.ref);
    v_why := case
      when exists (select 1 from pipeline.course_offering_items i where i.course_id = c.id and i.status in ('open', 'accepted'))
        or exists (select 1 from pipeline.course_offering_holds h where h.course_id = c.id and h.state = 'held') then 'NOT_OFFERED'
      when own.why is not null and not (v_replace and own.why = 'NO_BOUND_PAGE') then own.why
      when own.why is null and v_a is null then 'NO_SIGNED_READING'
      when own.why is null and v_a->'clear' is distinct from 'true'::jsonb then coalesce(v_a->>'reason', 'NO_SIGNED_READING')
      when security.d74_write_stop_v1(o.provider_id, 'english', v_year) is not null then security.d74_write_stop_v1(o.provider_id, 'english', v_year) end;
    if v_why is not null then reason := v_why; detail := jsonb_strip_nulls(jsonb_build_object('own_page', own.evidence_id, 'answer', v_a, 'more', own.rule)); return next; continue; end if;
    -- an entry page of the course's own stands before the policy, also when it does not prove for whom it is: a page that cannot be placed is a reason to stop
    select z.evidence_id ev, z.url, z.a, coalesce(z.why, case when z.a is null then 'OWN_ENTRY_PAGE_NOT_READ' else replace(coalesce(z.a->>'reason', 'OWN_ENTRY_PAGE_NOT_READ'), 'OWN_PAGE_', 'OWN_ENTRY_PAGE_') end) w into e
      from (select x.*, security.untether_english_policy_answer_v1(x.ref) a from security.english_policy_readings_v1(array[c.id]) x where x.purpose = 'entry_page') z
     where z.why is not null or z.a->'clear' is distinct from 'true'::jsonb order by z.why is not null or z.a is null, z.ord limit 1;
    if found then reason := e.w; detail := jsonb_strip_nulls(jsonb_build_object('own_page', own.evidence_id, 'entry_page', e.ev, 'entry_url', e.url, 'answer', e.a)); return next; continue; end if;

    v_hold := 'IELTS_NOT_IN_LEVEL'; v_any := 0;
    for t in select x.test_code tc, min(x.score::text)::jsonb s, bool_or(true) from security.english_policy_readings_v1(array[c.id]) x where x.purpose in ('policy', 'newest') group by 1 order by x.test_code <> 'IELTS', 1 loop
      v_any := v_any + 1; test_code := t.tc; evidence_id := null; job_id := null; url := null; sha256 := null; quote := null; v_reason := null; v_newer := null; v_say := null;
      overall := case when pg_input_is_valid(t.s->>'overall', 'numeric') then (t.s->>'overall')::numeric end; components := t.s->'bands';
      if exists (select 1 from catalogue.course_english_requirements x join ref.english_tests z on z.id = x.english_test_id and z.code = t.tc
                  where x.course_id = c.id and x.status = 'withdrawn' and x.overall_score is not distinct from overall and x.component_scores = components) then v_reason := 'SCORE_WITHDRAWN_BEFORE'; end if;
      if v_reason is null then
        for r in select x.*, n.evidence_id nev, n.sha256 nsha, n.why nwhy, n.ref nref from security.english_policy_readings_v1(array[c.id]) x
                   left join security.english_policy_readings_v1(array[c.id]) n on n.purpose = 'newest' and n.test_code = x.test_code and n.ord = x.ord where x.purpose = 'policy' and x.test_code = t.tc order by x.ord loop
          v_a := security.untether_english_policy_answer_v1(r.ref); v_say := v_a;
          v_why := case when r.why is not null then r.why when v_a is null then 'NO_SIGNED_READING' when v_a ? 'reason' then v_a->>'reason'
                        when (v_a->>'overall')::numeric is distinct from overall or v_a->>'test' is distinct from t.tc
                          or exists (select 1 from jsonb_each_text(components) k where (v_a #>> array['components', k.key])::numeric is distinct from k.value::numeric) then 'QUOTE_DISAGREES' end;
          if v_why is null then
            select s.txt into v_txt from security.signed_page_text_v1(r.evidence_id, r.sha256) s;
            if substr(v_txt, (v_a->>'start')::int, (v_a->>'length')::int) is distinct from v_a->>'passage' then v_why := 'SIGNED_READING_NOT_ON_COPY'; end if;
          end if;
          if v_why is null and r.nev is not null then
            v_say := security.untether_english_policy_answer_v1(r.nref);
            v_why := case when r.nwhy is not null then r.nwhy when v_say is null then 'POLICY_NEWER_COPY_NOT_READ'
                          when v_say ? 'reason' or (v_say->>'overall')::numeric is distinct from overall
                            or exists (select 1 from jsonb_each_text(components) k where (v_say #>> array['components', k.key])::numeric is distinct from k.value::numeric) then 'POLICY_NEWER_COPY_DIFFERS' end;
            v_newer := jsonb_build_object('id', r.nev, 'says', coalesce(v_why, 'the same'));
          end if;
          if v_why is null then
            evidence_id := r.evidence_id; url := r.url; sha256 := r.sha256; job_id := r.text_job; v_reason := null; v_say := null;
            quote := case when length(v_a->>'passage') <= 700 then v_a->>'passage' else left(v_a->>'passage', 300) || ' … ' || right(v_a->>'passage', 400) end;  -- fixed: display width
            v_say := jsonb_build_object('year', v_a->'year', 'audience', v_a->'audience', 'years_set_aside', v_a->'aside'); exit;  -- what the block set aside is shown with the proof
          end if;
          -- of several copies the most telling refusal is named: the quote stands on one of them and still fails
          if v_reason is null or v_reason = 'QUOTE_NOT_ON_COPY' then v_reason := v_why; end if;
        end loop;
        if v_reason is null and evidence_id is null then v_reason := 'POLICY_COPY_UNKNOWN'; end if;
      end if;
      if t.tc = 'IELTS' then v_hold := v_reason; elsif v_reason is null and v_hold is not null then v_reason := 'IELTS_NOT_PROVED'; end if;
      reason := coalesce(v_reason, 'ROW_VERIFIED');
      detail := jsonb_strip_nulls(jsonb_build_object('rule', own.rule->>'rule_id', 'level', own.rule->>'level', 'own_page', coalesce(own.evidence_id::text, own.why), 'newer_copy', v_newer, 'ielts', case when reason = 'IELTS_NOT_PROVED' then v_hold end, 'answer', v_say));
      return next;
    end loop;
    if v_any = 0 then test_code := null; overall := null; components := null; quote := null; reason := 'LEVEL_WITHOUT_TESTS'; detail := own.rule; return next; end if;
  end loop;
end $function$;

-- (7) a test the course's own page prints beside the ones that are live
create function security.admit_now_english_add_proofs_v1(p_courses uuid[])
 returns table(course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text, detail jsonb)
 language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2332 (COORD-S1 release 560 section 2): the first fill passes over a course that has any live test, so a test it lacks is never added. Here the live rows are set aside inside a step that is always undone, and
-- the first-fill proofs answer as for an empty course. A test that is not live goes on only when every live one is proved again with the very same score; the live rows are never written
declare c record; p record; v_live jsonb; v_new jsonb; v_msg text; v_n integer; v_other text; v_any boolean;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  for c in select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null order by u loop
    course_id := c.id; provider_id := null; evidence_id := null; job_id := null; url := null; test_code := null; overall := null; components := null; quote := null; sha256 := null; detail := null; v_new := null; v_any := false;
    select jsonb_object_agg(t.code, to_jsonb(q)) into v_live from catalogue.course_english_requirements q join ref.english_tests t on t.id = q.english_test_id where q.course_id = c.id and q.status = 'active';
    if v_live is null then reason := 'NOTHING_LIVE'; return next; continue; end if;
    begin
      update catalogue.course_english_requirements q set status = 'withdrawn' where q.course_id = c.id and q.status = 'active';
      get diagnostics v_n = row_count;
      if v_n = (select count(*) from jsonb_object_keys(v_live)) then select jsonb_agg(to_jsonb(x)) into v_new from security.admit_now_english_proofs_v1(array[c.id]) x; end if;
      raise exception 'aadd:COMPARED';
    exception when others then
      get stacked diagnostics v_msg = message_text;
      if v_msg <> 'aadd:COMPARED' then raise; end if;
    end;
    if v_new is null then reason := 'LIVE_ROW_HELD'; return next; continue; end if;
    if v_new #>> '{0,test_code}' is null then reason := v_new #>> '{0,reason}'; detail := v_new #> '{0,detail}'; return next; continue; end if;
    -- set aside, a live row is a withdrawn one: SCORE_WITHDRAWN_BEFORE says that the page prints that very score
    select string_agg(k.key, ', ' order by k.key) into v_other from jsonb_each(v_live) k where not exists (select 1 from jsonb_array_elements(v_new) n where n.value->>'test_code' = k.key
      and (n.value->>'reason' = 'SCORE_WITHDRAWN_BEFORE' or (n.value->>'reason' = 'ROW_VERIFIED' and coalesce(nullif(k.value->'component_scores', 'null'::jsonb), '{}'::jsonb) = '{}'::jsonb))
      and (n.value->>'overall')::numeric is not distinct from (k.value->>'overall_score')::numeric 
      and coalesce(nullif(nullif(k.value->'component_scores', 'null'::jsonb), '{}'::jsonb), n.value->'components') = n.value->'components');  -- a live row that holds no part says nothing against the parts the page prints
    for p in select (n.value->>'provider_id')::uuid provider_id, (n.value->>'evidence_id')::uuid evidence_id, (n.value->>'job_id')::uuid job_id, n.value->>'url' url, n.value->>'test_code' test_code, (n.value->>'overall')::numeric overall, n.value->'components' components,
                    n.value->>'quote' quote, n.value->>'sha256' sha256, n.value->>'reason' reason, nullif(n.value->'detail', 'null'::jsonb) detail from jsonb_array_elements(v_new) with ordinality n(value, o) order by n.o loop
      if v_live ? p.test_code then continue; end if;
      v_any := true; provider_id := p.provider_id; evidence_id := p.evidence_id; job_id := p.job_id; url := p.url; test_code := p.test_code; overall := p.overall; components := p.components; quote := p.quote; sha256 := p.sha256; detail := p.detail;
      reason := case when v_other is not null then 'LIVE_TEST_NOT_THE_SAME' when p.reason = 'IELTS_NOT_PROVED' and p.detail->>'ielts' = 'SCORE_WITHDRAWN_BEFORE' and v_live ? 'IELTS' then 'ROW_VERIFIED' else p.reason end;
      detail := case when v_other is not null then jsonb_build_object('live', v_other) when reason = 'ROW_VERIFIED' then jsonb_build_object('beside', (select jsonb_agg(k) from jsonb_object_keys(v_live) k)) else detail end;
      return next;
    end loop;
    if not v_any then test_code := null; overall := null; components := null; quote := null; reason := 'NO_OTHER_TEST_ON_PAGE'; detail := null; return next; end if;
  end loop;
end $function$;

-- (5) today's writer takes its proofs from (4) or (7) when one of the routes here calls it; for every other caller nothing changes
do $edit$
declare
  d text := pg_get_functiondef('security.admit_now_english_v1(uuid[],text,boolean)'::regprocedure); r record;
begin
  for r in select * from (values
    (1, $a$v_seen jsonb; v_key text; v_list jsonb;
begin$a$, $b$v_seen jsonb; v_key text; v_list jsonb;
  v_from text := coalesce(current_setting('cf.admit_now_english_from', true), '');  -- CF-247 s2332: set by the routes of s2332 for their own call only
  v_policy boolean := coalesce(current_setting('cf.admit_now_english_from', true), '') in ('policy', 'policy_replace');
begin$b$),
    (2, $a$for p in select * from security.admit_now_english_proofs_v1(array[v_course]) loop$a$,
        $b$for p in select * from security.admit_now_english_proofs_v1(array[v_course]) where v_from = '' union all select * from security.admit_now_english_policy_proofs_v1(array[v_course]) where v_policy
                 union all select * from security.admit_now_english_add_proofs_v1(array[v_course]) where v_from = 'add' loop$b$),
    (3, $a$security.pipeline_num_v1('structured_intake.confidence_verified', 0.9), 'd74:' || p.evidence_id, 'active', now(),$a$,
        $b$security.pipeline_num_v1('structured_intake.confidence_verified', 0.9), case when v_policy then 'policy:' else 'd74:' end || p.evidence_id, 'active', now(),$b$),
    (4, $a$'Admit now, from the course''s own page (s2294)') returning to_jsonb(x) into v_row;$a$,
        $b$case when v_policy then 'Admit now, from the university''s English policy (s2332)' else 'Admit now, from the course''s own page (s2294)' end) returning to_jsonb(x) into v_row;$b$),
    (5, $a$source_requirement_key = 'd74:' || p.evidence_id, status = 'active', last_verified_at = now(), valid_to = null,$a$,
        $b$source_requirement_key = case when v_policy then 'policy:' else 'd74:' end || p.evidence_id, status = 'active', last_verified_at = now(), valid_to = null,$b$),
    (6, $a$notes = left(coalesce(x.notes, '') || ' | filled again by Admit now, from the course''s own page (s2294) ' ||$a$,
        -- the feeds tell a policy score from a course's own by the words of the note: a row filled from the own page no longer carries the words of the score before it (they stay in the receipt)
        $b$notes = left(case when v_policy then coalesce(x.notes, '') || ' | filled again by Admit now, from the university''s English policy (s2332) ' else 'Filled again by Admit now, from the course''s own page (s2294) ' end ||$b$),
    (7, $a$'decision', 'COORD-S1 release 476 section 2 (Admit-EnglishNamedCourses)'), auth.uid())$a$,
        $b$'decision', case when v_policy then 'COORD-S1 release 549 (AdmitNow-EnglishFromPolicy)' when v_from = 'add' then 'COORD-S1 release 560 section 2 (AdmitNow-EnglishFromPolicy, a test beside the live ones)' else 'COORD-S1 release 476 section 2 (Admit-EnglishNamedCourses)' end)
                  || case when v_policy then jsonb_build_object('from', 'english_policy', 'policy', p.detail) else '{}'::jsonb end, auth.uid())$b$),
    (8, $a$'write', 'insert', 'test_code', p.test_code,$a$, $b$'write', case when v_from = 'policy_replace' then 'replace' else 'insert' end, 'test_code', p.test_code,$b$)) v(o, a, b) order by o loop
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
comment on function security.admit_now_english_from_policy_v1(uuid[], text, boolean) is 'CF-247 s2332: named courses whose own page prints no English score get it from the policy copy the switched-on English block names, matched by the block''s exact rule and proved by the reader container''s signed answer for each test. A preview unless asked to write.';

create function security.admit_now_english_add_tests_v1(p_courses uuid[], p_reason text, p_preview boolean default true)
 returns jsonb
 language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2332: the English tests that the own page of a named course prints and that are not live, beside the live ones, which are not touched. The writer, its limit, receipts and read-back are admit_now_english_v1's
declare v_before text := coalesce(current_setting('cf.admit_now_english_from', true), ''); v_out jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  perform set_config('cf.admit_now_english_from', 'add', true);
  v_out := security.admit_now_english_v1(p_courses, p_reason, p_preview);
  perform set_config('cf.admit_now_english_from', v_before, true);
  return v_out || jsonb_build_object('route', 'security.admit_now_english_add_tests_v1');
end $function$;
comment on function security.admit_now_english_add_tests_v1(uuid[], text, boolean) is 'CF-247 s2332: named courses that show some English tests get the others their own page prints, when every live one is proved again with the same score; the live rows are not touched. A preview unless asked to write.';

-- (6) a general score gives way to the policy's own score for the course
create function security.admit_now_english_from_policy_replace_v1(p_courses uuid[], p_reason text, p_preview boolean default true)
 returns jsonb
 language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2332: for each named course, by itself and behind its lock: the old rows go off by the withdrawal route and the proved ones go on by the writer, in one step. A preview, a refusal, a feed that shows something
-- else or any error undoes the step whole, and the old score stays as it was
declare
  v_reason text := left(btrim(coalesce(p_reason, '')), 400); v_max integer := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::integer); v_before text := coalesce(current_setting('cf.admit_now_english_from', true), '');  -- fixed: room for the reason in the receipts
  v_secs numeric := greatest(1, security.pipeline_num_v1('admit_now.field_step_seconds', 20)); v_t0 timestamptz := clock_timestamp(); v_none boolean := true; v_left uuid[] := '{}';
  v_course uuid; v_provider uuid; v_key text; v_own uuid; v_live jsonb; v_new jsonb; v_why text; v_out jsonb; v_in jsonb; v_msg text; v_name text; v_feed jsonb; v_receipts jsonb; v_rows jsonb := '[]'::jsonb; v_counts jsonb; v_tests jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if cardinality(p_courses) > v_max then raise exception 'INVALID_INPUT: % courses named; at most % in one call (admit_now.entry_courses_per_call)', cardinality(p_courses), v_max using errcode = '22023'; end if;
  for v_course in select distinct z from unnest(p_courses) z where z is not null order by z loop
    if not v_none and extract(epoch from clock_timestamp() - v_t0) >= v_secs then v_left := v_left || v_course; continue; end if;
    v_none := false; v_why := null; v_new := null; v_receipts := null; v_tests := null; v_msg := null;
    begin  -- each course stands alone: what fails here undoes this course only
      if not p_preview then perform pg_advisory_xact_lock(hashtextextended('course_english:' || v_course::text, 0)); end if;  -- the writer's own lock
      select c.provider_id, c.stable_key, (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = c.id and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) into v_provider, v_key, v_own from catalogue.courses c where c.id = v_course;
      select jsonb_agg(to_jsonb(q) || jsonb_build_object('test', t.code) order by t.code) into v_live from catalogue.course_english_requirements q join ref.english_tests t on t.id = q.english_test_id where q.course_id = v_course and q.status = 'active';
      v_why := case when v_provider is null then 'COURSE_UNKNOWN' when v_live is null then 'NOTHING_LIVE'
                    when exists (select 1 from jsonb_array_elements(v_live) l where l.value->>'source_requirement_key' like 'l4:%') then 'LIVE_SET_BY_A_PERSON'
                    when exists (select 1 from jsonb_array_elements(v_live) l where l.value->>'source_requirement_key' like 'd74:%' or l.value->>'evidence_id' = v_own::text) then 'LIVE_FROM_OWN_PAGE'
                    when exists (select 1 from jsonb_array_elements(v_live) l where coalesce(l.value->>'source_requirement_key', '') !~ '(^(policy|concordance)(:|$)|:eng-policy(-[a-z]+)*(:|$))') then 'LIVE_FROM_ANOTHER_SOURCE' end;  -- fixed: the forms of a score that was set from a policy
      if v_why is null then
        begin
          v_out := security.course_english_row_withdraw_v1(array(select (l.value->>'id')::uuid from jsonb_array_elements(v_live) l), 'replaced by the score the university''s English policy gives this course (s2332): ' || v_reason, 'admit_now_policy_replace', (v_live #>> '{0,evidence_id}')::uuid, null);
          if (v_out->>'withdrawn')::integer <> jsonb_array_length(v_live) then raise exception 'apol:%', case when v_out::text like '%"locked"%' then 'MANUAL_LOCK' else 'OLD_NOT_TAKEN_OUT' end; end if;
          perform set_config('cf.admit_now_english_from', 'policy_replace', true);
          select jsonb_agg(to_jsonb(p)) into v_new from security.admit_now_english_policy_proofs_v1(array[v_course]) p;
          select jsonb_agg(jsonb_build_object('test', l.value->>'test', 'live_overall', l.value->'overall_score', 'live_parts', l.value->'component_scores', 'new_overall', n.value->'overall', 'new_parts', n.value->'components', 'quote', n.value->'quote', 'evidence_id', n.value->'evidence_id',
                   'state', case when n.value is null then 'NOT_IN_POLICY_LEVEL' when n.value->>'reason' = 'SCORE_WITHDRAWN_BEFORE' and (n.value->>'overall')::numeric = (l.value->>'overall_score')::numeric and n.value->'components' = l.value->'component_scores' then 'SAME'
                                 when n.value->>'reason' <> 'ROW_VERIFIED' then n.value->>'reason'
                                 when exists (select 1 from pipeline.admin_control_events e where e.area = 'english' and e.action = 'admit_now_english_policy_put_back' and e.target = l.value->>'id'
                                                 and (e.detail #>> '{before,overall_score}')::numeric is not distinct from (n.value->>'overall')::numeric and e.detail #> '{before,component_scores}' = n.value->'components') then 'PUT_BACK_BEFORE'
                                 when v_own is null and ((n.value->>'overall')::numeric < (l.value->>'overall_score')::numeric
                                      or exists (select 1 from jsonb_each_text(n.value->'components') k where k.value::numeric < coalesce((l.value #>> array['component_scores', k.key])::numeric, (l.value #>> '{component_scores,minimum_each}')::numeric, 0))) then 'NO_OWN_PAGE_SCORE_GOES_DOWN'
                                 else 'CHANGED' end) order by l.value->>'test' <> 'IELTS', l.value->>'test')
            into v_tests from jsonb_array_elements(v_live) l left join jsonb_array_elements(v_new) n on n.value->>'test_code' = l.value->>'test';
          if v_new #>> '{0,test_code}' is null then raise exception 'apol:%', v_new #>> '{0,reason}'; end if;  -- one answer for the whole course
          -- a score that is the same stays; beside it nothing is replaced, because the other tests were set with it
          if not exists (select 1 from jsonb_array_elements(v_tests) z where z.value->>'state' <> 'SAME') then raise exception 'apol:UNCHANGED'; end if;
          if exists (select 1 from jsonb_array_elements(v_tests) z where z.value->>'state' <> 'CHANGED') then
            raise exception 'apol:%', coalesce((select case z.value->>'state' when 'SAME' then 'IELTS_THE_SAME_OTHER_TESTS_DIFFER' else z.value->>'state' end from jsonb_array_elements(v_tests) z where z.value->>'test' = 'IELTS' and z.value->>'state' <> 'CHANGED'), 'OTHER_TESTS_NOT_PROVED'); end if;
          if p_preview then raise exception 'apol:WOULD_REPLACE'; end if;
          v_in := security.admit_now_english_v1(array[v_course], v_reason, false);
          if exists (select 1 from jsonb_array_elements(v_live) l where not exists (select 1 from jsonb_array_elements(v_in->'rows') z where z.value->>'outcome' = 'ADMITTED' and z.value->>'test' = l.value->>'test')) then
            raise exception 'apol:%', coalesce((select (z.value->>'outcome') || ': ' || coalesce(z.value->>'detail', '') from jsonb_array_elements(v_in->'rows') z where z.value->>'outcome' <> 'ADMITTED' limit 1), 'NOT_WRITTEN'); end if;
          -- both feeds once more, for the lowest part of each written score (the writer compares the overall score)
          foreach v_name in array array['website', 'zoho'] loop
            v_feed := case v_name when 'website' then public.website_v3_course(v_key) else public.zoho_v3_course(v_key) end;
            if v_feed is not null and not v_feed ? 'error' and exists (select 1 from jsonb_array_elements(v_in->'rows') z where z.value->>'outcome' = 'ADMITTED' and not exists (select 1 from jsonb_array_elements(v_feed #> '{item,english_requirements}') f
                 where f.value->>'test_code' = z.value->>'test' and (f.value->>'min_overall_score')::numeric = (z.value->>'overall')::numeric and (f.value->>'min_band_score')::numeric = (select min(k.value::numeric) from jsonb_each_text(z.value->'parts') k))) then
              raise exception 'apol:CONSUMER_MISMATCH: the % feed shows %', v_name, left((v_feed #> '{item,english_requirements}')::text, 200); end if;  -- fixed: display width
          end loop;
          v_receipts := (select jsonb_agg(jsonb_build_object('test', z.value->>'test', 'row_id', z.value->>'row_id', 'new_in', z.value->'receipt_id', 'old_out', (select w.value->'receipt_id' from jsonb_array_elements(v_out->'rows') w where w.value->>'row_id' = z.value->>'row_id'), 'feeds', z.value->'feeds'))
                           from jsonb_array_elements(v_in->'rows') z where z.value->>'outcome' = 'ADMITTED');
          v_why := 'REPLACED';
        exception when others then
          get stacked diagnostics v_msg = message_text;
          v_why := case when v_msg like 'apol:%' then split_part(v_msg, ':', 2) else 'WRITE_REFUSED' end; v_receipts := null; if v_msg like 'apol:%' then v_msg := nullif(btrim(split_part(v_msg, ':', 3) || substr(v_msg, length(split_part(v_msg, ':', 1) || split_part(v_msg, ':', 2) || split_part(v_msg, ':', 3)) + 3)), ''); end if;
        end;
      end if;
    exception when others then
      get stacked diagnostics v_msg = message_text; v_why := 'WRITE_REFUSED'; v_receipts := null;
    end;
    perform set_config('cf.admit_now_english_from', v_before, true);
    v_rows := v_rows || jsonb_strip_nulls(jsonb_build_object('course_id', v_course, 'provider_id', v_provider, 'outcome', v_why, 'tests', v_tests, 'receipts', v_receipts, 'detail', coalesce(to_jsonb(left(v_msg, 300)), case when v_why not in ('REPLACED', 'WOULD_REPLACE', 'UNCHANGED') then v_new #> '{0,detail}' end)));  -- fixed: display width
  end loop;
  select coalesce(jsonb_object_agg(s.o, s.n), '{}'::jsonb) into v_counts from (select z.value->>'outcome' o, count(*) n from jsonb_array_elements(v_rows) z group by 1) s;
  return jsonb_build_object('route', 'security.admit_now_english_from_policy_replace_v1', 'preview', p_preview, 'counts', v_counts, 'replaced', coalesce((v_counts->>'REPLACED')::integer, 0), 'rows', v_rows, 'not_reached', to_jsonb(v_left));
end $function$;
comment on function security.admit_now_english_from_policy_replace_v1(uuid[], text, boolean) is 'CF-247 s2332: named courses that show a general English score get the score their university''s policy gives them, old off and new on in one step with two receipts, or nothing changes. Never a person''s value, a locked one or one read from the course''s own page. A preview unless asked to write.';

create function security.admit_now_english_policy_put_back_v1(p_receipt_ids bigint[], p_reason text, p_actor text)
 returns jsonb
 language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2332: undoes one replacement of admit_now_english_from_policy_replace_v1, by the receipt of the new score; the row must still be as that replacement left it. The old score comes from the receipt that took it off
declare v_id bigint; e pipeline.admin_control_events; w pipeline.admin_control_events; q catalogue.course_english_requirements; b jsonb; v_after jsonb; v_why text; v_event bigint; v_rows jsonb := '[]'::jsonb; v_courses uuid[] := '{}'; v_pub jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(btrim(coalesce(p_actor, ''))) < 2 then raise exception 'INVALID_INPUT: name who puts it back' using errcode = '22023'; end if;
  if coalesce(cardinality(p_receipt_ids), 0) = 0 then raise exception 'INVALID_INPUT: name the receipts of the new scores' using errcode = '22023'; end if;
  for v_id in select distinct z from unnest(p_receipt_ids) z where z is not null order by z loop
    v_why := null; v_event := null; v_after := null; e := null; w := null; q := null;
    select * into e from pipeline.admin_control_events a where a.id = v_id and a.area = 'english' and a.action = 'admit_now_english' and a.detail->>'from' = 'english_policy' and a.detail->>'write' = 'replace';
    if e.id is not null then select * into w from pipeline.admin_control_events a where a.area = 'english' and a.action = 'course_english_row_withdraw' and a.target = e.target and a.id < e.id order by a.id desc limit 1; end if;
    if w.id is null then v_why := 'NOT_A_REPLACEMENT_RECEIPT';
    else
      perform pg_advisory_xact_lock(hashtextextended('course_english:' || (e.detail->>'course_id'), 0));
      select * into q from catalogue.course_english_requirements x where x.id = e.target::uuid for update;
      b := w.detail->'before';
      if q.id is null or (to_jsonb(q) - 'notes') is distinct from e.detail->'after' then v_why := 'ROW_CHANGED_SINCE';
      else
        update catalogue.course_english_requirements x set overall_score = (b->>'overall_score')::numeric, component_scores = nullif(b->'component_scores', 'null'::jsonb), score_grade = b->>'score_grade', subtest_grades = nullif(b->'subtest_grades', 'null'::jsonb),
               source_id = (b->>'source_id')::uuid, evidence_id = (b->>'evidence_id')::uuid, confidence = (b->>'confidence')::numeric, source_requirement_key = b->>'source_requirement_key', status = 'active',
               last_verified_at = (b->>'last_verified_at')::timestamptz, valid_from = (b->>'valid_from')::date, valid_to = (b->>'valid_to')::date, notes = b->>'notes'
         where x.id = q.id returning to_jsonb(x) into v_after;
        if v_after is null or v_after->>'status' <> 'active' then v_why := 'HELD_BY_A_LOCK';
        else
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('english', 'admit_now_english_policy_put_back', q.id::text, jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now_english_policy_put_back_v1', 'table', 'catalogue.course_english_requirements', 'row_id', q.id, 'provider_id', e.detail->'provider_id',
                    'course_id', q.course_id, 'write', 'put_back', 'corrects_event', v_id, 'before', to_jsonb(q) - 'notes', 'after', v_after - 'notes', 'reason', btrim(p_reason), 'actor', btrim(p_actor)), auth.uid()) returning id into v_event;
          v_courses := v_courses || q.course_id;
        end if;
      end if;
    end if;
    v_rows := v_rows || jsonb_strip_nulls(jsonb_build_object('receipt_id', v_id, 'row_id', q.id, 'put_back', v_event is not null, 'event_id', v_event, 'why', v_why));
  end loop;
  if cardinality(v_courses) > 0 then v_pub := security.gdam_publish_v1(array(select distinct z from unnest(v_courses) z), 'courses', 'english'); end if;
  return jsonb_build_object('route', 'security.admit_now_english_policy_put_back_v1', 'put_back', cardinality(v_courses), 'rows', v_rows, 'publish', v_pub);
end $function$;
comment on function security.admit_now_english_policy_put_back_v1(bigint[], text, text) is 'CF-247 s2332: puts the old English score back after a replacement by the policy score, by the receipt of the new score; refuses a row that changed since; the score taken back is not written again by itself.';

revoke all on function security.signed_page_text_v1(uuid, text), security.untether_english_policy_keys_v1(uuid), security.untether_english_policy_ref_v1(jsonb, text, jsonb), security.untether_english_policy_shape_v1(jsonb), security.untether_english_policy_answer_v1(jsonb),
  security.english_policy_rule_v1(jsonb, uuid), security.english_entry_pages_v1(uuid, uuid), security.english_policy_readings_v1(uuid[]), security.untether_english_policy_requests_v1(uuid), security.admit_now_english_policy_proofs_v1(uuid[]), security.admit_now_english_from_policy_v1(uuid[], text, boolean),
  security.admit_now_english_add_proofs_v1(uuid[]), security.admit_now_english_add_tests_v1(uuid[], text, boolean),
  security.admit_now_english_from_policy_replace_v1(uuid[], text, boolean), security.admit_now_english_policy_put_back_v1(bigint[], text, text) from public, anon, authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.signed_page_text_v1', 'L2 read', 'Admission', 'The newest page text of exactly the given bytes, tied to its own job, item, result and a confirmed build', 'active', '{}'::text[], 's2332', 'COORD-S1 release 556'),
  ('function', 'security.untether_english_policy_requests_v1', 'L2 read', 'Admission', 'The readings of the operation english_policy one university still needs', 'active', '{}'::text[], 's2332', 'COORD-S1 release 556'),
  ('function', 'security.english_policy_rule_v1', 'L4 admit', 'Admission', 'The one rule of the English block that names a course by title or code', 'active', '{}'::text[], 's2332', 'COORD-S1 release 549'),
  ('function', 'security.english_policy_readings_v1', 'L4 admit', 'Admission', 'The signed readings a policy score of a course rests on', 'active', '{}'::text[], 's2332', 'COORD-S1 release 556'),
  ('function', 'security.admit_now_english_policy_proofs_v1', 'L4 admit', 'Admission', 'Named courses: the English score of the policy, or the reason why not', 'active', '{}'::text[], 's2332', 'COORD-S1 release 549'),
  ('function', 'security.admit_now_english_from_policy_v1', 'L4 admit', 'Admission', 'Named courses: English from the policy copy the switched-on block names', 'active', '{}'::text[], 's2332', 'COORD-S1 release 549'),
  ('function', 'security.admit_now_english_from_policy_replace_v1', 'L4 admit', 'Admission', 'Named courses: the policy score replaces a general one in one step, two receipts', 'active', '{}'::text[], 's2332', 'COORD-S1 release 556'),
  ('function', 'security.admit_now_english_add_tests_v1', 'L4 admit', 'Admission', 'Named courses: an English test the own page prints beside the live ones', 'active', '{}'::text[], 's2332', 'COORD-S1 release 560'),
  ('function', 'security.admit_now_english_policy_put_back_v1', 'L4 admit', 'Admission', 'The old English score back after a policy replacement', 'active', '{}'::text[], 's2332', 'COORD-S1 release 556')
on conflict do nothing;

do $post$
declare r record;
begin
  for r in select p.oid::regprocedure::text f from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security' and p.proname ~ 'english_policy|english_from_policy|english_add_|english_entry_pages|signed_page_text_v1' loop
    if has_function_privilege('anon', r.f, 'execute') or has_function_privilege('authenticated', r.f, 'execute') then raise exception 's2332 read-back: % is open to a caller without the service role', r.f; end if;
  end loop;
  if (select count(*) from pg_proc p where p.oid = 'security.admit_now_english_v1(uuid[],text,boolean)'::regprocedure and p.prosrc like '%admit_now_english_policy_proofs_v1(array[v_course]) where v_policy%' and p.prosrc like '%admit_now_english_add_proofs_v1(array[v_course]) where v_from = ''add''%'
         and p.prosrc like '%admit_now_english_proofs_v1(array[v_course]) where v_from = ''''%') <> 1 then raise exception 's2332 read-back: the writer does not hold the new ways in'; end if;
  if security.untether_op_version_v1('english_policy') is distinct from 1 or security.untether_op_field_v1('english_policy') is distinct from 'english' or security.untether_op_version_v1('entry_clause') is distinct from 1 then
    raise exception 's2332 read-back: the lists do not name this operation beside the others'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2332.cron') then raise exception 's2332 read-back: the active jobs changed'; end if;
end $post$;
