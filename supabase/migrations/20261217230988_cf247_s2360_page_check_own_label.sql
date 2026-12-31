-- CF-247 s2360 CoursePageCheck-OwnCodeFromSignedReading (COORD-S1 release 648 section 1; author lane S1-Build-3; S1-Build numbers, merges and deploys). Database only. Generic engine: no university, address, code or
-- pattern is written here; how a page labels its own register code is the university's own rule all.own_code_labels.
--   security.course_page_check_v1 calls a page shared when its address has the form of a list page (binding.shared_page_patterns), unless its newest signed read prints exactly one register code under a heading equal
--   to the course's title (s2211). A course page that prints its own code and then the code of the same award at a sister provider prints two, so the check refused the course's own page.
--   Where the university states how a page labels its own code, the reader already decides which printed code is the page's own: cricos_codes of the signed read holds that one code, cricos_label_list every labelled one.
--   (1) With that rule set, the page is this course's own when the signed read's own code is one code, it is this course's, it stands among the labelled codes, and the heading equals the title, as before.
--   (2) A page whose own code is another course's stays refused, whatever else it prints; so does a page with no own code, with two own codes, with another heading, or with other courses bound to it.
--   (3) A university without the rule: the check answers as before.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, no rule row, no setting. No temporary objects. Nothing is written by this file. Spend: none.
-- Replaces: security.course_page_check_v1 (md5 655acd28), by one exact replacement, found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2360-page-check-own-label-contract.spec.mjs; rolled-back database test supabase/tests/s2360_page_check_own_label.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $s2360$
declare
  f constant regprocedure := 'security.course_page_check_v1(uuid,text,text,text)'::regprocedure; d text;
  a constant text := $a$       and jsonb_typeof(pp.printed_label_codes) = 'array'
       and (select count(distinct lower(btrim(x #>> '{}'))) from jsonb_array_elements(pp.printed_label_codes) x
             where jsonb_typeof(x) = 'string' and btrim(x #>> '{}') <> '') = 1
       and not exists (select 1 from jsonb_array_elements(pp.printed_label_codes) x
                        where jsonb_typeof(x) is distinct from 'string' or btrim(x #>> '{}') = ''
                           or not coalesce(lower(btrim(x #>> '{}')) = any (k.own || k.cricos), false))
$a$;
  b constant text := $b$       and jsonb_typeof(pp.printed_label_codes) = 'array'
       and (((select count(distinct lower(btrim(x #>> '{}'))) from jsonb_array_elements(pp.printed_label_codes) x
             where jsonb_typeof(x) = 'string' and btrim(x #>> '{}') <> '') = 1
       and not exists (select 1 from jsonb_array_elements(pp.printed_label_codes) x
                        where jsonb_typeof(x) is distinct from 'string' or btrim(x #>> '{}') = ''
                           or not coalesce(lower(btrim(x #>> '{}')) = any (k.own || k.cricos), false)))
            -- CF-247 s2360 (release 648): the university states how a page labels its own code (all.own_code_labels): the one own code of the same signed read decides, beside the codes of related courses
            or coalesce(security.reader_rule_v1(t.provider_id, 'all', 'own_code_labels', null) is not null
                        and pp.printed_codes = jsonb_build_array(pp.printed_codes -> 0) and jsonb_typeof(pp.printed_codes -> 0) = 'string'
                        and lower(btrim(pp.printed_codes ->> 0)) = any (k.own || k.cricos)
                        and pp.printed_label_codes @> jsonb_build_array(pp.printed_codes -> 0), false))
$b$;
begin
  d := pg_get_functiondef(f);
  if md5(d) is distinct from '655acd28ef37fcfcbbb1dc947b54efef' then raise exception 's2360 pre-flight: security.course_page_check_v1 is not the definition this change edits'; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2360 pre-flight: the place to change is not found exactly once in the live definition'; end if;
  execute replace(d, a, b);
end $s2360$;

do $post$
begin
  if (select count(*) from pg_proc p where p.oid = 'security.course_page_check_v1(uuid,text,text,text)'::regprocedure and p.prosecdef and p.provolatile = 's'
        and p.prosrc like '%CF-247 s2360 (release 648)%' and p.prosrc like '%printed_label_codes @> jsonb_build_array(pp.printed_codes -> 0)%') <> 1 then
    raise exception 's2360 read-back: the page check does not hold the change'; end if;
  if has_function_privilege('anon', 'security.course_page_check_v1(uuid,text,text,text)', 'execute') then raise exception 's2360 read-back: the page check is open to a caller without a role'; end if;
end $post$;
