-- CF-247 s2314 EntryResolve-CountryNotAvailable (name approved by COORD-S1, release 503 §5; the new outcome word on Website v3 and Zoho v3 approved by the Platform Admin, 30 Dec 2026 15:51 AEDT, recorded by COORD-S1).
-- Where an accepted Layer 4 decision records, in the university's own words, that a course is not available to applicants from a country, both v3 feeds still answered
-- "case_by_case" from the course's general entry line. security.entry_resolve_v3 now asks those decisions first:
--   * outcome 'not_available' (new), rule 'country_not_available', no rows; words (the statement itself), note, source_url and as_at.
--   * note is the document's whole printed row, so a counsellor reads beside it what the same row offers (another way in). Words of the document only.
--     security.course_not_international_row_v1 gives that row: the stored quote where it is a whole table row, else the full row from the stored reading of the same bytes; where neither
--     has it, the note is the statement alone, never a row cut in the middle.
--   * Words for some study levels (level_codes) close only a course of one of those levels; words without a level close the course (COORD-S1 release 507 §2).
--   * Only a decision with a country (scope 'country') and status 'accepted' counts. A reversed, rejected or replaced one is not read, so its answer goes by itself.
--   * Every later country decision answers the same way. No entry row is written.
-- Not covered: a course request without a country (the feeds give no entry answer then), and decisions for all international students or for a student visa.
-- The frozen v2 surface is untouched: security.entry_resolve_v1 and the v2 functions do not change (G3). Both v3 feeds and two Admin screens call the function; its signature stays.
-- Database only. No table, setting, job, rule or value. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: security.entry_resolve_v3(uuid,text), in place (one step added before the first); nothing else. New: security.course_not_international_row_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2314-entry-country-not-available-contract.spec.mjs; rolled-back database test supabase/tests/s2314_entry_country_not_available.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function security.course_not_international_row_v1(p_evidence uuid, p_sha256 text, p_quote text)
 returns text language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2314: the whole printed table row a stored statement was read from, or null where it is not a table row or the full row is not held. A stored quote may stop before the row ends
  select case when p_quote !~ '^\s*[|]' then null when p_quote ~ '[|]\s*$' then p_quote
              else (select z.line from (select t.recorded_at, coalesce(t.output #>> '{pdf,text}', t.output ->> 'text') txt from pipeline.reader_job_results t
                                         where t.evidence_id = p_evidence and t.evidence_sha256 = p_sha256 and t.route in ('pdf_tables', 'page_text_v1') and t.status = 'ok') r
                     cross join lateral regexp_split_to_table(r.txt, E'\n') z(line)
                     where left(z.line, length(p_quote)) = p_quote and z.line ~ '[|]\s*$' order by r.recorded_at desc limit 1) end
$function$;
revoke all on function security.course_not_international_row_v1(uuid, text, text) from public, anon, authenticated, service_role;

do $edit$
declare d text; a text; b text;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.entry_resolve_v3(uuid,text)'::regprocedure) is distinct from '3b36503f2534becdeeabec01465bc7d3' then
    raise exception 's2314 pre-flight: security.entry_resolve_v3 is not the definition this change edits'; end if;
  d := pg_get_functiondef('security.entry_resolve_v3(uuid,text)'::regprocedure);
  a := $x$v_ctx jsonb; v_kept jsonb;
$x$;
  b := $x$v_ctx jsonb; v_kept jsonb; v_closed jsonb;
$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2314: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $x$begin
  -- 1 an explicit course override: v1's answer as it stands
$x$;
  b := $x$begin
  -- 0 (CF-247 s2314 EntryResolve-CountryNotAvailable): an accepted Layer 4 decision says the university's own words close this course to applicants from this country, so no entry row
  -- answers for it, an override included. Words for some study levels close only a course of one of those levels, as the decision's own read does. It carries step 1, so website_v3_course
  -- never keeps v2's answer in its place. A reversed or replaced decision is not read. The note is the document's whole printed row, so what it offers instead is read beside it
  select jsonb_build_object('country', v_cc, 'step', 1, 'rule', 'country_not_available', 'outcome', 'not_available', 'rows', '[]'::jsonb,
                            'note', coalesce(btrim(security.course_not_international_row_v1(s.evidence_id, s.content_hash, s.quote), '| '), s.words),
                            'words', s.words, 'source_url', s.source_url, 'as_at', s.captured_at::date)
    into v_closed from pipeline.course_not_international_statements s join pipeline.course_not_international_items i on i.id = s.item_id and i.status = 'accepted' join ref.countries n on n.id = s.country_id
    join catalogue.courses k on k.id = s.course_id left join ref.study_levels l on l.id = k.study_level_id
   where s.course_id = p_course and s.scope = 'country' and n.iso_alpha2 = v_cc and (coalesce(cardinality(s.level_codes), 0) = 0 or upper(l.short_code) = any (s.level_codes))
   order by i.decided_at desc nulls last, i.id desc limit 1;
  if v_closed is not null then return v_closed; end if;
  -- 1 an explicit course override: v1's answer as it stands
$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2314: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  if (select md5(prosrc) from pg_proc where oid = 'security.entry_resolve_v3(uuid,text)'::regprocedure) is distinct from 'de8780f930de45feb65f371aac1603fc' then
    raise exception 's2314 read-back: security.entry_resolve_v3 is not the definition of this change'; end if;
end $edit$;
