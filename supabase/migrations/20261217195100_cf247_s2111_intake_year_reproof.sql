-- CF-247 s2111 Engine-ReaderGateMaintenance: an intake's commencement year is taken only from a commencement statement of the matched wording,
-- never from fee, deadline or other lines and never from the whole page; Admit now re-proves only the eligible rows, from a current newer
-- binding, when the approved calendar still gives the same day (COORD-S1 release 96 §1 (P0); S3-Build QA-10 21 Dec 07:12 on s2107).
--   * Defect 1 (QA-10 1): security.intake_commencement_years_v1 gathers every year printed next to a planned term anywhere in the matched
--     wording, and the gate falls back to the retained page text. "Commencement Semester 1, 2026. Tuition fees Semester 1, 2027" gives
--     {2026, 2027} and lets 2027 through; "2027 Semester 1 fees" dates an undated term from a fee line.
--   * Fix 1: new security.intake_commencement_years_v2(provider, wording, periods). The matched wording is split into statements (sentence
--     ends, semicolons, list bars and line breaks). A statement counts only when it carries one of the university's configured start words
--     (reader rule keys intakes.calendar_start_words and intakes.autobuild_label_patterns) and none of its skip words (intakes.calendar_skip_words:
--     deadlines, census, orientation and the like). In those statements, the years printed next to the planned term are the commencement years.
--     One statement that pairs the planned term with more than one year is ambiguous. The gate holds TARGET_YEAR_AMBIGUOUS for an ambiguous
--     statement and TARGET_YEAR_NOT_COMMENCEMENT for an explicit other year. The fallback to the retained page text is removed. A wording with no
--     dated commencement statement keeps the approved undated rule (s2100 3c) unchanged. No word is written in code.
--   * Defect 2 (QA-10 2): the Admit now re-proof loop excluded this unit's own rows only when choosing courses, then reselected every dated fill
--     on them; it used the row's own evidence when no binding existed; it treated any other evidence id as newer; and it gave a receipt
--     without comparing the stored day to the approved calendar.
--   * Fix 2: the eligible intake ids are carried into the loop (this unit's own rows and locked courses stay out). A row needs a current bound
--     page (else held NO_CURRENT_BINDING); a different bound copy must be captured after the row's evidence (else held BOUND_EVIDENCE_NOT_NEWER);
--     the approved calendar must give exactly one start date for the row's term and year, equal to the stored date, day included (else held
--     CALENDAR_DATE_DIFFERS). These checks run before the row's evidence is touched; a held row is not changed and gets no receipt.
-- No intake value is changed by this migration. G3 untouched. Nothing dropped or deleted. No catalogue value in code. No job, schedule or spend.
-- Replaces: security.intake_commencement_years_v1 in the calendar fill gate (all statements, page-text fallback); the s2107 re-proof selection
--   and binding substitution
-- Retires: nothing (security.intake_commencement_years_v1 is kept until its 14-day window; no caller after this)
-- Guards: tests/uat/cf-247-s2111-intake-year-reproof-contract.spec.mjs; rolled-back database test supabase/tests/s2111_intake_year_reproof.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function security.intake_commencement_years_v2(p_provider uuid, p_text text, p_periods text[])
returns jsonb language sql stable security definer set search_path to '' as $f$
  -- CF-247 s2111 (release 96 §1): {years, ambiguous}. The years printed next to a planned term in the commencement statements of the matched
  -- wording: statements with one of the university's start words and none of its skip words (reader rules). ambiguous: one statement pairs the
  -- planned term with more than one year.
  with w as (
    select coalesce(array_agg(x) filter (where btrim(x) <> ''), '{}'::text[]) a from (
      select jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'calendar_start_words', '[]'::jsonb)) = 'array'
                                            then security.reader_rule_v1(p_provider, 'intakes', 'calendar_start_words', '[]'::jsonb) else '[]'::jsonb end)
      union
      select jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'autobuild_label_patterns', '[]'::jsonb)) = 'array'
                                            then security.reader_rule_v1(p_provider, 'intakes', 'autobuild_label_patterns', '[]'::jsonb) else '[]'::jsonb end)) s(x)),
  k as (
    select coalesce(array_agg(x) filter (where btrim(x) <> ''), '{}'::text[]) a
      from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'calendar_skip_words', '[]'::jsonb)) = 'array'
                                          then security.reader_rule_v1(p_provider, 'intakes', 'calendar_skip_words', '[]'::jsonb) else '[]'::jsonb end) x),
  l as (
    select regexp_replace(regexp_replace(lower(btrim(p)), '([.^$*+?(){}|\[\]\\])', '\\\1', 'g'), '[ _-]+', '[ _-]*', 'g') lbl
      from unnest(coalesce(p_periods, '{}'::text[])) p where btrim(coalesce(p, '')) <> ''),
  st as (
    select row_number() over () n, s from regexp_split_to_table(coalesce(p_text, ''), '(?:[.;!?](?=\s|$)|\||\n)+') s
     where exists (select 1 from w, unnest(w.a) x where s ~* ('\m(?:' || x || ')'))
       and not exists (select 1 from k, unnest(k.a) x where s ~* ('\m(?:' || x || ')'))),
  y as (
    select st.n, (m)[1]::int yr from st, l, regexp_matches(st.s, '\m' || l.lbl || '\M[^0-9a-z]{0,6}(20[0-9]{2})\M', 'gi') m
    union all
    select st.n, (m)[1]::int from st, l, regexp_matches(st.s, '\m(20[0-9]{2})[^0-9a-z]{0,6}' || l.lbl || '\M', 'gi') m)
  select jsonb_build_object(
    'years', coalesce((select jsonb_agg(distinct y.yr order by y.yr) from y), '[]'::jsonb),
    'ambiguous', coalesce((select bool_or(c > 1) from (select count(distinct y.yr) c from y group by y.n) z), false))
$f$;
comment on function security.intake_commencement_years_v2(uuid, text, text[]) is
  'CF-247 s2111: the commencement years of an intake''s matched wording: years printed next to a planned term in statements with a configured start word and no skip word; ambiguous when one statement gives the term more than one year.';
revoke all on function security.intake_commencement_years_v2(uuid, text, text[]) from public, anon, authenticated;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2111 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2111 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- Fix 1: the gate takes the commencement year only from commencement statements of the matched wording
select pg_temp.cf_edit_def('security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure, 'd7fe39ef9fa4857d20c973153ce8440a',
  array[
$oa$        v_text text; v_excl text; v_year int; v_years jsonb; v_cp jsonb; v_block int[];  -- CF-247 s2107$oa$,
$ob$  v_block := security.intake_commencement_years_v1(p_page_text, p_periods);
  if cardinality(v_block) = 0 then  -- the matched wording does not date the term: the container's retained reading of the same page
    if v_text is null then
      select (array_agg(t.output->>'text' order by t.recorded_at desc))[1] into v_text from pipeline.reader_job_results t
       where t.evidence_id = i.evidence_id and t.route = 'page_text_v1' and t.evidence_sha256 = v_hash and t.status = 'ok' and nullif(t.output->>'text', '') is not null;
    end if;
    v_block := security.intake_commencement_years_v1(v_text, p_periods);
  end if;
$ob$],
  array[
$na$        v_text text; v_excl text; v_year int; v_years jsonb; v_cp jsonb; v_block int[];  -- CF-247 s2107
        v_cy jsonb;  -- CF-247 s2111$na$,
$nb$  -- CF-247 s2111 (release 96 §1): only commencement statements of the matched wording date the term (configured start words, no skip words);
  -- an ambiguous statement holds; there is no fallback to the page text
  v_cy := security.intake_commencement_years_v2(i.provider_id, p_page_text, p_periods);
  if coalesce((v_cy->>'ambiguous')::boolean, false) then return jsonb_build_object('hold', 'TARGET_YEAR_AMBIGUOUS'); end if;
  v_block := array(select (x #>> '{}')::int from jsonb_array_elements(coalesce(v_cy->'years', '[]'::jsonb)) x);
$nb$]);

-- Fix 2: Admit now re-proves only the eligible rows, from a current newer binding, when the approved calendar gives the same day
select pg_temp.cf_edit_def('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure, '25a16a09815a57f239fe1046ab6e6926',
  array[
$oc$        rp record; v_fams text[]; v_gate jsonb; v_rp_courses uuid[]; v_rp_fence jsonb; v_prev_receipt bigint; v_ev uuid;  -- CF-247 s2107$oc$,
$od$  v_rp_courses := array(select distinct i.course_id from catalogue.course_intakes i join pipeline.course_intake_dates d on d.intake_id = i.id and d.outcome = 'filled'
                         where i.course_id = any (p_courses) and i.status = 'active' and i.start_date is not null and not (i.id = any (coalesce(v_rows, '{}'::uuid[])))
                           and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = i.course_id and m.field in ('intakes', 'all')));$od$,
$oe$    v_rp_fence := security.mdg_governed_begin_v1('admit_now_reproof:' || p_unit, v_rp_courses, array['intakes'], null);$oe$,
$of$              where i.course_id = any (v_rp_courses) and i.status = 'active' and i.start_date is not null
                and i.course_id = any$of$,
$og$      v_ev := coalesce(rp.bound_ev, rp.evidence_id);
      if v_ev is distinct from rp.evidence_id then
        update catalogue.course_intakes set evidence_id = v_ev where id = rp.id;  -- the gate reads the row's evidence; reverted below if it holds
      end if;$og$],
  array[
$nc$        rp record; v_fams text[]; v_gate jsonb; v_rp_courses uuid[]; v_rp_fence jsonb; v_prev_receipt bigint; v_ev uuid;  -- CF-247 s2107
        v_rp_ids uuid[]; v_cal jsonb; v_days date[];  -- CF-247 s2111$nc$,
$nd$  -- CF-247 s2111 (release 96 §1): the eligible rows themselves are carried into the loop, not only their courses
  v_rp_ids := array(select distinct i.id from catalogue.course_intakes i join pipeline.course_intake_dates d on d.intake_id = i.id and d.outcome = 'filled'
                     where i.course_id = any (p_courses) and i.status = 'active' and i.start_date is not null and not (i.id = any (coalesce(v_rows, '{}'::uuid[])))
                       and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = i.course_id and m.field in ('intakes', 'all')));
  v_rp_courses := array(select distinct i.course_id from catalogue.course_intakes i where i.id = any (v_rp_ids));$nd$,
$ne$    v_rp_fence := security.mdg_governed_begin_v1('admit_now_reproof:' || p_unit, v_rp_courses, array['intakes'], null);
    -- s2111: the approved calendar's start dates, to compare the stored day with before any receipt
    v_cal := (select coalesce(jsonb_agg(jsonb_build_object('period', lower(s.period), 'year', s.year, 'on_date', s.on_date)), '[]'::jsonb)
                from security.calendar_dated_periods_v2(p_provider) s where s.kind = 'start' and s.on_date is not null);$ne$,
$nf$              where i.id = any (v_rp_ids) and i.course_id = any (v_rp_courses) and i.status = 'active' and i.start_date is not null
                and i.course_id = any$nf$,
$ng$      -- s2111: a current binding is required (the row's own evidence is never substituted), a different bound copy must be newer, and the
      -- approved calendar must give exactly this day for the row's term and year; each is checked before the row is touched
      if rp.bound_ev is null then v := security.admit_now_hold_v1(v, 'NO_CURRENT_BINDING'); continue; end if;
      v_ev := rp.bound_ev;
      if v_ev is distinct from rp.evidence_id
         and (select coalesce(e2.captured_at, e2.created_at) from pipeline.evidence_artifacts e2 where e2.id = v_ev)
             <= (select coalesce(e3.captured_at, e3.created_at) from pipeline.evidence_artifacts e3 where e3.id = rp.evidence_id) is not false then
        v := security.admit_now_hold_v1(v, 'BOUND_EVIDENCE_NOT_NEWER'); continue;
      end if;
      v_days := array(select distinct (c->>'on_date')::date from jsonb_array_elements(v_cal) c
                       where (c->>'year')::int = rp.intake_year and c->>'period' = any (array(select lower(btrim(p)) from unnest(rp.periods) p)));
      if cardinality(v_days) <> 1 or v_days[1] is distinct from rp.start_date then
        v := security.admit_now_hold_v1(v, 'CALENDAR_DATE_DIFFERS'); continue;
      end if;
      if v_ev is distinct from rp.evidence_id then
        update catalogue.course_intakes set evidence_id = v_ev where id = rp.id;  -- the gate reads the row's evidence; reverted below if it holds
      end if;$ng$]);

-- read-back
do $rb$
declare d text;
begin
  d := pg_get_functiondef('security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure);
  if strpos(d, 'security.intake_commencement_years_v2(i.provider_id, p_page_text, p_periods)') = 0 or strpos(d, 'intake_commencement_years_v1') > 0
     or strpos(d, '''TARGET_YEAR_AMBIGUOUS''') = 0 then
    raise exception 's2111 read-back: the gate does not take the year from commencement statements only'; end if;
  d := pg_get_functiondef('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure);
  if strpos(d, 'where i.id = any (v_rp_ids)') = 0 or strpos(d, '''NO_CURRENT_BINDING''') = 0 or strpos(d, '''BOUND_EVIDENCE_NOT_NEWER''') = 0
     or strpos(d, '''CALENDAR_DATE_DIFFERS''') = 0 or strpos(d, 'coalesce(rp.bound_ev, rp.evidence_id)') > 0 then
    raise exception 's2111 read-back: the re-proof loop is not the s2111 loop'; end if;
  if security.intake_commencement_years_v2(null, 'Commencement Semester 1, 2026. Tuition fees Semester 1, 2027', array['semester 1']) is distinct from
     jsonb_build_object('years', jsonb_build_array(2026), 'ambiguous', false) then
    raise exception 's2111 read-back: a fee line still dates the term'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2111 read-back: build drift is not empty'; end if;
end $rb$;
