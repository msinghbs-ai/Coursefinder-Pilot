-- CF-247 s2358 English-SharedPageActiveOnly (named by COORD-S1, release 638; author lane S1-Build-2; S1-Build numbers, merges and deploys). Database only. Generic engine: no university or course here.
--   The English proofs stop a course whose stored page is bound to more than one course (SHARED_PAGE). They counted suspended and archived courses too, so a course that has the page to itself today was stopped by an
--   old registration of the same award. Now only active courses count.
--   The check behind it stays as it is: the page must name this course and no other (security.course_identity_v2), or the answer is IDENTITY_NOT_THIS_COURSE. Two active courses on one page are still stopped.
-- G3 untouched. No binding and no status is changed. No setting, job, cron or rule value. Nothing dropped or deleted. No temporary objects. Nothing is written by this file. Spend: none.
-- Replaces: security.admit_now_english_page_proofs_v1 in place, one condition (after s2354)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2358-english-shared-active-contract.spec.mjs; rolled-back database test supabase/tests/s2358_english_shared_active.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_english_page_proofs_v1(uuid[],uuid)'::regprocedure) is distinct from 'c376d115b264ddc831cc942dd425a612' then raise exception 's2358 pre-flight: security.admit_now_english_page_proofs_v1 is not the definition this change edits (s2354)'; end if;
end $pre$;

do $edit$
declare e record; d text;
begin
  for e in select * from (values
    ('security.admit_now_english_page_proofs_v1(uuid[],uuid)', $x$      when (select count(distinct s.course_id) from pipeline.coverage_course_pages s where s.evidence_id = r.ev and s.status = 'bound') > 1 then 'SHARED_PAGE'
$x$,
      $x$      -- CF-247 s2358: active courses only; a suspended or archived one bound to the same copy shares nothing with a student
      when (select count(distinct s.course_id) from pipeline.coverage_course_pages s join catalogue.courses sc on sc.id = s.course_id and sc.lifecycle_status = 'active' where s.evidence_id = r.ev and s.status = 'bound') > 1 then 'SHARED_PAGE'
$x$)
    ) v(sig, was, now_is) loop
    d := pg_get_functiondef(e.sig::regprocedure);
    if (length(d) - length(replace(d, e.was, ''))) <> length(e.was) then raise exception 's2358: a statement to change is not found exactly once in %: %', e.sig, left(e.was, 80); end if;
    execute replace(d, e.was, e.now_is);
  end loop;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_english_page_proofs_v1(uuid[],uuid)'::regprocedure) is distinct from '6712d6c55238364589c8f0603dd1aa44' then raise exception 's2358 read-back: security.admit_now_english_page_proofs_v1 is not the definition of this change'; end if;
  if has_function_privilege('anon', 'security.admit_now_english_page_proofs_v1(uuid[],uuid)', 'execute') or has_function_privilege('authenticated', 'security.admit_now_english_page_proofs_v1(uuid[],uuid)', 'execute') then raise exception 's2358 read-back: open to callers'; end if;
end $post$;
