-- CF-247 s2270 Intakes-PlanAcceptsOwnCopyIdentity (named and approved by COORD-S1 under item 2 of 26 Dec 2026, release 439 section 5; author lane S1-Build-3;
-- S1-Build numbers, merges and deploys). Generic engine: no university, country, address or date.
--   security.intake_dates_plan_v3 asks security.course_page_check_v1 whether the address behind an undated intake is the course's own page. That check
--   answers from the address, the page row and the codes printed. Where a page prints no code and its address is not the one bound to the course today, the
--   answer is "unproven" and the row is skipped, although the very copy the row cites proves the course by its name (GOLD2).
--   Change, one statement: an "unproven" answer passes when the row's own copy is matched to exactly this course by security.course_identity_v2, the same
--   identity the intake writers and the fill gate accept since s2240. "refuse" still refuses, as does a copy that proves no course, another or two.
--   Every later rule of the plan (named period, year, withdrawn value, offering, horizon) and security.intake_fill_gate_v2 before a write stay as they are.
--   Rows skipped earlier for this reason are looked at again when their own revisit date passes, as before.
-- Consumer API: untouched (G3). Nothing written by this migration; no job, schedule or setting changed. Nothing dropped or deleted. Spend: none.
-- Replaces: security.intake_dates_plan_v3 (one statement added in place; every other line is the live definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2270-intakes-plan-own-copy-contract.spec.mjs; rolled-back database test supabase/tests/s2270_intakes_plan_own_copy.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) is distinct from 'ebfbf7bf8e7c6a91aba91f04eab09559' then
    raise exception 's2270 pre-flight: security.intake_dates_plan_v3 is not the live definition this change edits'; end if;
end $pre$;

do $edit$
-- the live definition is edited in place (as s2151 and s2224 did), so its older wording is not stated again in this file; the checksums before and after
-- prove that this one statement is the only change
declare
  d text := pg_get_functiondef('security.intake_dates_plan_v3(uuid[],integer)'::regprocedure);
  a text := $a$      if v_chk->>'verdict' is distinct from 'pass' then reason := 'page not proved$a$;
  b text := $b$      -- CF-247 s2270: the address alone proves nothing for or against ("unproven"), yet the row's own stored copy proves exactly this course
      -- (security.course_identity_v2, any GOLD2 step). A page check that refuses still refuses.
      if v_chk->>'verdict' = 'unproven' and coalesce((select count(*) = 1 and bool_and(ci.course_id = r.course_id) from security.course_identity_v2(r.provider_id, r.evidence_id) ci), false) then
        v_chk := v_chk || jsonb_build_object('verdict', 'pass', 'rule', 'own_copy_identity');
      end if;
$b$;
begin
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2270: the statement to extend is not found exactly once'; end if;
  execute replace(d, a, b || a);
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) is distinct from '2f05a06f2bbdc5657406e7d7cd467ec4' then
    raise exception 's2270 read-back: security.intake_dates_plan_v3 is not the definition of this change'; end if;
end $post$;
