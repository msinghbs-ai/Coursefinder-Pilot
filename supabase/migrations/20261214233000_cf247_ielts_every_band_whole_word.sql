-- CF-247 "IELTS every-band whole-word fix" (D74 English).
-- Approval (RULE 0.1): APPROVED BY NAME, in writing, by the Platform Admin, 10 Dec 2026 23:05 AEDT, in the S2-Dev-B chat (relayed as DEVB-20261210-063
--   to COORD-S1 and DEVB-20261210-064 to S2 COORD). It lifts the freeze for this pull request only.
-- Defect (escalated as DEVB-20261210-030/031/033): the rule a block states for every band was matched without a word start, so "overall band score
--   of 6.5" was read as "all band score of 6.5" and the overall score was copied to all four bands. 48 live IELTS rows on 34 courses carry it.
-- Fix: the every-band words ("each", "all", "every") match only as whole words (PostgreSQL ARE word start \m), in both D74 English block readers:
--   security.ielts_named_block_v2 (IELTS) and security.english_test_named_block_v1 (PTE, TOEFL iBT, OET). Nothing else in either function changes.
--   A block that names only its overall score is now IELTS_BLOCK_INCOMPLETE (a gap), never four copied bands.
-- The 48 rows are re-judged course by course after this is live (Platform Admin decision 23:05: no bulk withdrawal without replacements). Not in this file.
-- Replaces: security.ielts_named_block_v2 (pg_get_functiondef md5 c1614c2e39ef735ee9fe098219c57152) and security.english_test_named_block_v1
--   (2d6c6791921c477adcd62f269577dbef): one exact edit each, found once.
-- Retires: nothing.
-- Guards: md5 pre-checks. G1: no job. G2: no operational value. G3: no consumer object. Manual locks untouched. No catalogue value (the every-band
--   words are part of the block grammar both readers already hold). Nothing dropped or deleted. The validator md5 does not cover these functions.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $pre$
declare x record;
begin
  for x in select * from (values
    ('security.ielts_named_block_v2(text,jsonb)', 'c1614c2e39ef735ee9fe098219c57152'),
    ('security.english_test_named_block_v1(text,text)', '2d6c6791921c477adcd62f269577dbef')) v(sig, m)
  loop
    if md5(pg_get_functiondef(x.sig::regprocedure)) <> x.m then raise exception 'IELTS every-band fix pre-check: % is not the expected live body', x.sig; end if;
  end loop;
end $pre$;

-- IELTS: "each" or "all" as a whole word only
do $edit$
declare v_def text := pg_get_functiondef('security.ielts_named_block_v2(text,jsonb)'::regprocedure);
  v_old text := $a$|(?:each|all)\s+(?:bands?|components?|sub-?tests?|sections?|skills?)(?:\s+(?:score|at|of|minimum|at\s+least))*\s*:?)$a$;
  v_new text := $a$|\m(?:each|all)\s+(?:bands?|components?|sub-?tests?|sections?|skills?)(?:\s+(?:score|at|of|minimum|at\s+least))*\s*:?)$a$;
begin
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 'IELTS every-band fix: the every-band rule of security.ielts_named_block_v2 is not found exactly once';
  end if;
  execute replace(v_def, v_old, v_new);
end $edit$;

-- PTE, TOEFL iBT, OET: "each", "all" or "every" as a whole word only
do $edit$
declare v_def text := pg_get_functiondef('security.english_test_named_block_v1(text,text)'::regprocedure);
  v_old text := $a$|(?:each|all|every)\s+(?:of\s+the\s+)?(?:bands?|sections?|components?|skills?|sub-?scores?|communicative\s+skills?)(?:\s+(?:score|of|at|minimum|at\s+least))*\s*:?)$a$;
  v_new text := $a$|\m(?:each|all|every)\s+(?:of\s+the\s+)?(?:bands?|sections?|components?|skills?|sub-?scores?|communicative\s+skills?)(?:\s+(?:score|of|at|minimum|at\s+least))*\s*:?)$a$;
begin
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 'IELTS every-band fix: the every-band rule of security.english_test_named_block_v1 is not found exactly once';
  end if;
  execute replace(v_def, v_old, v_new);
end $edit$;

comment on function security.ielts_named_block_v2(text,jsonb) is 'D74 IELTS block reader (s1752; CF-247 PR L rules argument). Every-band words match as whole words only (CF-247 IELTS every-band whole-word fix, s1887).';
comment on function security.english_test_named_block_v1(text,text) is 'D74 PTE, TOEFL iBT and OET block reader (s1844). Every-band words match as whole words only (CF-247 IELTS every-band whole-word fix, s1887).';

-- read-back: the edits are in place, and the reader no longer copies an overall score into the bands
do $rb$
declare r jsonb; ok jsonb; rules jsonb := jsonb_build_object('groups', '[]'::jsonb);
begin
  if position($q$|\m(?:each|all)\s+(?:bands?$q$ in pg_get_functiondef('security.ielts_named_block_v2(text,jsonb)'::regprocedure)) = 0
     or position($q$|\m(?:each|all|every)\s+(?:of\s+the\s+)?(?:bands?$q$ in pg_get_functiondef('security.english_test_named_block_v1(text,text)'::regprocedure)) = 0 then
    raise exception 'IELTS every-band fix read-back failed: an edit is missing';
  end if;
  r := security.ielts_named_block_v2('IELTS (Academic) overall band score of 6.5', rules);
  if coalesce((r->>'complete')::boolean, false) then
    raise exception 'IELTS every-band fix read-back failed: an overall-only block still reads complete (%)', r;
  end if;
  ok := security.ielts_named_block_v2('IELTS overall band score of 6.5 with all bands at least 6.0', rules);
  if not coalesce((ok->>'complete')::boolean, false) or (ok->>'lowest')::numeric <> 6.0 then
    raise exception 'IELTS every-band fix read-back failed: a stated every-band rule no longer reads (%)', ok;
  end if;
end $rb$;
