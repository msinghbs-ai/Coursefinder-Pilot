-- CF-247 PR-B item B3 (9 Dec 2026, S2-Build; COORD-20261209-020 and -023; PR-B approved by name by the Platform Admin 9 Dec 17:45 AEDT).
-- The English band-group block. The two named-block readers (security.ielts_named_block_v1 and security.english_test_named_block_v1) read a
-- score given for a list of bands ("7.0 in each of the three components of listening, reading and speaking"; "58 in the listening and writing
-- components") with the wording and the list connectors written into code. Both are now reader rules: english.ielts_band_group_patterns and
-- english.test_band_group_patterns (the words between the score {n} and the list) and english.band_list_connectors (what joins two band names).
-- Today's behaviour is the values COORD sets as global rows before this deploys; S1-Build's closed #2153 (lists joined by "&", and "N in
-- <band> & <band>") becomes two more rule values, not code. No row: no band list is read (a block naming bands only by list stays incomplete).
-- The patterns are fragments: they use (?: ) groups only, so the score stays the first capture and the list the second.
-- Both readers now read rule rows, so they become STABLE (they were IMMUTABLE); no index, default or generated column uses them.
-- Guards: each live body is md5-checked and each edit point must be found exactly once. G1: no job. G2: no operational value. G3: no consumer
-- object. No spend. No catalogue value. Nothing is dropped or deleted.
-- Replaces: security.ielts_named_block_v1 (prosrc md5 8738f9e57a24b4400952215247172352), security.english_test_named_block_v1 (acfef18bce4b1092f0d3205880f01b62):
--   the written-in band-list wording gives way to the three english band-group rules; and (PR-B B7) the written-in test labels, block-end
--   names and skip words give way to the english label rules
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $do$
declare
  e record; v_def text; v_new text; i int;
begin
  for e in select * from (values
    ('security.ielts_named_block_v1(text)', '8738f9e57a24b4400952215247172352', 'ielts_band_group_patterns', 'b',
      array[
        $o$ IMMUTABLE
$o$,
        $o$  vals jsonb; c text; partial jsonb; lowest numeric; k text; lines text[]; i int;
$o$,
        $o$begin
  loop
    pos := strpos(substr(rest, at + 1), 'IELTS');$o$,
        $o$    for m in select regexp_matches(win, b || '\s+in\s+each\s+of\s+the\s+(?:two|three|four)\s+components?\s+of\s+((?:listening|reading|writing|speaking)(?:\s*,\s*(?:and\s+)?|\s+and\s+)(?:listening|reading|writing|speaking)(?:(?:\s*,\s*(?:and\s+)?|\s+and\s+)(?:listening|reading|writing|speaking))*)', 'gi') loop$o$],
      array[
        $n$ STABLE
$n$,
        $n$  vals jsonb; c text; partial jsonb; lowest numeric; k text; lines text[]; i int;
  groups text[]; conn text; cnc constant text := '(?:listening|reading|writing|speaking)';  -- PR-B B3: band-group wording from reader rules
$n$,
        $n$begin
  select array_agg(x order by o) into groups from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(null, 'english', 'ielts_band_group_patterns', null)) = 'array'
    then security.reader_rule_v1(null, 'english', 'ielts_band_group_patterns', null) else '[]'::jsonb end) with ordinality t(x, o);
  conn := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'band_list_connectors', null), 'alternation');
  loop
    pos := strpos(substr(rest, at + 1), 'IELTS');$n$,
        $n$    for m in select regexp_matches(win, replace(g, '{n}', b) || '(' || cnc || '(?:' || conn || cnc || ')+)', 'gi') from unnest(groups) g where conn is not null loop$n$]),
    ('security.english_test_named_block_v1(text,text)', 'acfef18bce4b1092f0d3205880f01b62', 'test_band_group_patterns', 'n',
      array[
        $o$ IMMUTABLE
$o$,
        $o$  c text; k text; partial jsonb; cut int;
$o$,
        $o$  if lab is null then return null; end if;
$o$,
        $o$    for m in select regexp_matches(win, n || '\s+(?:in|for)\s+(?:the\s+|each\s+of\s+(?:the\s+)?)?((?:listening|reading|writing|speaking)(?:(?:\s*,\s*(?:and\s+)?|\s+and\s+)(?:listening|reading|writing|speaking))+)', 'gi') loop$o$],
      array[
        $n$ STABLE
$n$,
        $n$  c text; k text; partial jsonb; cut int;
  groups text[]; conn text; cnc constant text := '(?:listening|reading|writing|speaking)';  -- PR-B B3: band-group wording from reader rules
$n$,
        $n$  if lab is null then return null; end if;
  select array_agg(x order by o) into groups from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(null, 'english', 'test_band_group_patterns', null)) = 'array'
    then security.reader_rule_v1(null, 'english', 'test_band_group_patterns', null) else '[]'::jsonb end) with ordinality t(x, o);
  conn := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'band_list_connectors', null), 'alternation');
$n$,
        $n$    for m in select regexp_matches(win, replace(g, '{n}', n) || '(' || cnc || '(?:' || conn || cnc || ')+)', 'gi') from unnest(groups) g where conn is not null loop$n$])
  ) x(sig, md, rule_key, score_var, olds, news)
  loop
    if (select md5(prosrc) from pg_proc where oid = e.sig::regprocedure) <> e.md then
      raise exception 'B3: % is not the expected live body', e.sig;
    end if;
    v_def := pg_get_functiondef(e.sig::regprocedure);
    for i in 1 .. array_length(e.olds, 1) loop
      if (length(v_def) - length(replace(v_def, e.olds[i], ''))) / length(e.olds[i]) <> 1 then
        raise exception 'B3: edit point % of % is not found exactly once', i, e.sig;
      end if;
      v_def := replace(v_def, e.olds[i], e.news[i]);
    end loop;
    execute v_def;
    if position('''' || e.rule_key || '''' in (select prosrc from pg_proc where oid = e.sig::regprocedure)) = 0
       or (select provolatile from pg_proc where oid = e.sig::regprocedure) <> 's' then
      raise exception 'B3: edit not applied to %', e.sig;
    end if;
  end loop;
end
$do$;

-- PR-B B7 (in this file so the rolled-back dry run, which runs each file alone, sees the B3 change it edits): the named-block readers'
-- test labels, block-end names and skip words from the english reader rules registered by 20261214020500.
do $do$
declare
  e record; v_def text; i int;
begin
  for e in select * from (values
    ('security.ielts_named_block_v1(text)', 'PR-B B3: band-group wording from reader rules',
      array[
        $o$  groups text[]; conn text; cnc constant text := '(?:listening|reading|writing|speaking)';  -- PR-B B3: band-group wording from reader rules
$o$,
        $o$  conn := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'band_list_connectors', null), 'alternation');
$o$,
        $o$    if win ~* '^IELTS[- ]?(Life Skills|UKVI General|General Training|One Skill|test|centre|preparation|course)' then continue; end if;$o$,
        $o$    m := regexp_match(substr(win, 6), '\m(TOEFL|PTE|Pearson|Cambridge|Duolingo|OET|C1 Advanced|CAE)\M');$o$],
      array[
        $n$  groups text[]; conn text; cnc constant text := '(?:listening|reading|writing|speaking)';  -- PR-B B3: band-group wording from reader rules
  skip_rx text; end_rx text;  -- PR-B B7: skip words and block-end test names from reader rules
$n$,
        $n$  conn := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'band_list_connectors', null), 'alternation');
  skip_rx := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'ielts_label_skip_patterns', null), 'alternation');
  end_rx := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'ielts_block_end_names', null), 'words');
$n$,
        $n$    if skip_rx is not null and win ~* ('^IELTS[- ]?' || skip_rx) then continue; end if;$n$,
        $n$    m := case when end_rx is null then null else regexp_match(substr(win, 6), end_rx) end;$n$]),
    ('security.english_test_named_block_v1(text,text)', 'PR-B B3: band-group wording from reader rules',
      array[
        $o$  lab text := case upper(p_test) when 'PTE' then '(?:\mPTE\M|\mPearson Test of English\M)(?:\s+Academic)?'
                                 when 'TOEFL_IBT' then '\mTOEFL(?:\s*[-]?\s*iBT\M|\s+Internet[- ]based(?:\s+Test)?)?'
                                 when 'OET' then '(?:\mOET\M|\mOccupational English Test\M)' end;$o$,
        $o$  nxt constant text := '\m(IELTS|TOEFL|PTE|Pearson|Cambridge|C1 Advanced|CAE|Duolingo|OET|Occupational English)\M';$o$,
        $o$  groups text[]; conn text; cnc constant text := '(?:listening|reading|writing|speaking)';  -- PR-B B3: band-group wording from reader rules
$o$,
        $o$    if substr(win, len + 1) ~* '^\s+(?:preparation|course|centre|test centre|Essentials|Core|Home)\M' then continue; end if;$o$],
      array[
        $n$  lab text := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'block_label_patterns_' || lower(p_test), null), 'alternation');  -- PR-B B7$n$,
        $n$  nxt constant text := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'test_block_end_names', null), 'words');  -- PR-B B7$n$,
        $n$  groups text[]; conn text; cnc constant text := '(?:listening|reading|writing|speaking)';  -- PR-B B3: band-group wording from reader rules
  skip_rx text := security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'test_label_skip_patterns', null), 'alternation');  -- PR-B B7
$n$,
        $n$    if skip_rx is not null and substr(win, len + 1) ~* ('^\s+' || skip_rx || '\M') then continue; end if;$n$])
  ) x(sig, marker, olds, news)
  loop
    if position(e.marker in (select prosrc from pg_proc where oid = e.sig::regprocedure)) = 0 then
      raise exception 'B7: % does not carry the B3 change (20261214020200 must run first)', e.sig;
    end if;
    v_def := pg_get_functiondef(e.sig::regprocedure);
    for i in 1 .. array_length(e.olds, 1) loop
      if (length(v_def) - length(replace(v_def, e.olds[i], ''))) / length(e.olds[i]) <> 1 then
        raise exception 'B7: edit point % of % is not found exactly once', i, e.sig;
      end if;
      v_def := replace(v_def, e.olds[i], e.news[i]);
    end loop;
    execute v_def;
    if position('PR-B B7' in (select prosrc from pg_proc where oid = e.sig::regprocedure)) = 0 then
      raise exception 'B7: edit not applied to %', e.sig;
    end if;
  end loop;
end
$do$;
