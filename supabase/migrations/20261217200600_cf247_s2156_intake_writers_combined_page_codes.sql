-- CF-247 s2156 Engine-Writers (intakes): a course on a combined page is named by the read's signed cricos_codes, under the page identity check
-- (COORD-S1 release 137, P0, 22 Dec 2026 14:28 AEDT).
--   * Fault (live, 22 Dec 2026 14:27 AEDT). security.admit_now_intakes_v1 (insert path) and security.reader_job_admit_intakes_v1 (the cycle
--     writer) take a read for a course only when the read's single primary `cricos` equals the course's code. They never read `cricos_codes`.
--     The reader picks one primary code per page, so on a page that prints several courses' codes only one course can ever be written; the
--     others never get their proved start dates whatever the configuration (no reader rule key chooses the primary; RULE 0 §4).
--   * Fix: security.intake_read_names_course_v1(course, code, output, url), used by both writers in place of the primary-code test:
--       - the read's primary `cricos` equals the course's code: true, as before (no current write is withdrawn or newly refused);
--       - otherwise the course's code must be a non-blank JSON string element of the read's `cricos_codes` (a [null] array proves nothing)
--         AND security.course_page_check_v1(course, bound url) must return verdict pass, the same identity rule check_printed_own_code uses
--         since s2144/s2147. A shared_page, unproven, level or other refusal of the page check stays a refusal;
--       - a code absent from `cricos_codes` stays refused. Audience, year, calendar-scope, module and typed gates are unchanged.
--   * Live definitions edited (read 22 Dec 2026 16:30 AEDT; the migration stops if either differs):
--       security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)  definition md5 06e7c743e6c955e3e9a14c48df276a9b
--       security.reader_job_admit_intakes_v1(uuid,jsonb)       definition md5 d713a39fa6e5acd168b59d393ff98d46
-- No catalogue value: no university, address, course code, amount or date in this file. No value is written by this migration. G3 untouched
-- (neither writer is on the consumer surface). Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the primary-code-only identity test in security.admit_now_intakes_v1 (s2123/s2126 insert path) and security.reader_job_admit_intakes_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2156-intake-writers-combined-page-codes-contract.spec.mjs; rolled-back database test
-- supabase/tests/s2156_intake_writers_combined_page_codes.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function security.intake_read_names_course_v1(p_course uuid, p_code text, p_output jsonb, p_url text)
returns boolean
language plpgsql
stable
security definer
set search_path to ''
as $fn$
begin
  if p_course is null or nullif(btrim(coalesce(p_code, '')), '') is null or p_output is null then return false; end if;
  -- the read's primary code is the course's own: unchanged rule
  if upper(coalesce(p_output->>'cricos', '')) = upper(p_code) then return true; end if;
  -- a combined page: the course's own code is a non-blank string element of the signed cricos_codes ...
  if jsonb_typeof(p_output->'cricos_codes') is distinct from 'array' then return false; end if;
  if not exists (select 1 from jsonb_array_elements(p_output->'cricos_codes') x
                  where jsonb_typeof(x) = 'string' and btrim(x #>> '{}') <> '' and upper(btrim(x #>> '{}')) = upper(btrim(p_code))) then
    return false;
  end if;
  -- ... and the page identity check passes for this course and page (shared_page, unproven, level and the rest stay refusals)
  if nullif(btrim(coalesce(p_url, '')), '') is null then return false; end if;
  return coalesce(security.course_page_check_v1(p_course, p_url) ->> 'verdict', '') = 'pass';
end $fn$;
revoke all on function security.intake_read_names_course_v1(uuid, text, jsonb, text) from public, anon, authenticated;
comment on function security.intake_read_names_course_v1(uuid, text, jsonb, text) is 'CF-247 s2156 (release 137): a fields read names a course for the intake writers when its primary cricos is the course''s code, or the code is a non-blank element of its signed cricos_codes and security.course_page_check_v1 passes for the course and its bound page.';

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2156 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2156 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure, '06e7c743e6c955e3e9a14c48df276a9b',
  array[
$oa$        from (select distinct on (g.course_id) g.course_id, r.job_id, r.output, c.course_code, c.provider_id, g.evidence_id,$oa$,
$ob$       where z.signed and z.output->>'intake_status' = 'read' and upper(coalesce(z.output->>'cricos', '')) = upper(z.course_code)$ob$],
  array[
$na$        from (select distinct on (g.course_id) g.course_id, r.job_id, r.output, c.course_code, c.provider_id, g.evidence_id, g.url,$na$,
$nb$       -- CF-247 s2156 (release 137): the primary code, or the signed cricos_codes under the page identity check (a combined page)
       where z.signed and z.output->>'intake_status' = 'read' and security.intake_read_names_course_v1(z.course_id, z.course_code, z.output, z.url)$nb$]);

select pg_temp.cf_edit_def('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure, 'd713a39fa6e5acd168b59d393ff98d46',
  array[
$oc$and upper(res.output->>'cricos') = upper(c.course_code)$oc$],
  array[
$nc$and security.intake_read_names_course_v1(g.course_id, c.course_code, res.output, g.url)  -- CF-247 s2156 (release 137)$nc$]);

-- read-back
do $rb$
declare a text := pg_get_functiondef('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure);
        w text := pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure);
begin
  if strpos(a, 'security.intake_read_names_course_v1(z.course_id, z.course_code, z.output, z.url)') = 0 or strpos(a, 'g.evidence_id, g.url,') = 0
     or strpos(a, 'upper(coalesce(z.output->>''cricos'', '''')) = upper(z.course_code)') > 0 then
    raise exception 's2156 read-back: security.admit_now_intakes_v1 does not use the combined-page identity test'; end if;
  if strpos(w, 'security.intake_read_names_course_v1(g.course_id, c.course_code, res.output, g.url)') = 0
     or strpos(w, 'upper(res.output->>''cricos'') = upper(c.course_code)') > 0 then
    raise exception 's2156 read-back: security.reader_job_admit_intakes_v1 does not use the combined-page identity test'; end if;
end $rb$;
