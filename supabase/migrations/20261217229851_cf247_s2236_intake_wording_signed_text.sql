-- CF-247 s2236 IntakeWording-FromSignedText with IntakeGate-YearBesideStartWords (general engine fixes, approved by name by COORD-S1 under
-- item 2 of the Platform Admin's 26 Dec 2026 list: release 407 §1 with release 403 §1; one pull request, because neither gives a start without the
-- other). Database only; no screen, no frozen API, no job.
--   (a) IntakeWording-FromSignedText (407 §1). security.intake_page_wording_v1 reads pipeline.coverage_course_pages.candidates.intake_context,
--       which only the old coverage-sweep reader wrote (its jobs are off), so every page bound since has no wording and the planner answers "no
--       stored reading of the page's intake wording" although the signed page text is stored. The body moves unchanged into the new
--       security.intake_page_wording_v2, which returns the wording and its source. Only when there is no such wording, v2 takes the start lines
--       from the signed page_text_v1 reading of the intake's own copy (the same evidence and the same content hash; no other copy is read): every
--       line that a label pattern of the new rule key intakes.wording_label_patterns matches, with the lines under it, up to the setting
--       intake_dates.wording_lines_after_label (G2) and never past the next label line; blank lines straight after the label are skipped, and a
--       blank line ends the block only after at least one line under the label (release 412 §1; pure security.intake_wording_signed_lines_v1).
--       No label pattern: no wording, a gap as today. v1 keeps its signature and returns v2's wording, so the planner's other-date, general-wording
--       and rolling checks run on it unchanged. The wording fingerprint (security.intake_wording_fp_v1) takes the source with the text when the
--       source is the signed reading, so those rows are looked at again; a row whose wording comes from intake_context keeps its fingerprint.
--   (b) IntakeGate-YearBesideStartWords (403 §1). security.intake_fill_gate_v2 step 3c refuses when the page-wide year list
--       (year_presence.intake_years, every 20xx on the page) lacks the year being dated, so a copyright or guide-edition year refuses a start the
--       approved calendar dates. With the new rule key intakes.year_context_words set, that list may refuse only through a year printed on a line
--       with a start, intake or period word, or on the line next to it, in the signed reading of the same bytes (pure
--       security.intake_years_beside_words_v1, decided in security.intake_page_years_refuse_v1): any such year that is not the year being dated still refuses, and two years beside it refuse. The
--       signed-match step before it is unchanged. Nothing here proves a year. No value, or no signed reading: the page-wide list refuses as today.
--   The two rule keys are registered with no value; their values are configuration (security.reader_rule_set_v1), never code. The setting row is
--   the only other write. No catalogue value. G3 untouched. Nothing dropped or deleted. No table, job or schedule. No temporary objects. Spend: none.
--   Rebuilt on #2650 (release 431 §2): security.intake_fill_gate_v2 is s2240's live body (migration 20261217229833, prosrc md5 9199aa35) with
--   s2236's step 3c change merged in; s2240's step 2 identity lines are kept byte for byte. The pre-flight demands 9199aa35; the read-back ee548292.
-- Replaces: the empty-wording answer of security.intake_page_wording_v1 when intake_context is missing; the page-wide year refusal of
--   security.intake_fill_gate_v2 step 3c where intakes.year_context_words is set
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2236-intake-wording-signed-text-contract.spec.mjs; rolled-back database test supabase/tests/s2236_intake_wording_signed_text.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_page_wording_v1(uuid,uuid,text)'::regprocedure) is distinct from '099cc64f27e9633c614c4eadbc3caffb' then
    raise exception 's2236 pre-flight: security.intake_page_wording_v1 is not the live definition this change moves'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure) is distinct from '9199aa35e09defd0aad41c09dae70311' then
    raise exception 's2236 pre-flight: security.intake_fill_gate_v2 is not the live definition this change edits (s2224)'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_wording_fp_v1(uuid,uuid)'::regprocedure) is distinct from 'e7fd42a79056e2ea08bbdeab2e65ecf7' then
    raise exception 's2236 pre-flight: security.intake_wording_fp_v1 is not the live definition this change edits'; end if;
  if to_regprocedure('security.intake_page_wording_v2(uuid,uuid,text)') is not null or to_regprocedure('security.intake_wording_signed_lines_v1(text,text,integer)') is not null
     or to_regprocedure('security.intake_years_beside_words_v1(text,text)') is not null or to_regprocedure('security.intake_page_years_refuse_v1(jsonb,text,text,integer)') is not null then
    raise exception 's2236 pre-flight: a function this change adds already exists'; end if;
  if to_regprocedure('security.mapping_autobuild_alt_v1(jsonb)') is null or to_regprocedure('security.reader_rule_v1(uuid,text,text,jsonb)') is null
     or to_regprocedure('security.pipeline_num_v1(text,numeric)') is null then
    raise exception 's2236 pre-flight: a function this change calls is missing'; end if;
  if exists (select 1 from pipeline.reader_rule_keys where field = 'intakes' and rule_key in ('wording_label_patterns', 'year_context_words'))
     or exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'intake_dates.wording_lines_after_label') then
    raise exception 's2236 pre-flight: a rule key or the setting already exists'; end if;
  perform set_config('s2236.plan_md5', (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure), true);
  perform set_config('s2236.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2236.build_key', security.d74_build_key_v1(), true);
  perform set_config('s2236.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'intake_dates.wording_lines_after_label', 'Start wording: lines read under a label',
        'When a course page has no stored intake wording, the start wording is taken from the signed page text of the intake''s own copy: each line a label pattern (rule key intakes.wording_label_patterns) matches, with this many lines under it. Blank lines straight after the label are skipped; after a line under the label is read, reading stops earlier at a blank line, and always at the next label line. 0 reads the label line alone.',
        'number', '1'::jsonb, '0', '10', 'lines', 1031, 'Intake dates', 'security.intake_page_wording_v2 (s2236)',
        'CF-247 s2236 IntakeWording-FromSignedText (COORD-S1 release 407 §1)')
on conflict do nothing;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('intakes', 'wording_label_patterns', 'Start wording: label lines',
        'Regular expressions (case ignored) that match a whole label line the university prints before a course''s start wording (anchor with ^ and $ so a sentence that only mentions the word is not a label). When the page has no stored intake wording, the label line and the lines under it (setting intake_dates.wording_lines_after_label) in the signed page text of the intake''s own copy are the start wording the intake planner reads. Set per university or per country; with no value nothing is taken (a gap, as before).',
        'regex_list', null, 0, 'patterns', 'security.intake_page_wording_v2 (s2236 IntakeWording-FromSignedText)', true, 75,
        'CF-247 s2236 IntakeWording-FromSignedText (COORD-S1 release 407 §1)'),
       ('intakes', 'year_context_words', 'Start wording: words a refusing year must sit beside',
        'Regular expressions (case ignored) for the start, intake and period words. With a value, a year the page prints refuses a calendar start only when it is printed on a line with one of these words, or on the line next to it, and is not the year being dated (two years beside the words still refuse). A year printed elsewhere on the page, such as a copyright line, no longer refuses. Nothing here proves a year. Set per university, per country or globally; with no value every year printed on the page refuses as before.',
        'regex_list', null, 0, 'patterns', 'security.intake_fill_gate_v2 step 3c (s2236 IntakeGate-YearBesideStartWords)', true, 76,
        'CF-247 s2236 IntakeGate-YearBesideStartWords (COORD-S1 release 403 §1)')
on conflict do nothing;

-- (a) the start lines of a signed page text: each label line with the lines under it (pure)
create or replace function security.intake_wording_signed_lines_v1(p_text text, p_labels text, p_after integer)
returns text
language plpgsql
immutable
set search_path = ''
as $f$
declare v_lines text[]; n int; i int; j int; k int; v_blk text; v_out text[] := '{}';
begin
  if p_text is null or p_labels is null or btrim(p_labels) = '' then return null; end if;
  v_lines := regexp_split_to_array(p_text, E'\r?\n');
  n := coalesce(array_length(v_lines, 1), 0);
  for i in 1 .. n loop
    if btrim(v_lines[i]) <> '' and v_lines[i] ~* p_labels then
      v_blk := btrim(v_lines[i]);
      j := i + 1; k := 0;
      while j <= n and k < greatest(coalesce(p_after, 0), 0) loop
        if btrim(v_lines[j]) = '' then
          exit when k > 0;  -- release 412 §1: a blank line ends the block only after a line under the label; blank lines before the first are skipped
          j := j + 1;
          continue;
        end if;
        exit when v_lines[j] ~* p_labels;  -- the next label opens its own block
        v_blk := v_blk || ' ' || btrim(v_lines[j]);
        k := k + 1;
        j := j + 1;
      end loop;
      v_blk := regexp_replace(v_blk, '\s+', ' ', 'g');
      if not (v_blk = any (v_out)) then v_out := v_out || v_blk; end if;
    end if;
  end loop;
  return nullif(array_to_string(v_out, ' | '), '');
end
$f$;

-- (a) the course page's intake wording and where it came from: intake_context as before (s925, F-INT); else the signed reading of the intake's own copy
create or replace function security.intake_page_wording_v2(p_course uuid, p_evidence uuid, p_url text)
returns table (wording text, source text)
language plpgsql
stable
security definer
set search_path = ''
as $f$
declare
  v_gurl text; v_final text; v_ctx jsonb; v_match boolean := false; v_page text; v_fill text; v_src text;
  v_prov uuid; v_labels text; v_hash text; v_signed text;
begin
  -- the course's stored page (one row a course)
  select g.url, g.candidates->>'final_url', g.candidates->'intake_context' into v_gurl, v_final, v_ctx
    from pipeline.coverage_course_pages g where g.course_id = p_course;
  if found then
    if v_gurl = p_url or v_final = p_url then v_match := true;
    -- 12 Nov 2026 (F-INT): the same page with or without its trailing slash, or on another of the provider's own hosts (looked up only when needed)
    elsif v_gurl = any ((select security.course_page_url_variants_v1(co.provider_id, p_url) from catalogue.courses co where co.id = p_course)::text[]) then v_match := true;
    end if;
  end if;
  if v_match then
    v_page := (select string_agg(x, ' | ') from jsonb_array_elements_text(case when jsonb_typeof(v_ctx) = 'array' then v_ctx else '[]'::jsonb end) x);
  end if;
  if v_page is not null then
    v_src := 'intake_context';
  else
    -- CF-247 s2236 (release 407 §1): no stored wording, so the label lines of the signed page text of this intake's own copy (same evidence, same
    -- content hash; no other copy). The labels are configuration (intakes.wording_label_patterns); no label: no wording, a gap as before.
    select co.provider_id into v_prov from catalogue.courses co where co.id = p_course;
    v_labels := security.mapping_autobuild_alt_v1(security.reader_rule_v1(v_prov, 'intakes', 'wording_label_patterns', '[]'::jsonb));
    if v_labels is not null and p_evidence is not null then
      select e.content_hash into v_hash from pipeline.evidence_artifacts e where e.id = p_evidence;
      select (array_agg(t.output->>'text' order by t.recorded_at desc))[1] into v_signed from pipeline.reader_job_results t
       where t.evidence_id = p_evidence and t.route = 'page_text_v1' and t.evidence_sha256 = v_hash and t.status = 'ok' and nullif(t.output->>'text', '') is not null;
      v_page := security.intake_wording_signed_lines_v1(v_signed, v_labels, security.pipeline_num_v1('intake_dates.wording_lines_after_label', 1)::int);
      if v_page is not null then v_src := 'signed_text'; end if;
    end if;
  end if;
  v_fill := (select string_agg(f.quote, ' | ') from pipeline.field_enrich_items f
              where f.course_id = p_course and f.field = 'intakes' and f.state = 'filled' and f.evidence_id = p_evidence and nullif(btrim(f.quote), '') is not null);
  wording := case when v_page is null then v_fill when v_fill is null then v_page else v_page || ' | ' || v_fill end;
  source := case when v_page is not null then v_src when v_fill is not null then 'filled_quote' end;
  return next;
end
$f$;

create or replace function security.intake_page_wording_v1(p_course uuid, p_evidence uuid, p_url text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $f$
begin
  -- CF-247 s2236: the body is security.intake_page_wording_v2 (intake_context, else the signed reading of the intake's own copy); same signature and callers
  return (select w.wording from security.intake_page_wording_v2(p_course, p_evidence, p_url) w);
end
$f$;

-- (a) the wording fingerprint takes the source with the text when the wording is the signed reading, so those rows are looked at again
create or replace function security.intake_wording_fp_v1(p_course uuid, p_evidence uuid)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $f$
declare v_w text; v_src text;
begin
  select w.wording, w.source into v_w, v_src
    from security.intake_page_wording_v2(p_course, p_evidence, (select e.source_url from pipeline.evidence_artifacts e where e.id = p_evidence)) w;
  return md5(case when v_src = 'signed_text' then 'signed_text|' else '' end
             || coalesce((select string_agg(s, '|' order by s) from (select distinct s from unnest(string_to_array(v_w, ' | ')) s) z), ''));
end
$f$;

-- (b) the years printed on a line with the start words, or on the line next to it (pure)
create or replace function security.intake_years_beside_words_v1(p_text text, p_words text)
returns integer[]
language plpgsql
immutable
set search_path = ''
as $f$
declare v_lines text[]; n int; i int; j int; v_years int[] := '{}';
begin
  if p_text is null or p_words is null or btrim(p_words) = '' then return '{}'::int[]; end if;
  v_lines := regexp_split_to_array(p_text, E'\r?\n');
  n := coalesce(array_length(v_lines, 1), 0);
  for i in 1 .. n loop
    if v_lines[i] ~* p_words then
      for j in greatest(1, i - 1) .. least(n, i + 1) loop  -- fixed: release 403 defines it as the same line or the line next to it
        v_years := v_years || array(select m[1]::int from regexp_matches(v_lines[j], '\m(20[0-9]{2})\M', 'g') m);
      end loop;
    end if;
  end loop;
  return array(select distinct y from unnest(v_years) y order by y);
end
$f$;

-- (b) step 3c's decision (pure): with words and a signed reading, only a year beside the words that is not the year being dated refuses;
-- otherwise the page-wide list refuses when it is not empty and lacks that year (as before). It only refuses; it never proves a year.
create or replace function security.intake_page_years_refuse_v1(p_years jsonb, p_signed text, p_words text, p_year integer)
returns boolean
language sql
immutable
set search_path = ''
as $f$
  select case when p_words is not null and btrim(p_words) <> '' and nullif(p_signed, '') is not null
              then exists (select 1 from unnest(security.intake_years_beside_words_v1(p_signed, p_words)) y where y is distinct from p_year)
              else jsonb_typeof(p_years) = 'array' and jsonb_array_length(p_years) > 0 and not (p_years @> to_jsonb(p_year)) end
$f$;

-- (b) the gate: step 3c's page-wide list refuses only through a year beside the start words when intakes.year_context_words is set
create or replace function security.intake_fill_gate_v2(p_intake uuid, p_periods text[], p_page_text text, p_deadline_quote text, p_takes_deadline boolean, p_families text[], p_year integer)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
-- CF-247 s2100: the reader path's gates for one planned calendar fill. Returns {} to apply, {"hold": reason} to hold the row, or
-- {"deadline_hold": reason} to apply the start but hold the closing date. p_families: the period family words the approved calendars use.
-- p_year: the year the fill would write (null: the row's own year, else the container's target year).
declare i record; v_out jsonb; v_code text; v_url text; v_hash text; v_named text[]; v_plan text[]; v_hedge jsonb; v_res jsonb := '{}'::jsonb;
        v_text text; v_excl text; v_year int; v_years jsonb; v_cp jsonb;
        v_facts jsonb; v_proof jsonb;  -- CF-247 s2111
        v_ywords text; v_signed text;  -- CF-247 s2236
begin
  select x.course_id, x.evidence_id, x.intake_year, c.course_code, c.provider_id into i
    from catalogue.course_intakes x join catalogue.courses c on c.id = x.course_id where x.id = p_intake;
  if i.course_id is null then return jsonb_build_object('hold', 'INTAKE_ROW_NOT_FOUND'); end if;
  -- CF-247 s2127 (release 115 item 1(a)): a calendar date only for a course whose study level the declared calendar scope names
  if security.calendar_level_in_scope_v1(i.course_id, security.intakes_calendar_scope_v1(i.provider_id)) is not null then
    return jsonb_build_object('hold', upper(security.calendar_level_in_scope_v1(i.course_id, security.intakes_calendar_scope_v1(i.provider_id))));
  end if;
  -- 1. the row's own evidence was read by the container
  select r.output into v_out from pipeline.reader_job_item_results r
   where r.evidence_id = i.evidence_id and r.status = 'ok' order by r.recorded_at desc limit 1;
  if v_out is null then return jsonb_build_object('hold', 'INTAKE_EVIDENCE_NOT_READ'); end if;
  -- 2. GOLD2: the printed registry code is the course's own
  v_code := nullif(btrim(security.read_register_code_v1(i.provider_id, v_out)), '');  -- CF-247 s2224 stage 2
  if v_code is not null and upper(v_code) = upper(coalesce(i.course_code, '')) then
    -- 2a. variant (s2100): the printed code resolves to exactly one active course of the university, and it is this one (the reader's resolver)
    if (select array_agg(distinct cr.course_id) from catalogue.course_registrations cr
          join catalogue.courses c2 on c2.id = cr.course_id and c2.provider_id = i.provider_id and c2.lifecycle_status = 'active'
         where lower(cr.scheme) = any (security.course_register_schemes_v1(i.provider_id)) and upper(btrim(cr.registration_code)) = upper(v_code)) is distinct from array[i.course_id] then
      return jsonb_build_object('hold', 'VARIANT_MISMATCH');
    end if;
  -- CF-247 s2240 (release 417 §2): otherwise the stored copy's identity (security.course_identity_v2: register code, the university's own printed
  -- code or the exact unique title) must give exactly this course; an ambiguity, a contradiction or a page stating no register code (A14) gives
  -- no row and holds as before
  elsif (select array_agg(s.course_id) from security.course_identity_v2(i.provider_id, i.evidence_id) s) is distinct from array[i.course_id] then
    return jsonb_build_object('hold', 'COURSE_IDENTITY_UNRESOLVED');
  end if;
  select e.source_url, e.content_hash into v_url, v_hash from pipeline.evidence_artifacts e where e.id = i.evidence_id;
  -- 2b. binding (s2100): the course's own active official page, or a configured companion page whose stored copy is this course (as the reader path)
  v_cp := security.reader_rule_v1(i.provider_id, 'intakes', 'companion_pages', '[]'::jsonb);
  if v_url is null or not (
       exists (select from catalogue.course_links l where l.course_id = i.course_id and l.status = 'active' and l.link_type in ('official_course', 'official')
                 and security.d74_same_course_page_v1(i.provider_id, l.url, v_url))
       or (exists (select from catalogue.course_links l2 where l2.course_id = i.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
           and exists (select from jsonb_array_elements_text(case when jsonb_typeof(v_cp) = 'array' then v_cp else '[]'::jsonb end) cp where v_url ~ cp)
           and exists (select from security.course_identity_v2(i.provider_id, i.evidence_id) s where s.course_id = i.course_id))) then
    return jsonb_build_object('hold', 'OFFICIAL_COURSE_BINDING_MISSING');
  end if;
  -- 3. audience: not a domestic view (rule key all.domestic_view_patterns)
  if security.d74_domestic_course_url_v2(i.provider_id, v_url) then return jsonb_build_object('hold', 'AUDIENCE_DOMESTIC_VIEW'); end if;
  -- 3a. audience (s2100): the container proved the international view, as the reader path requires
  if v_out->'international_view' is distinct from 'true'::jsonb then return jsonb_build_object('hold', 'INTERNATIONAL_VIEW_UNPROVED'); end if;
  -- 3b. audience (s2100): the page does not exclude international students (rule key all.capture_domestic_patterns; no row: no words)
  v_excl := security.mapping_autobuild_alt_v1(security.reader_rule_v1(i.provider_id, 'all', 'capture_domestic_patterns', '[]'::jsonb));
  v_years := v_out->'year_presence'->'intake_years';
  -- CF-247 s2236 (release 403, IntakeGate-YearBesideStartWords): the start, intake and period words a refusing year must sit beside (rule key
  -- intakes.year_context_words; no value: the page-wide list refuses as before)
  v_ywords := security.mapping_autobuild_alt_v1(security.reader_rule_v1(i.provider_id, 'intakes', 'year_context_words', '[]'::jsonb));
  if v_excl is not null or jsonb_typeof(v_years) is distinct from 'array' or v_ywords is not null then
    -- the retained page reading (on the primary key: evidence and route), only when a check needs the page text
    select (array_agg(t.output->>'text' order by t.recorded_at desc))[1] into v_signed from pipeline.reader_job_results t
     where t.evidence_id = i.evidence_id and t.route = 'page_text_v1' and t.evidence_sha256 = v_hash and t.status = 'ok' and nullif(t.output->>'text', '') is not null;
    v_text := coalesce(v_signed, p_page_text);
  end if;
  if v_excl is not null and coalesce(v_text, '') ~* v_excl then return jsonb_build_object('hold', 'AUDIENCE_INTERNATIONAL_EXCLUDED'); end if;
  -- 3c. target year (s2100): the year being dated is one the page prints; a page that prints no year keeps the calendar's year
  v_year := coalesce(p_year, i.intake_year,
                     case when pg_input_is_valid(v_out->'year_presence'->>'target_year', 'integer') then (v_out->'year_presence'->>'target_year')::int end);
  if v_year is null then return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED'); end if;
  -- CF-247 s2111 (release 96 item 1(a); QA-10): the commencement year is proved only by the container's signed match for this course's
  -- commencement block and term (the d74_proof intakes rows of the evidence's own latest fields_v1 read on the confirmed intended reader build,
  -- quote on page; the fact's own quote, never its year_quote, so a fee or other heading never proves a dated term). The matched wording can only
  -- refuse: an explicit other year, or more than one year, next to the planned term holds the row. Whole-page year inference is gone (no
  -- search of the retained page text for a dated term). A term no signed match dates keeps the approved calendar rule below (s2100 3c).
  select coalesce(jsonb_agg(rw->'fact'), '[]'::jsonb) into v_facts
    from (select r.output from pipeline.reader_job_item_results r
           where r.evidence_id = i.evidence_id and r.status = 'ok' and r.route = 'fields_v1'
             and r.reader_build = (select b->>'build' from (select security.reader_build_intended_v1() b) z where b->>'state' = 'confirmed')
           order by r.recorded_at desc limit 1) o
    cross join lateral jsonb_array_elements(case when jsonb_typeof(o.output->'d74_proof'->'rows') = 'array' then o.output->'d74_proof'->'rows' else '[]'::jsonb end) x
    cross join lateral jsonb_array_elements(case when x->>'field' = 'intakes' and jsonb_typeof(x->'rows') = 'array' then x->'rows' else '[]'::jsonb end) rw
   where rw->'checks'->'quote_on_page' = 'true'::jsonb and jsonb_typeof(rw->'fact') = 'object';
  v_proof := security.intake_commencement_year_proof_v1(v_facts, p_page_text, p_periods, v_year);
  if v_proof ? 'hold' then return jsonb_build_object('hold', v_proof->>'hold'); end if;
  if v_proof->>'basis' is distinct from 'signed_match' then
    -- the approved calendar rule for a term the page does not date: page-wide years only ever refuse, never prove (s2100 3c)
    if jsonb_typeof(v_years) = 'array' or (nullif(btrim(v_ywords), '') is not null and nullif(v_signed, '') is not null) then
      -- CF-247 s2236 (release 403): with intakes.year_context_words set and a signed reading of the same bytes, only a year printed beside the start
      -- wording may refuse (security.intake_page_years_refuse_v1), whether or not the reading carries the page-wide year list (S1-Acceptance 29 Dec
      -- 13:12); otherwise the page-wide list, or with no list the whole-page check, refuses as before. Nothing here proves a year.
      if security.intake_page_years_refuse_v1(v_years, v_signed, v_ywords, v_year) then return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED'); end if;
    elsif security.d74_quote_other_year_only_v1(v_text, v_year) then
      return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED');
    end if;
  end if;
  -- 4. term family: when the page names any calendar family, the planned period's family must be one of them
  v_named := array(select f from unnest(coalesce(p_families, '{}'::text[])) f
                    where btrim(f) <> '' and coalesce(p_page_text, '') ~* ('\m' || regexp_replace(f, '[ _-]+', '[ _-]*', 'g') || 's?\M'));
  v_plan := array(select distinct regexp_replace(lower(btrim(p)), '[ _-]*[0-9]+$', '') from unnest(coalesce(p_periods, '{}'::text[])) p where btrim(p) <> '');
  if cardinality(v_named) > 0 and cardinality(v_plan) > 0 and not (v_plan <@ array(select lower(x) from unnest(v_named) x)) then
    return jsonb_build_object('hold', 'TERM_FAMILY_NOT_BOUND');
  end if;
  -- 5. a calendar closing date: never from a hedged sentence (rule key intakes.deadline_hedge_patterns); no rule set holds it
  if coalesce(p_takes_deadline, false) then
    v_hedge := security.reader_rule_v1(i.provider_id, 'intakes', 'deadline_hedge_patterns', null);
    if v_hedge is null or jsonb_typeof(v_hedge) <> 'array' or not exists (select 1 from jsonb_array_elements_text(v_hedge) h where btrim(h) <> '') then
      v_res := jsonb_build_object('deadline_hold', 'DEADLINE_HEDGE_RULE_NOT_SET');
    elsif exists (select 1 from jsonb_array_elements_text(v_hedge) h where btrim(h) <> '' and coalesce(p_deadline_quote, '') ~* h) then
      v_res := jsonb_build_object('deadline_hold', 'DEADLINE_NOT_PROVED_FOR_COURSE');
    end if;
  end if;
  return v_res;
end $function$;

revoke all on function security.intake_wording_signed_lines_v1(text, text, integer) from public, anon, authenticated;
revoke all on function security.intake_page_wording_v2(uuid, uuid, text) from public, anon, authenticated;
revoke all on function security.intake_years_beside_words_v1(text, text) from public, anon, authenticated;
revoke all on function security.intake_page_years_refuse_v1(jsonb, text, text, integer) from public, anon, authenticated;
revoke all on function security.intake_page_wording_v1(uuid, uuid, text) from public, anon, authenticated;
revoke all on function security.intake_wording_fp_v1(uuid, uuid) from public, anon, authenticated;
revoke all on function security.intake_fill_gate_v2(uuid, text[], text, text, boolean, text[], integer) from public, anon, authenticated;

do $rb$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure) is distinct from 'ee548292b631d73380854343034aa012' then
    raise exception 's2236 read-back: security.intake_fill_gate_v2 is not the definition written'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) is distinct from current_setting('s2236.plan_md5') then
    raise exception 's2236 read-back: the planner changed'; end if;
  -- (a) pure: one label line and the line under it; blank lines straight after a label are skipped (412 §1); a blank line after a line under the
  -- label and the next label end a block; a repeated block is kept once; no label: nothing
  if security.intake_wording_signed_lines_v1(E'Lead\nLABEL\nVALUE ONE\nOther\nLABEL\nVALUE ONE', '^LABEL$', 1) is distinct from 'LABEL VALUE ONE' then
    raise exception 's2236 read-back: the label line and the line under it are not taken once'; end if;
  if security.intake_wording_signed_lines_v1(E'LABEL\n\n\nVALUE\nMORE', '^LABEL$', 1) is distinct from 'LABEL VALUE'
     or security.intake_wording_signed_lines_v1(E'LABEL\n \nVALUE\n\nOTHER', '^LABEL$', 3) is distinct from 'LABEL VALUE'
     or security.intake_wording_signed_lines_v1(E'LABEL\n\nLABEL\nVALUE', '^LABEL$', 3) is distinct from 'LABEL | LABEL VALUE'
     or security.intake_wording_signed_lines_v1(E'LABEL\n\nVALUE', '^LABEL$', 0) is distinct from 'LABEL' then
    raise exception 's2236 read-back: blank lines after a label are not skipped, or a blank line after a value or the next label does not end a block'; end if;
  if security.intake_wording_signed_lines_v1(E'LABEL\nVALUE', null, 1) is not null or security.intake_wording_signed_lines_v1(E'A\nB', '^LABEL$', 1) is not null then
    raise exception 's2236 read-back: no label or no label line still gives wording'; end if;
  -- (b) pure: a year on the word's line or the line next to it, never one further away
  if security.intake_years_beside_words_v1(E'START 2026\nnext 2027\nfar\nfoot 2025', 'START') is distinct from array[2026, 2027]
     or security.intake_years_beside_words_v1(E'START\nx\nfoot 2025', 'START') is distinct from '{}'::int[]
     or security.intake_years_beside_words_v1(E'prev 2024\nSTART', 'START') is distinct from array[2024] then
    raise exception 's2236 read-back: the years beside the words are not the same line and the next one only'; end if;
  -- (b) release 403's four cases on step 3c's decision, target 2027, words W (invented shapes): a year in a footer only does not refuse; a 2026
  -- beside the start wording refuses; 2026 and 2027 both beside it refuse; a page that prints no year does not refuse (as today); no words or
  -- no signed reading: the page-wide list refuses as today
  if security.intake_page_years_refuse_v1('[2026]', E'W: S1; S2\nbody\nbody\nfooter 2026', 'W', 2027)
     or not security.intake_page_years_refuse_v1('[2026]', E'W\n2026 intake\nbody', 'W', 2027)
     or not security.intake_page_years_refuse_v1('[2026, 2027]', E'W 2026\n2027', 'W', 2027)
     or security.intake_page_years_refuse_v1('[]', E'W: S1; S2\nbody', 'W', 2027)
     or not security.intake_page_years_refuse_v1('[2026]', E'W: S1; S2\nbody\nbody\nfooter 2026', null, 2027)
     or not security.intake_page_years_refuse_v1('[2026]', null, 'W', 2027)
     or security.intake_page_years_refuse_v1('[2026, 2027]', null, null, 2027) then
    raise exception 's2236 read-back: step 3c''s decision does not give release 403''s four cases, or no longer refuses as before without words'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys k where k.field = 'intakes' and k.rule_key = 'wording_label_patterns' and k.value_kind = 'regex_list' and k.shown)
     or not exists (select 1 from pipeline.reader_rule_keys k where k.field = 'intakes' and k.rule_key = 'year_context_words' and k.value_kind = 'regex_list' and k.shown)
     or exists (select 1 from pipeline.reader_rules r where r.field = 'intakes' and r.rule_key in ('wording_label_patterns', 'year_context_words')) then
    raise exception 's2236 read-back: the rule keys are not registered as written, or hold a value'; end if;
  if not exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'intake_dates.wording_lines_after_label') then
    raise exception 's2236 read-back: the setting is missing'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2236.validator_md5') or security.d74_build_key_v1() is distinct from current_setting('s2236.build_key')
     or (select count(*)::text from cron.job where active) is distinct from current_setting('s2236.cron') then
    raise exception 's2236 read-back: the validator, the D74 build key or the active jobs changed'; end if;
end $rb$;
