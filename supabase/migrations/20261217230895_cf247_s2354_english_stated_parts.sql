-- CF-247 s2354 English-OverallWithStatedParts (named by COORD-S1, release 634; author lane S1-Build-2; S1-Build numbers, merges and deploys). Database, with the reader's twin. Generic engine: no university,
-- address, course, score or stop word is written here.
--   Some pages state an overall score and the minimum of one skill only ("overall 6.5, writing 6.0"). Until now such a page was held, because all four skills were wanted. Now it gives exactly what it states:
--   the overall score and the skills it names. The other skills stay empty and are never filled from anything.
--   Off unless a university's own rule english.stated_part_stop_words is set: the words which, in the same statement, say that more is asked than the reader has read ("other bands"). No row: as today.
--   Held as before: a value for every skill beside the named one; a skill named without a score, or named further on before the next test; any number that is neither the overall score nor a named skill's (a range,
--   a second scale, a second column); two statements of the test that differ; and, behind the statement up to the next test's name, a stop word, a score that stands alone, or a number beside a word such as band or
--   component ("No band below 5.5" as the next sentence). A statement with all four skills always comes first.
--   The write gate for PTE and TOEFL, which wants four skills, asks the stored copy the same question and lets exactly those scores through; so do the English proofs. Nothing else passes with fewer than four.
--   The feeds already show such rows (the skills not stated are null); neither feed's code changes.
-- The reader's twin is supabase/functions/coverage-sweep/d74-proof.ts; the database reads by itself until a reader build with it is confirmed. A rules object carries the new part only where the rule is set, so no
-- snapshot and no fingerprint changes by this file.
-- Definitions are changed in place, by exact statement; the migration stops if one is not the definition read on 31 Dec 2026 (live head 20261217230892).
-- G3 untouched. No setting, job, cron or rule value. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: seven functions in place, named in the pre-flight below
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2354-english-stated-parts-contract.spec.mjs; rolled-back database test supabase/tests/s2354_english_stated_parts.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
declare f record;
begin
  for f in select * from (values
      ('security.english_block_forms_v1(uuid,jsonb)', '666bbc17b315637ffa4eeaedf3cebabd'),
      ('security.ielts_named_block_v2(text,jsonb)', 'f40db45e127932fbb32d68648348b34e'),
      ('security.english_test_named_block_v2(text,text,uuid)', '65414beb7480593b65690c1fa30d8c26'),
      ('security.d74_english_proofs_v2(uuid,uuid,integer)', 'ed74e92ee7c15153f8567fcc3de70002'),
      ('security.d74_english_test_proofs_v1(uuid,uuid,integer)', '9c94b9e2ee74a9976a86192120e22e5b'),
      ('security.admit_now_english_page_proofs_v1(uuid[],uuid)', 'b58a1f14f83299c3d8bb73e64822269e'),
      ('security.gate_english_bands_tg()', 'c7b22c5a8dfb97c806a5b84a50a0628d')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2354 pre-flight: % is not the definition this change edits', f.sig; end if;
  end loop;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('english', 'stated_part_stop_words', 'Words that stop a score with only some skills',
  'Setting this key lets the reader take a statement with an overall score and only some skills ("overall 6.5, writing 6.0") exactly as printed; the other skills stay empty. The entries are regular expressions (case ignored, whole words) for words which, in the same statement, say that more is asked than those skills ("other bands"): such a statement is held. Read for IELTS and the other tests. Use (?: ) groups only. No row: all four skills are wanted.',
  'regex_list', null::jsonb, 0, 'patterns', 'security.ielts_named_block_v2, security.english_test_named_block_v2, d74-proof.ts', true, 628, 'CF-247 s2354 (COORD-S1 release 634)')
on conflict (field, rule_key) do nothing;

create function security.english_stated_parts_ok_v1(p_words text, p_overall numeric, p_vals jsonb, p_stop text, p_more boolean)
 returns boolean language sql immutable set search_path to ''
as $function$
  -- CF-247 s2354 English-OverallWithStatedParts: may this statement stand with the skills it names and no others? One to three skills, each named one with its own score; no every-skill value and no skill named
  -- further on before the next test (p_more); none of the university's stop words; and no number but the overall score and those skills' own, so a range, a second scale or a second column holds. Twin: statedPartsOk in d74-proof.ts
  select p_stop is not null and p_overall is not null and p_more is false and (select count(*) from jsonb_object_keys(p_vals)) between 1 and 3
     and not exists (select 1 from regexp_matches(p_words, '\m(listening|reading|writing|speaking)\M', 'gi') w(x) where not p_vals ? lower(w.x[1]))
     and p_words !~* ('\m' || p_stop || '\M')
     and (select count(*) from regexp_matches(p_words, '[0-9]+(?:[.][0-9]+)?', 'g')) <= 1 + (select count(*) from jsonb_object_keys(p_vals))
     and not exists (select 1 from regexp_matches(p_words, '[0-9]+(?:[.][0-9]+)?', 'g') n(x) where n.x[1]::numeric <> p_overall and not exists (select 1 from jsonb_each_text(p_vals) v where v.value::numeric = n.x[1]::numeric))
$function$;

create function security.english_more_asked_v1(p_near text, p_rest text, p_stop text, p_score text, p_loose text)
 returns boolean language sql immutable set search_path to ''
as $function$
  -- CF-247 s2354 (S1-Acceptance, 31 Dec 2026 16:52): do the words behind a statement, up to the next test's name, ask for more than it says? Near (the block's window): a stop word, or a score that stands alone.
  -- Anywhere up to the next test's name (p_rest): a word for a skill's score beside a number, on one line. Twin: moreAsked in d74-proof.ts
  select coalesce(p_near ~* ('\m' || p_stop || '\M'), false) or coalesce(p_near ~ p_loose, false)
      or coalesce(p_rest ~* ('\m(band|component|section|sub-?score|score|sub-?test|skill)s?\M[^0-9\n]{0,40}' || p_score || '|' || p_score || '[^0-9\n]{0,40}\m(band|component|section|sub-?score|score|sub-?test|skill)s?\M'), false)
$function$;

create function security.english_stated_parts_pick_v1(p_seen jsonb)
 returns jsonb language sql immutable set search_path to ''
as $function$
  -- CF-247 s2354: the statement of a page that stands with some skills only, or null. p_seen: every statement of the test on the page, in its order. Another one with another overall score, other skills or words
  -- about the skills leaves it in doubt: null. A bare repeat of the same overall score does not. Twin: statedPartsPick in d74-proof.ts
  select jsonb_build_object('complete', true, 'stated_only', true, 'overall', f.s->'overall', 'lowest', (select min(v.value::numeric) from jsonb_each_text(f.s->'vals') v), 'quote', f.s->'quote') || (f.s->'vals')
    from (select x.value s from jsonb_array_elements(p_seen) with ordinality x(value, o) where x.value->'ok' = 'true'::jsonb order by x.o limit 1) f
   where not exists (select 1 from jsonb_array_elements(p_seen) z(value)
                      where not (z.value->'ok' is not distinct from 'true'::jsonb and z.value->'overall' = f.s->'overall' and z.value->'vals' = f.s->'vals')
                        and not (z.value->'words' is not distinct from 'false'::jsonb and z.value->'overall' is not distinct from f.s->'overall'))
$function$;

create function security.english_stated_parts_proved_v1(p_course uuid, p_evidence uuid, p_test text, p_overall numeric, p_parts jsonb)
 returns boolean language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2354: does this stored copy state exactly this overall score and exactly these one to three skills, by the university's own rule english.stated_part_stop_words? Asked by the English proofs and by the
-- write gate, which otherwise want four skills. False without the rule, without a reading of the copy's own bytes, or with any difference
declare v_provider uuid; v_text text; b jsonb;
begin
  if p_course is null or p_evidence is null or p_overall is null or jsonb_typeof(p_parts) is distinct from 'object' or (select count(*) from jsonb_object_keys(p_parts)) not between 1 and 3 then return false; end if;
  select c.provider_id into v_provider from catalogue.courses c where c.id = p_course;
  if v_provider is null or security.english_block_forms_v1(v_provider)->>'stated_stop' is null then return false; end if;
  select r.output->>'text' into v_text from pipeline.evidence_artifacts e join pipeline.reader_job_results r on r.evidence_id = e.id and r.evidence_sha256 = e.content_hash and r.route = 'page_text_v1' and r.status = 'ok'
     and nullif(r.output->>'text', '') is not null where e.id = p_evidence order by r.recorded_at desc limit 1;
  if v_text is null then return false; end if;
  b := case when p_test = 'IELTS' then security.ielts_named_block_v2(v_text, security.ielts_block_rules_v2(v_provider)) else security.english_test_named_block_v2(v_text, p_test, v_provider) end;
  return coalesce(b->'stated_only' = 'true'::jsonb and (b->>'overall')::numeric = p_overall
    and (select jsonb_object_agg(k.key, k.value) from jsonb_each(b) k where k.key in ('listening', 'reading', 'writing', 'speaking')) = p_parts, false);
end $function$;

do $grants$
declare f text;
begin
  for f in select v.sig from (values ('security.english_more_asked_v1(text,text,text,text,text)'), ('security.english_stated_parts_ok_v1(text,numeric,jsonb,text,boolean)'), ('security.english_stated_parts_pick_v1(jsonb)'), ('security.english_stated_parts_proved_v1(uuid,uuid,text,numeric,jsonb)')) v(sig) loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f);
  end loop;
end $grants$;

do $edit$
declare e record; d text;
begin
  for e in select * from (values
    ('security.english_block_forms_v1(uuid,jsonb)', $x$('alias', 'band_alias_words', 'pairs')) k(part$x$,
      $x$('alias', 'band_alias_words', 'pairs'),
                   ('stated_stop', 'stated_part_stop_words', 'list')) k(part$x$),
    ('security.english_block_forms_v1(uuid,jsonb)', $x$  -- band_alias_words as {word: skill}); p_mapping$x$,
      $x$  -- band_alias_words as {word: skill}; CF-247 s2354: stated_stop, english.stated_part_stop_words); p_mapping$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$  lead_rx text; owner_rx text; pre text; lm text[]; lead_txt text;$x$,
      $x$  stop_rx text; seen jsonb := '[]'::jsonb; said boolean;  -- CF-247 s2354
  lead_rx text; owner_rx text; pre text; lm text[]; lead_txt text;$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$  rest := security.english_speakers_masked_v1(rest);
$x$,
      $x$  stop_rx := p_rules->>'stated_stop';  -- CF-247 s2354: absent unless english.stated_part_stop_words is set
  rest := security.english_speakers_masked_v1(rest);
$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$    continue when m is null;
    overall := m[1]::numeric;
$x$,
      $x$    -- CF-247 s2354: a statement that names a skill and no overall score leaves the page's other statement in doubt
    if m is null and stop_rx is not null and win ~* ('\m' || comp || '\M') and win ~ '[0-9]' then seen := seen || jsonb_build_object('words', true); end if;
    continue when m is null;
    overall := m[1]::numeric;
$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$    if m is not null then uniform := m[1]::numeric; end if;
$x$,
      $x$    if m is not null then uniform := m[1]::numeric; end if;
    said := uniform is not null;  -- CF-247 s2354
$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$    if (select count(*) from jsonb_object_keys(vals)) = 4 then
$x$,
      $x$    if stop_rx is not null then  -- CF-247 s2354 English-OverallWithStatedParts
      seen := seen || jsonb_build_object('overall', overall, 'vals', vals, 'quote', security.english_speakers_shown_v1(coalesce(lead_txt, '') || shown), 'words', win ~* '\m(listening|reading|writing|speaking|band|component|section|sub-?test|skill)s?\M',
                                         'ok', security.english_stated_parts_ok_v1(coalesce(lead_txt, '') || win, overall, vals, stop_rx, said or tail ~* ('\m' || comp || '\M') or cont ~* ('\m' || comp || '\M') or after_win ~* ('\m' || comp || '\M')
                                           or security.english_later_band_holds_v1(case when regexp_instr(wrest, end_rx) > 0 then left(wrest, regexp_instr(wrest, end_rx) - 1) else wrest end, end_rx, 'IELTS', '')
                                           or security.english_more_asked_v1(concat_ws(chr(10), tail, cont, after_win), case when regexp_instr(wrest, end_rx) > 0 then left(wrest, regexp_instr(wrest, end_rx) - 1) else wrest end, stop_rx, b, '(?<![0-9.])[4-9][.][05](?![0-9])')));
    end if;
    if (select count(*) from jsonb_object_keys(vals)) = 4 then
$x$),
    ('security.ielts_named_block_v2(text,jsonb)', $x$  return partial;
end $x$,
      $x$  return coalesce(security.english_stated_parts_pick_v1(seen), partial);  -- CF-247 s2354
end $x$),
    ('security.english_test_named_block_v2(text,text,uuid)', $x$  alias jsonb := security.english_block_forms_v1(p_provider)->'alias'; shown text;$x$,
      $x$  forms jsonb := security.english_block_forms_v1(p_provider); stop_rx text := forms->>'stated_stop'; seen jsonb := '[]'::jsonb; said boolean;  -- CF-247 s2354
  alias jsonb := forms->'alias'; shown text;$x$),
    ('security.english_test_named_block_v2(text,text,uuid)', $x$    if m is not null then uniform := m[1]::numeric; end if;
$x$,
      $x$    if m is not null then uniform := m[1]::numeric; end if;
    said := uniform is not null;  -- CF-247 s2354
$x$),
    ('security.english_test_named_block_v2(text,text,uuid)', $x$    if (select count(*) from jsonb_object_keys(vals)) = 4 and (overall$x$,
      $x$    if stop_rx is not null then  -- CF-247 s2354 English-OverallWithStatedParts
      seen := seen || jsonb_build_object('overall', overall, 'vals', vals, 'quote', security.english_speakers_shown_v1(coalesce(lead_txt, '') || shown), 'words', overall is null or vals <> '{}'::jsonb or win ~* ('\m' || comp || '\M'),
                                         'ok', security.english_stated_parts_ok_v1(coalesce(lead_txt, '') || ' ' || substr(win, len + 1), overall, vals, stop_rx, said or tailp ~* ('\m' || comp || '\M') or nextp ~* ('\m' || comp || '\M') or afterp ~* ('\m' || comp || '\M')
                                           or security.english_later_band_holds_v1(case when regexp_instr(wrest, nxt, 1, 1, 0, 'i') > 0 then left(wrest, regexp_instr(wrest, nxt, 1, 1, 0, 'i') - 1) else wrest end, nxt, p_test, 'i')
                                           or security.english_more_asked_v1(concat_ws(chr(10), tailp, nextp, afterp), case when regexp_instr(wrest, nxt, 1, 1, 0, 'i') > 0 then left(wrest, regexp_instr(wrest, nxt, 1, 1, 0, 'i') - 1) else wrest end, stop_rx, n, '(?<![0-9.,$])[0-9]{2,3}(?![0-9.,])')));
    end if;
    if (select count(*) from jsonb_object_keys(vals)) = 4 and (overall$x$),
    ('security.english_test_named_block_v2(text,text,uuid)', $x$  return partial;
end $x$,
      $x$  return coalesce(jsonb_build_object('test', upper(p_test)) || security.english_stated_parts_pick_v1(seen), partial);  -- CF-247 s2354
end $x$),
    ('security.d74_english_proofs_v2(uuid,uuid,integer)', $x$case r.source when 'block' then jsonb_build_object('listening',(r.block->>'listening')::numeric,'reading',(r.block->>'reading')::numeric,
          'writing',(r.block->>'writing')::numeric,'speaking',(r.block->>'speaking')::numeric)
$x$,
      $x$case r.source when 'block' then jsonb_strip_nulls(jsonb_build_object('listening',(r.block->>'listening')::numeric,'reading',(r.block->>'reading')::numeric,
          'writing',(r.block->>'writing')::numeric,'speaking',(r.block->>'speaking')::numeric))  -- CF-247 s2354: a skill the page does not state is no key
$x$),
    ('security.d74_english_test_proofs_v1(uuid,uuid,integer)', $x$then jsonb_build_object('listening', (x.block->>'listening')::numeric, 'reading', (x.block->>'reading')::numeric,
        'writing', (x.block->>'writing')::numeric, 'speaking', (x.block->>'speaking')::numeric) end comps$x$,
      $x$then jsonb_strip_nulls(jsonb_build_object('listening', (x.block->>'listening')::numeric, 'reading', (x.block->>'reading')::numeric,
        'writing', (x.block->>'writing')::numeric, 'speaking', (x.block->>'speaking')::numeric)) end comps  -- CF-247 s2354: a skill the page does not state is no key
     $x$),
    ('security.admit_now_english_page_proofs_v1(uuid[],uuid)', $x$        when jsonb_typeof(t.comps) is distinct from 'object' or (select count(*) filter (where b.value ~ v_part) from jsonb_each_text(t.comps) b) <> 4 or (select count(*) from jsonb_object_keys(t.comps)) <> 4  -- fixed: the four parts of every test
             or (t.ov is null and t.code <> 'OET') then 'FOUR_PARTS_NOT_PROVED'$x$,
      $x$        -- CF-247 s2354: or the page states an overall score and some skills only, by the university's own rule, and these are exactly the ones
        when not security.english_stated_parts_proved_v1(r.id, r.ev, t.code, t.ov, t.comps) and (jsonb_typeof(t.comps) is distinct from 'object' or (select count(*) filter (where b.value ~ v_part) from jsonb_each_text(t.comps) b) <> 4 or (select count(*) from jsonb_object_keys(t.comps)) <> 4  -- fixed: the four parts of every test
             or (t.ov is null and t.code <> 'OET')) then 'FOUR_PARTS_NOT_PROVED'$x$),
    ('security.gate_english_bands_tg()', $x$  if new.overall_score is not null and (v_bands = 4 or v_cs ? 'minimum_each') then return new; end if;
$x$,
      $x$  if new.overall_score is not null and (v_bands = 4 or v_cs ? 'minimum_each') then return new; end if;
  if security.english_stated_parts_proved_v1(new.course_id, new.evidence_id, v_code, new.overall_score, v_cs) then return new; end if;  -- CF-247 s2354: the page states these skills and no others
$x$)
    ) v(sig, was, now_is) loop
    d := pg_get_functiondef(e.sig::regprocedure);
    if (length(d) - length(replace(d, e.was, ''))) <> length(e.was) then raise exception 's2354: a statement to change is not found exactly once in %: %', e.sig, left(e.was, 80); end if;
    execute replace(d, e.was, e.now_is);
  end loop;
end $edit$;

do $post$
declare f record;
begin
  for f in select * from (values
      ('security.english_block_forms_v1(uuid,jsonb)', '7cd2d55478c7f32f92af28f0f5c27366'),
      ('security.ielts_named_block_v2(text,jsonb)', 'cb411f3239d2740813d7524f94e634ba'),
      ('security.english_test_named_block_v2(text,text,uuid)', 'c4572c92855cbb5b9b23cb0d1d07a7ec'),
      ('security.d74_english_proofs_v2(uuid,uuid,integer)', '78a424491607f6c3da4c981f767a1788'),
      ('security.d74_english_test_proofs_v1(uuid,uuid,integer)', '07d8e5ac338a3713f38578101c55faed'),
      ('security.admit_now_english_page_proofs_v1(uuid[],uuid)', 'c376d115b264ddc831cc942dd425a612'),
      ('security.gate_english_bands_tg()', '123d0b74a395dd24b5ba829d65e38faa'),
      ('security.english_more_asked_v1(text,text,text,text,text)', 'cb3a2e11268c3f0c534926d29ae037cf'),
      ('security.english_stated_parts_ok_v1(text,numeric,jsonb,text,boolean)', '7f8b3ccd8c083f3fedfae81e910c8c34'),
      ('security.english_stated_parts_pick_v1(jsonb)', 'e6a4db650c289964e5e9098038c6d663'),
      ('security.english_stated_parts_proved_v1(uuid,uuid,text,numeric,jsonb)', 'cc2d42bf702f11222b044ec5e969bb28')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2354 read-back: % is not the definition of this change', f.sig; end if;
    if (f.sig like 'security.english\_stated%' or f.sig like 'security.english\_more%') and (has_function_privilege('anon', f.sig, 'execute') or has_function_privilege('authenticated', f.sig, 'execute') or has_function_privilege('service_role', f.sig, 'execute')) then raise exception 's2354 read-back: % is open to callers', f.sig; end if;
  end loop;
  if not exists (select 1 from pipeline.reader_rule_keys k where k.field = 'english' and k.rule_key = 'stated_part_stop_words') then raise exception 's2354 read-back: the rule key is missing'; end if;
  if exists (select 1 from pipeline.reader_rules x where x.field = 'english' and x.rule_key = 'stated_part_stop_words') then raise exception 's2354 read-back: the new key holds a value'; end if;
end $post$;
