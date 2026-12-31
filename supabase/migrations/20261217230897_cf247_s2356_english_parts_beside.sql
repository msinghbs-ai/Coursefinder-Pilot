-- CF-247 s2356 English-PartsBesideOtherTests (named by COORD-S1, release 634; author lane S1-Build-2; S1-Build numbers, merges and deploys). Database only. Generic engine: no university, course or score here.
--   Named courses can have a live English score replaced by the one on their own page (s2321). When the IELTS score changes and another live test of the course is not proved by the page, the whole course is held
--   OTHER_TESTS_NOT_PROVED, because that test was set beside the old IELTS score.
--   Where the page proves the same overall score and the live row only has none of the four skills, nothing about the level changes: the skills go in, and every other test stays as it is.
--   Held as before: another overall score; a live row that holds any skill or a minimum for each; a second changed test that is not of this kind. Everything else in the route is untouched: the lock, a person's value, the
--   page's copy, both receipts, both feeds read back, and the way back.
-- G3 untouched. No setting, job, cron or rule value. Nothing dropped or deleted. No temporary objects. Nothing is written by this file. Spend: none.
-- Replaces: security.admit_now_english_replace_v1 in place, one statement
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2356-english-parts-beside-contract.spec.mjs; rolled-back database test supabase/tests/s2356_english_parts_beside.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_english_replace_v1(uuid[],text,boolean)'::regprocedure) is distinct from 'b1d1a8612f2a7990042b9e546ebf1b29' then raise exception 's2356 pre-flight: security.admit_now_english_replace_v1 is not the definition this change edits'; end if;
end $pre$;

create function security.english_only_adds_parts_v1(p_change jsonb)
 returns boolean language sql immutable set search_path to ''
as $function$
  -- CF-247 s2356: does every changed test (security.admit_now_english_replace_v1: live, new) keep its overall score and fill skills only, where the live row holds nothing about them?
  select coalesce(jsonb_array_length(p_change), 0) > 0 and not exists (select 1 from jsonb_array_elements(p_change) z(value)
    where (z.value #>> '{live,overall_score}') is null or (z.value #>> '{live,overall_score}')::numeric is distinct from (z.value #>> '{new,overall}')::numeric
       or coalesce(z.value #> '{live,component_scores}', 'null'::jsonb) not in ('null'::jsonb, '{}'::jsonb))
$function$;

revoke all on function security.english_only_adds_parts_v1(jsonb) from public, anon, authenticated, service_role;

do $edit$
declare e record; d text;
begin
  for e in select * from (values
    ('security.admit_now_english_replace_v1(uuid[],text,boolean)', $x$elsif v_rest is not null and v_change @> '[{"test": "IELTS"}]'::jsonb then v_why := 'OTHER_TESTS_NOT_PROVED';$x$,
      $x$elsif v_rest is not null and v_change @> '[{"test": "IELTS"}]'::jsonb and not security.english_only_adds_parts_v1(v_change) then v_why := 'OTHER_TESTS_NOT_PROVED';$x$)
    ) v(sig, was, now_is) loop
    d := pg_get_functiondef(e.sig::regprocedure);
    if (length(d) - length(replace(d, e.was, ''))) <> length(e.was) then raise exception 's2356: a statement to change is not found exactly once in %: %', e.sig, left(e.was, 80); end if;
    execute replace(d, e.was, e.now_is);
  end loop;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_english_replace_v1(uuid[],text,boolean)'::regprocedure) is distinct from '9ae84e3e45bfe77bf8f6f28a0dcfc939' then raise exception 's2356 read-back: security.admit_now_english_replace_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.english_only_adds_parts_v1(jsonb)'::regprocedure) is distinct from 'e26eccbfb787bf7b994f6a7be855b96f' then raise exception 's2356 read-back: security.english_only_adds_parts_v1 is not the definition of this change'; end if;
  if has_function_privilege('anon', 'security.english_only_adds_parts_v1(jsonb)', 'execute') or has_function_privilege('authenticated', 'security.english_only_adds_parts_v1(jsonb)', 'execute') or has_function_privilege('anon', 'security.admit_now_english_replace_v1(uuid[],text,boolean)', 'execute') or has_function_privilege('authenticated', 'security.admit_now_english_replace_v1(uuid[],text,boolean)', 'execute') then raise exception 's2356 read-back: open to callers'; end if;
end $post$;
