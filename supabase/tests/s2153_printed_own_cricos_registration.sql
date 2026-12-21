-- CF-247 s2153 A page printing the course's own CRICOS registration is its own page; a title identity contradicted by the page's printed codes is not
-- kept as healthy (COORD-S1 release 130, Monash 0100729), rolled back.
--   (1) release 130 (b): the course's exact-title binding, on a page whose signed read prints only another course's CRICOS code, is not kept by the
--       s1988 guard: a rebind to an address with no stored copy does not answer "kept" (undone before the next step);
--   (2) s1988 unchanged: a CRICOS-proved healthy binding (the other course, 110786A, on that page) is still kept over an address with no stored copy;
--   (3) course_page_check_v1 passes the course's own page by printed_own_code (its seven-digit CRICOS registration, the only code the page prints);
--   (4) the rebind of 0100729 to its own page answers relinked with identity cricos_code, and the binding is bound and read at that address;
--   (5) exact title is not proved on the old page: its stored copy proves the other course, and once 0100729 is no longer bound there the check
--       still refuses the page for it under an exact-title identity (printed_other_code: the page prints only another course's CRICOS code);
--   (6) the other course's own CRICOS identity on that page is not refused by that rule.
-- A missing prerequisite fails the test (s2153-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_a uuid; v_b uuid; v_prov uuid; v_old record; v_res text; v_res2 text; v_chk jsonb; g record; n int;
        v_own text := 'https://www.monash.edu/study/courses/find-a-course/pharmacy-and-pharmaceutical-sciences-2627?international=true';
        v_nocopy text := 'https://www.monash.edu/study/courses/find-a-course/s2153-rolled-back-test-no-stored-copy';
begin
  select cr.course_id into v_a from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
   where cr.registration_code = '0100729' and lower(cr.scheme) = 'cricos' and cr.status = 'active' and c.lifecycle_status = 'active';
  select cr.course_id into v_b from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
   where cr.registration_code = '110786A' and lower(cr.scheme) = 'cricos' and cr.status = 'active' and c.lifecycle_status = 'active';
  if v_a is null or v_b is null then raise exception 's2153-setup: 0100729 or 110786A is not an active course'; end if;
  select g2.* into v_old from pipeline.coverage_course_pages g2 where g2.course_id = v_a;
  select c.provider_id into v_prov from catalogue.courses c where c.id = v_a;
  if v_old.status is distinct from 'bound' or v_old.read_status is distinct from 'read' or v_old.identity_basis is distinct from 'exact_title' then
    raise exception 's2153-setup: 0100729 is no longer an exact-title binding (status %, read %, identity %); the proof needs the release 130 state',
      v_old.status, v_old.read_status, v_old.identity_basis;
  end if;
  v_chk := security.course_page_check_v1(v_a, v_old.url, null, v_old.identity_basis);
  if coalesce((v_chk #>> '{checks,printed_own}')::boolean, false) or jsonb_array_length(coalesce(v_chk #> '{checks,printed_codes}', '[]'::jsonb)) = 0 then
    raise exception 's2153-setup: the bound page does not print only other codes: %', v_chk -> 'checks';
  end if;
  if not exists (select 1 from pipeline.coverage_course_pages g2 where g2.course_id = v_b and g2.status = 'bound' and g2.read_status = 'read' and g2.identity_basis = 'cricos_code') then
    raise exception 's2153-setup: 110786A is not a CRICOS-proved healthy binding';
  end if;

  -- (1) the contradicted title binding is not kept
  begin
    v_res := security.course_page_rebind_v2(v_a, v_nocopy, 'title_search', 's2153 rolled-back test (1)');
    raise exception 's2153-undo';
  exception when others then
    if sqlerrm <> 's2153-undo' then raise; end if;
  end;
  if v_res like 'kept:%' then raise exception '(1) the exact-title binding contradicted by its page''s printed code was kept: %', v_res; end if;
  if not exists (select 1 from pipeline.coverage_course_pages g2 where g2.course_id = v_a and g2.url = v_old.url and g2.identity_basis = 'exact_title') then
    raise exception '(1) undo failed: the binding was not restored';
  end if;

  -- (2) a CRICOS-proved healthy binding is still kept (s1988)
  begin
    v_res2 := security.course_page_rebind_v2(v_b, v_nocopy, 'title_search', 's2153 rolled-back test (2)');
    raise exception 's2153-undo';
  exception when others then
    if sqlerrm <> 's2153-undo' then raise; end if;
  end;
  if v_res2 not like 'kept:%' then raise exception '(2) the CRICOS-proved healthy binding was not kept: %', v_res2; end if;

  -- (3) the course's own page passes by its printed seven-digit CRICOS registration
  v_chk := security.course_page_check_v1(v_a, v_own, null, null);
  if v_chk ->> 'verdict' is distinct from 'pass' or v_chk ->> 'rule' is distinct from 'printed_own_code' then
    raise exception '(3) the own page is not passed by printed_own_code: %', v_chk;
  end if;

  -- (4) the release 130 rebind
  v_res := security.course_page_rebind_v2(v_a, v_own, 'cricos_code', 's2153 rolled-back test (4): release 130 proof');
  if v_res !~ '^relinked: identity cricos_code' then raise exception '(4) the rebind did not relink by CRICOS: %', v_res; end if;
  select g2.* into g from pipeline.coverage_course_pages g2 where g2.course_id = v_a;
  if g.url is distinct from v_own or g.status is distinct from 'bound' or g.read_status is distinct from 'read' or g.identity_basis is distinct from 'cricos_code' then
    raise exception '(4) binding after the rebind: url %, status %, read %, identity %', g.url, g.status, g.read_status, g.identity_basis;
  end if;

  -- (5) exact title is still not proved on the old page
  select count(*) into n from security.stored_copy_identity_v1(v_prov, v_old.evidence_id) i where i.course_id = v_a;
  if n > 0 then raise exception '(5) the old page''s stored copy proves 0100729'; end if;
  v_chk := security.course_page_check_v1(v_a, v_old.url, null, 'exact_title');
  if v_chk ->> 'verdict' is distinct from 'refuse' or v_chk ->> 'rule' is distinct from 'printed_other_code' then
    raise exception '(5) the old page is not refused printed_other_code for 0100729 under an exact-title identity once unbound: %', v_chk;
  end if;
  -- (6) the same page under a CRICOS identity (a code proof) is not refused by the title rule
  v_chk := security.course_page_check_v1(v_b, v_old.url, null, 'cricos_code');
  if v_chk ->> 'rule' = 'printed_other_code' then raise exception '(6) a CRICOS identity is refused printed_other_code: %', v_chk; end if;

  raise exception 'CF-DBTEST-PASSED s2153 ((1) not kept; (2) %; (4) %; (5) old page %/%)', left(v_res2, 60), v_res, v_chk ->> 'verdict', v_chk ->> 'rule';
end $t$;
