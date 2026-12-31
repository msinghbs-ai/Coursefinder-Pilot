-- CF-247 s2352 Entry-ClauseSecondSection, one start (COORD-S1 release 614 section 5: a fix inside the named item; author lane S1-Build-2; S1-Build numbers, merges and deploys). Database only. Generic engine:
-- no university, address, course, heading or phrase is written here; which lines open a second section is the university's own rule aer.clause_second_sections (s2333).
--   Some pages print a section's heading and, on the next line, the one sentence that says what is asked, and that sentence is a heading as well. The heading alone finds nothing, because the reader stops at the
--   next heading; the heading as start and the sentence as start_prefix were counted as two starts, and the course was held SECOND_SECTION_REPEATED.
--   Now a start heading whose next printed line opens with a start_prefix is that line's own heading: together they are one start, and the section is cut at the sentence. Only empty lines may stand between them.
--   Everything else is as before: two such pairs behind the entry text, a pair and a heading alone, or a heading with other words under it, are still more than one start and hold the course. A rule without a
--   start_prefix gives the same answer for every page.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, no rule row, no setting. No temporary objects. Nothing is written by this file. Spend: none.
-- Replaces: security.entry_second_block_v1 (md5 c459e621, s2333)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2352-entry-second-one-start-contract.spec.mjs; rolled-back database test supabase/tests/s2352_entry_second_one_start.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('security.entry_second_block_v1(text,jsonb,jsonb)')) is distinct from 'c459e621284121581631a02ec8dc72fd' then raise exception 's2352 pre-flight: security.entry_second_block_v1 is not the live definition this change reads (s2333)'; end if;
end $pre$;

create or replace function security.entry_second_block_v1(p_text text, p_first jsonb, p_second jsonb)
returns jsonb
language sql immutable set search_path to ''
as $function$
  -- CF-247 s2333: the second section as the page prints it: behind the last heading of the entry text, from the line that starts it to the line that ends it. absent: no such line on the page; elsewhere: only
  -- before the entry text; repeated: more than one such line behind the entry text, and nobody can say which one counts; open: nothing ends it; cut: its place (counted from 1) and its text
  -- CF-247 s2352: a start heading whose next printed line opens with a start_prefix is that line's own heading: one start, cut at the line that says something
  with v as materialized (
    select array(select lower(btrim(x)) from jsonb_array_elements_text(coalesce(p_first #> '{section,start}', '[]'::jsonb)) x where btrim(x) <> '') f, array(select lower(btrim(x)) from jsonb_array_elements_text(coalesce(p_first #> '{section,start_prefix}', '[]'::jsonb)) x where btrim(x) <> '') fp,
           array(select lower(btrim(x)) from jsonb_array_elements_text(coalesce(p_second #> '{section,start}', '[]'::jsonb)) x where btrim(x) <> '') b, array(select lower(btrim(x)) from jsonb_array_elements_text(coalesce(p_second #> '{section,start_prefix}', '[]'::jsonb)) x where btrim(x) <> '') bp,
           array(select lower(btrim(x)) from jsonb_array_elements_text(coalesce(p_second #> '{section,stop}', '[]'::jsonb)) x where btrim(x) <> '') e),
  l as materialized (select t.o, t.y, lower(btrim(t.y)) z from string_to_table(p_text, E'\n') with ordinality t(y, o)),
  m as materialized (select l.o, l.z = any (v.f) or exists (select 1 from unnest(v.fp) x where left(l.z, length(x)) = x) is_text, l.z = any (v.b) or exists (select 1 from unnest(v.bp) x where left(l.z, length(x)) = x) is_second, l.z = any (v.e) is_stop,
                               l.z = any (v.b) is_heading, exists (select 1 from unnest(v.bp) x where left(l.z, length(x)) = x) is_line, btrim(l.z, E' \t\r') <> '' is_printed from l, v),
  h as materialized (select w.o from (select m.o, m.is_heading, lead(m.is_line) over (order by m.o) line_below from m where m.is_printed) w where w.is_heading and w.line_below),
  s as materialized (select min(m.o) o, count(*) behind, (select count(*) from m x where x.is_second) n from m where m.is_second and not exists (select 1 from h where h.o = m.o) and m.o > (select max(x.o) from m x where x.is_text)),
  e as materialized (select min(m.o) o from m, s where m.is_stop and m.o > s.o)
  select case when s.n = 0 then '{"state": "absent"}'::jsonb when s.o is null then '{"state": "elsewhere"}'::jsonb when s.behind > 1 then '{"state": "repeated"}'::jsonb when e.o is null then '{"state": "open"}'::jsonb
              else jsonb_build_object('state', 'cut', 'at', (select coalesce(sum(length(l.y) + 1), 0) + 1 from l where l.o < s.o), 'text', (select string_agg(l.y, E'\n' order by l.o) from l where l.o between s.o and e.o)) end
    from s, e
$function$;

do $post$
declare p record;
begin
  select md5(q.prosrc) md, q.provolatile v, q.proconfig c, q.prosecdef d, has_function_privilege('anon', q.oid, 'execute') or has_function_privilege('authenticated', q.oid, 'execute') open into p from pg_proc q where q.oid = to_regprocedure('security.entry_second_block_v1(text,jsonb,jsonb)');
  if p.md is distinct from '5b164d268bc5dc19134e09d82c1e5d02' or p.v <> 'i' or p.d or p.c is distinct from array['search_path=""'] then raise exception 's2352 read-back: security.entry_second_block_v1 is not the definition of this change'; end if;
  if p.open then raise exception 's2352 read-back: open to callers'; end if;
end $post$;
