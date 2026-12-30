-- CF-247 s2347 EnglishProofs-ReadPageOnce (name: COORD-S1 release 586 section 3; number: release 588 section 4). Speed only: the same rows, in less time.
--   Both English checks read a page's score block in a step the planner may fold into every place that uses it, so one page is read again for each use of its row. The step is now kept
--   (materialized): one page, one reading. Measured on live jobs, read only, 31 Dec 2026: 6.2 s to 1.0 s for four IELTS jobs, 16.6 s to 1.4 s for one job of the other tests; the same rows.
-- Definitions are changed in place, by exact statement; the migration stops if one is not the definition read on 31 Dec 2026.
-- G3 untouched. No setting, job, cron or rule value. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: security.d74_english_proofs_v2 and security.d74_english_test_proofs_v1, one word each, in place
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2347-english-proofs-read-once-contract.spec.mjs; rolled-back database test supabase/tests/s2347_english_proofs_read_once.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $edit$
declare e record; d text;
begin
  for e in select * from (values
      ('security.d74_english_proofs_v2(uuid,uuid,integer)', '70fdd848823dc4163c678e2f71770d5f'),
      ('security.d74_english_test_proofs_v1(uuid,uuid,integer)', 'c58fb9f5cec4857ab9f106ae71c0d972')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = e.sig::regprocedure) is distinct from e.want then raise exception 's2347 pre-flight: % is not the definition this change edits', e.sig; end if;
  end loop;
  for e in select * from (values
    ('security.d74_english_proofs_v2(uuid,uuid,integer)', $x$), pages as (
    select p.*,security.ielts_named_block_v2($x$, $x$), pages as materialized (  -- CF-247 s2347: a page's block is read once, not once for each use of its row
    select p.*,security.ielts_named_block_v2($x$),
    ('security.d74_english_test_proofs_v1(uuid,uuid,integer)', $x$), blocks as (
    select p.*, t.code, t.n, security.english_test_named_block_v2($x$, $x$), blocks as materialized (  -- CF-247 s2347: a page's block is read once, not once for each use of its row
    select p.*, t.code, t.n, security.english_test_named_block_v2($x$)
    ) v(sig, was, now_is) loop
    d := pg_get_functiondef(e.sig::regprocedure);
    if (length(d) - length(replace(d, e.was, ''))) <> length(e.was) then raise exception 's2347: the statement to change is not found exactly once in %', e.sig; end if;
    execute replace(d, e.was, e.now_is);
  end loop;
  for e in select * from (values
      ('security.d74_english_proofs_v2(uuid,uuid,integer)', 'ed74e92ee7c15153f8567fcc3de70002'),
      ('security.d74_english_test_proofs_v1(uuid,uuid,integer)', '9c94b9e2ee74a9976a86192120e22e5b')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = e.sig::regprocedure) is distinct from e.want then raise exception 's2347 read-back: % is not the definition of this change', e.sig; end if;
  end loop;
end $edit$;
