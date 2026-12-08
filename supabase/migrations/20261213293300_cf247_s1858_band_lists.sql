-- CF-247 s1858 (S1-Build, 8 Dec 2026; S1ENG-20261208-078, a defect in s1843 per_band): a value given for a LIST of named bands was not read.
--   VU 042907J Master of Counselling prints "IELTS (or equivalent): Overall score of 7.0 (with no band less than 6.5 in Reading & Writing and
--   7.5 in Speaking & Listening)". security.ielts_named_block_v1 read only "the" single band ("6.5 in the writing band") and the list form
--   "in each of the three components of ...", so the every-band rule "no band less than 6.5" filled all four with 6.5: R/W/S/L 6.5. The page
--   says R 6.5, W 6.5, S 7.5, L 7.5. Caught by S1-English-Entry's preview before any batch ran; nothing wrong was written.
--   1. security.ielts_named_block_v1 (prosrc md5 8738f9e57a24b4400952215247172352): "N in <band> & <band>", "N in <band>, <band> and <band>"
--      gives N to each band listed, before the every-band rule fills what is still missing.
--   2. security.english_test_named_block_v1 (prosrc md5 acfef18bce4b1092f0d3205880f01b62, PTE, TOEFL iBT, OET): its band lists accept "&" too.
--   Live on deploy. The read-back checks 042907J's wording and VU 080229E's (unchanged: R/L/S 7.0, W 6.5).
-- Replaces: security.ielts_named_block_v1 and security.english_test_named_block_v1 as live on 8 Dec 2026 (band lists).
-- Retires: nothing.
-- G1: no job. G2: no value. G3: no consumer object. Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $e$
declare v_def text; e record;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.ielts_named_block_v1(text)'::regprocedure) <> '8738f9e57a24b4400952215247172352' then
    raise exception 's1858 pre-check: security.ielts_named_block_v1 is not the body this change was written for';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.english_test_named_block_v1(text,text)'::regprocedure) <> 'acfef18bce4b1092f0d3205880f01b62' then
    raise exception 's1858 pre-check: security.english_test_named_block_v1 is not the body this change was written for';
  end if;

  v_def := pg_get_functiondef('security.ielts_named_block_v1(text)'::regprocedure);
  for e in select * from (values
    (1, $a$    -- "6.5 in the writing component", "Writing 6.0", "listening: 6.5", "reading of 6"$a$,
        $a$    -- s1858 (S1ENG-078): a value for a list of bands ("6.5 in Reading & Writing and 7.5 in Speaking & Listening", "7.0 in reading, listening and speaking")
    for m in select regexp_matches(win, b || '\s+in\s+(?:the\s+)?(' || comp || '(?:\s*(?:,|&|and)\s*' || comp || ')+)', 'gi') loop
      for c in select lower(x[1]) from regexp_matches(m[2], comp, 'gi') x loop
        if not vals ? c then vals := vals || jsonb_build_object(c, m[1]::numeric); end if;
      end loop;
    end loop;
    -- "6.5 in the writing component", "Writing 6.0", "listening: 6.5", "reading of 6"$a$)
  ) x(n, a, b) loop
    if (length(v_def) - length(replace(v_def, e.a, ''))) / length(e.a) <> 1 then raise exception 's1858: IELTS anchor % not found exactly once', e.n; end if;
    v_def := replace(v_def, e.a, e.b);
  end loop;
  execute v_def;

  v_def := pg_get_functiondef('security.english_test_named_block_v1(text,text)'::regprocedure);
  for e in select * from (values
    (1, $a$(?:(?:\s*,\s*(?:and\s+)?|\s+and\s+)(?:listening|reading|writing|speaking))+)$a$,
        $a$(?:(?:\s*,\s*(?:and\s+)?|\s+and\s+|\s*&\s*)(?:listening|reading|writing|speaking))+)$a$)
  ) x(n, a, b) loop
    if (length(v_def) - length(replace(v_def, e.a, ''))) / length(e.a) <> 1 then raise exception 's1858: test anchor % not found exactly once', e.n; end if;
    v_def := replace(v_def, e.a, e.b);
  end loop;
  execute v_def;
end $e$;

-- read back
do $rb$
declare v jsonb;
begin
  v := security.ielts_named_block_v1('IELTS (or equivalent): Overall score of 7.0 (with no band less than 6.5 in Reading & Writing and 7.5 in Speaking & Listening)');
  if (v->>'reading')::numeric <> 6.5 or (v->>'writing')::numeric <> 6.5 or (v->>'speaking')::numeric <> 7.5 or (v->>'listening')::numeric <> 7.5 or v->>'complete' <> 'true' then
    raise exception 's1858 read-back: VU 042907J wording is not read band by band: %', v;
  end if;
  v := security.ielts_named_block_v1('IELTS (Academic): minimum overall band of 7.0 (with no individual band less than 7.0 in reading, listening and speaking and no less than 6.5 in the writing band) or equivalent.');
  if (v->>'reading')::numeric <> 7 or (v->>'listening')::numeric <> 7 or (v->>'speaking')::numeric <> 7 or (v->>'writing')::numeric <> 6.5 then
    raise exception 's1858 read-back: VU 080229E wording changed: %', v;
  end if;
  v := security.english_test_named_block_v1('PTE Academic with a minimum overall score of 63 and the following minimum score in each section of the test: 58 for listening, 59 for reading, 60 for writing and 76 for the speaking component;', 'PTE');
  if (v->>'speaking')::numeric <> 76 or (v->>'listening')::numeric <> 58 then raise exception 's1858 read-back: the PTE block changed: %', v; end if;
end $rb$;
