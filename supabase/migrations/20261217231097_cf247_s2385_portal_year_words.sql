-- CF-247 s2385 MainGreen-PortalYearWords (approved by name: COORD-S1 release 677, 1 Jan 2027 11:41; Platform Admin 1 Jan 2027 12:08; author lane S2-Build, question of S2-Build-2 11:37). Database only, one function.
-- Generic engine: no university, country, amount or year is written here.
--   The Portal search takes "per year" and "a year" out of the typed words before it looks for a programme. An amount typed with a slash ("under $40,000/year") lost its slash first, so the word "year" was
--   left over, was taken for a programme's name, and the search found nothing.
--   Now a slash between an amount and year, yr or annum is read as "per year" before anything else is taken out. Any other slash is read as before.
--   An amount is a number with a dollar sign, with "k", with thousands marks, or of five digits or more. A word ("work/year") or a school year ("10/year 11") is no amount (grammar, no value).
-- Consumer API: untouched (G3): the Portal's own search only. Nothing dropped or deleted. No job, setting, rule or schedule. No value is written. Spend: none.
-- Replaces: catalogue.portal_course_search_v2 (md5 c50e50ba), by one exact replacement found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2385-portal-year-words-contract.spec.mjs; rolled-back database test supabase/tests/s2385_portal_year_words.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $edit$
declare
  d text := pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure);
  a constant text := $a$translate(lower(v_q_raw), $a$;
  b constant text := $b$translate(regexp_replace(lower(v_q_raw), '(\$\s*[0-9][0-9,.]*k?|\m[0-9][0-9,.]*k|\m[0-9]{1,3}(?:,[0-9]{3})+|\m[0-9]{5,})\s*/\s*(year|yr|annum)\M', '\1 per year', 'g'), $b$;  -- CF-247 s2385: "/year" after an amount is "per year" (grammar)
begin
  if md5(d) is distinct from 'c50e50ba16131247424ca5ba7f93df2e' then raise exception 's2385 pre-flight: catalogue.portal_course_search_v2 is not the live definition this change reads'; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2385: the place is not found exactly once'; end if;
  execute replace(d, a, b);
  if position(b in pg_get_functiondef('catalogue.portal_course_search_v2(jsonb)'::regprocedure)) = 0 then raise exception 's2385 read-back: the place is missing'; end if;
  if has_function_privilege('anon', 'catalogue.portal_course_search_v2(jsonb)', 'execute') or has_function_privilege('authenticated', 'catalogue.portal_course_search_v2(jsonb)', 'execute')
     or has_function_privilege('anon', 'public.portal_course_search_v2(jsonb)', 'execute') then raise exception 's2385 read-back: the search is open to a caller it should not be'; end if;
end $edit$;
