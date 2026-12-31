-- CF-247 s2343 English-ScoreOnNextLine (name: COORD-S1 release 582 section 7): a test's scores printed one below the other are read as one block.
--   Under a line with the test's name and no score: a line that holds only "overall ..." or one skill takes the score on its own line or alone on the next one; a score alone straight under the
--   name is the overall; after it, one line may list the four skills, each with its own score. The block counts only when the overall and all four skills are each named once (OET, which has no
--   overall score, needs its four skills once). A skill named with anything missing, named twice, or named again before the next test: the block is held, and no other statement of the page is
--   taken for that test. Only an overall score there: no block, and the page is read as before.
--   Structure only: no value, no key, no country rule, no list of a university's words. The IELTS reader and the reader of the other tests ask the same function.
-- The container's twin is stackedScores in supabase/functions/coverage-sweep/d74-proof.ts, statement for statement; the database reads by itself until a reader build with it is confirmed.
-- Stands on s2336 (#2734) and s2310 (#2710). Definitions are changed in place, by exact statement; the migration stops if one is not the definition #2710 leaves.
-- G3 untouched. No setting, job, cron or rule value. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: security.ielts_named_block_v2 and security.english_test_named_block_v2, in place
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2343-english-score-next-line-contract.spec.mjs; rolled-back database test supabase/tests/s2343_english_score_next_line.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
declare f record;
begin
  for f in select * from (values
      ('security.ielts_named_block_v2(text,jsonb)', 'a63208fce8c3ceb7976d609b18c3f7f6'),
      ('security.english_test_named_block_v2(text,text,uuid)', 'c4572c92855cbb5b9b23cb0d1d07a7ec')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2343 pre-flight: % is not the definition this change edits', f.sig; end if;
  end loop;
end $pre$;

create or replace function security.english_stacked_scores_v1(p_text text, p_score text, p_next text, p_next_flags text, p_needs_overall boolean, p_alias jsonb)
 returns jsonb language plpgsql stable set search_path to ''
as $function$
-- CF-247 s2343: the scores printed one below the other under a test's name; p_text begins at the name. Null: not this form. Otherwise {complete, overall, vals, quote}. Twin: stackedScores
declare
  skill constant text := '(listening|reading|writing|speaking)';
  tail constant text := '(?:\s+(?:band|score|requirement|required|minimum))*\s*:?';
  own text[]; lines text[]; i int := 2; last int; m text[]; x text; pend text; what text; overall numeric; vals jsonb := '{}'::jsonb; twice boolean := false; broken boolean := false; skilled boolean := false; after text; cut text[];
begin
  own := string_to_array(left(p_text, 500), chr(10));  -- fixed: the words that follow the name (one block)
  if own[1] ~* ('[0-9]|\m(?:overall|listening|reading|writing|speaking)\M') then return null; end if;
  lines := case when p_alias is null then own else string_to_array(security.english_band_aliases_v1(left(p_text, 500), p_alias), chr(10)) end;
  while i <= array_length(lines, 1) loop
    x := regexp_replace(lines[i], '^\s+|\s+$', '', 'g');
    if x = '' then i := i + 1; continue; end if;
    what := null;
    if pend is not null then
      m := regexp_match(x, '^' || p_score || '$');
      if m is null then broken := true; exit; end if;
      what := pend; pend := null;
    else
      m := regexp_match(x, '^(?:minimum\s+)?(?:(overall)|' || skill || ')' || tail || '$', 'i');
      if m is not null then pend := lower(coalesce(m[1], m[2])); skilled := skilled or pend <> 'overall'; i := i + 1; continue; end if;
      m := regexp_match(x, '^(?:minimum\s+)?(?:(overall)|' || skill || ')' || tail || '\s*' || p_score || '$', 'i');
      if m is not null then what := lower(coalesce(m[1], m[2])); m := array[m[3]];
      elsif overall is null and vals = '{}'::jsonb then
        m := regexp_match(x, '^' || p_score || '$');
        if m is not null then what := 'overall'; end if;
      elsif overall is not null and vals = '{}'::jsonb and x ~* ('^(?:with\s+)?(?:' || skill || '\s*:?\s*' || p_score || '\s*(?:[;,]\s*(?:and\s+)?|\mand\s+|$)){4}$') then
        for m in select regexp_matches(x, skill || '\s*:?\s*' || p_score, 'gi') loop
          if vals ? lower(m[1]) then twice := true; end if;
          vals := vals || jsonb_build_object(lower(m[1]), m[2]::numeric);
        end loop;
        last := i; i := i + 1; continue;
      end if;
      if what is null then exit; end if;
    end if;
    if what = 'overall' then
      if overall is not null then twice := true; end if;
      overall := coalesce(overall, m[1]::numeric);
    else
      if vals ? what then twice := true; end if;
      vals := vals || jsonb_build_object(what, m[1]::numeric);
    end if;
    last := i; i := i + 1;
  end loop;
  if (not skilled and vals = '{}'::jsonb) or last is null then return null; end if;
  -- the same test named with a score again before the next test's name (a second scale, a second audience): held
  after := array_to_string(lines[last + 1:], chr(10));
  if p_next is not null then
    cut := regexp_match(after, p_next, p_next_flags);
    if cut is not null and strpos(after, cut[1]) > 0 then after := left(after, strpos(after, cut[1]) - 1); end if;
  end if;
  if (chr(10) || after || chr(10)) ~* ('\n\s*(?:minimum\s+)?(?:overall|' || skill || ')' || tail || '\s*(?:' || p_score || ')?\s*\n') then twice := true; end if;
  return jsonb_build_object('complete', not twice and not broken and pend is null and (overall is not null or not p_needs_overall) and (select count(*) from jsonb_object_keys(vals)) = 4,
                            'overall', overall, 'vals', vals, 'quote', regexp_replace(array_to_string(own[1:last], chr(10)), '\s+$', ''));
end $function$;
revoke all on function security.english_stacked_scores_v1(text, text, text, text, boolean, jsonb) from public, anon, authenticated, service_role;

do $edit$
declare g record; e record; d text;
begin
  for g in select v.sig, jsonb_agg(jsonb_build_object('was', v.was, 'now_is', v.now_is)) edits from (values
    ('security.ielts_named_block_v2(text,jsonb)', $x$    if skip_rx is not null and win ~* ('^IELTS[- ]?' || skip_rx) then continue; end if;
$x$, $x$    if skip_rx is not null and win ~* ('^IELTS[- ]?' || skip_rx) then continue; end if;
    -- CF-247 s2343 English-ScoreOnNextLine: the scores printed one below the other under the name; a block of this form is taken whole or holds the page's reading
    v := security.english_stacked_scores_v1(substr(rest, at), b, end_rx, '', true, alias);
    if v is not null then
      overall := (v->>'overall')::numeric; vals := v->'vals'; shown := security.english_speakers_shown_v1(v->>'quote');
      select min(value::numeric) into lowest from jsonb_each_text(vals);
      if (v->>'complete')::boolean and overall between 4 and 9 and lowest >= 4 and lowest <= overall then
        return jsonb_build_object('complete', true, 'overall', overall, 'lowest', lowest, 'quote', shown) || vals;
      end if;
      return jsonb_build_object('complete', false, 'reason', 'IELTS_BLOCK_INCOMPLETE', 'overall', overall, 'quote', shown, 'named', vals);
    end if;
$x$),
    ('security.english_test_named_block_v2(text,text,uuid)', $x$    if skip_rx is not null and substr(win, len + 1) ~* ('^\s+' || skip_rx || '\M') then continue; end if;
$x$, $x$    if skip_rx is not null and substr(win, len + 1) ~* ('^\s+' || skip_rx || '\M') then continue; end if;
    -- CF-247 s2343 English-ScoreOnNextLine: as for IELTS; OET prints no overall score
    v := security.english_stacked_scores_v1(substr(t, pos), n, nxt, 'i', upper(p_test) <> 'OET', alias);
    if v is not null then
      return jsonb_build_object('test', upper(p_test), 'complete', (v->>'complete')::boolean, 'overall', (v->>'overall')::numeric, 'quote', security.english_speakers_shown_v1(v->>'quote'))
             || case when (v->>'complete')::boolean then v->'vals' else jsonb_build_object('named', v->'vals') end;
    end if;
$x$),
    ('security.english_test_named_block_v2(text,text,uuid)', $x$  wrest text;  -- window fence
$x$, $x$  wrest text;  -- window fence
  v jsonb;  -- CF-247 s2343
$x$)
    ) v(sig, was, now_is) group by v.sig loop  -- one new definition for each function, after all its statements are changed
    d := pg_get_functiondef(g.sig::regprocedure);
    for e in select x->>'was' was, x->>'now_is' now_is from jsonb_array_elements(g.edits) x loop
      if (length(d) - length(replace(d, e.was, ''))) <> length(e.was) then raise exception 's2343: a statement to change is not found exactly once in %: %', g.sig, left(e.was, 80); end if;
      d := replace(d, e.was, e.now_is);
    end loop;
    execute d;
  end loop;
end $edit$;

do $post$
declare f record;
begin
  for f in select * from (values
      ('security.ielts_named_block_v2(text,jsonb)', 'b9868fdb5b70fb7cf76cf2aebf57e783'),
      ('security.english_test_named_block_v2(text,text,uuid)', '711b92e103c17ef13fdf0a59c9809a0d')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2343 read-back: % is not the definition of this change', f.sig; end if;
  end loop;
end $post$;
