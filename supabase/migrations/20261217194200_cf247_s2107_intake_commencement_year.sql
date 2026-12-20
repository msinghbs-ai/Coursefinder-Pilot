-- CF-247 s2107 Engine-ReaderGateMaintenance: an intake year is proved only by the year printed with the planned term in the course page's matched
-- intake wording; Admit now re-proves a dated calendar fill against the course's current evidence and records a re-proof receipt
-- (COORD-S1 release 94 §2 (P0); S3-UniAdmit 05:20; PC-20261221-0516-R93).
--   * Defect: Flinders 048599A, intake 5cc70da3 (receipt #91527, 04:50) was dated 1 March 2027 by the calendar fill. The page wording the plan
--     matched is "Applications for 2026 Now open. Commencement Semester 1, 2026."; 2027 appears only in navigation. The fresh read recorded no
--     year presence, so security.intake_fill_gate_v2 fell back to the whole page text (security.d74_quote_other_year_only_v1), where the
--     navigation's 2027 counted as printed.
--   * Fix 1: new security.intake_commencement_years_v1(text, periods): the years printed next to the planned term itself (the term then the
--     year, or the year then the term, with at most a few separators between) in the matched wording. The term words come from the approved
--     calendar's periods, never from code. In the gate, when the wording dates the planned term, the year being written must be one of those
--     years, else the row is held TARGET_YEAR_NOT_COMMENCEMENT. When the matched wording does not date the term, the container's retained
--     reading of the same stored page (page_text_v1, same content hash) is searched the same way. Navigation, fee, deadline and other years
--     elsewhere on the page never prove the commencement year. A page that never dates the term keeps the existing rule (s2100 3c); no day is
--     invented.
--   * Fix 2: in the Admit now intake step, each active dated calendar fill of the chosen courses (outside the rows this unit wrote, not
--     manually locked) is checked against the course's current bound evidence:
--       - a newer bound copy that passes every gate re-proves the value: the row takes the newer evidence and a re-proof receipt is written
--         (admin_control_events admit_now_intake_reproof, with the previous evidence and receipt kept); the value is not changed;
--       - a value that the current evidence does not prove is reported held NOT_PROVED_BY_CURRENT_EVIDENCE (never unchanged); it is not
--         changed or withdrawn here (a withdrawal is its own governed step).
-- No intake value is changed by this migration. G3 untouched. Nothing dropped or deleted. No catalogue value in code. No job, schedule or spend.
-- Replaces: the page-wide year presence as proof of an intake's commencement year in the calendar fill gate; an unchecked dated value in the
--   Admit now intake step
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2107-intake-commencement-year-contract.spec.mjs; rolled-back database test supabase/tests/s2107_intake_commencement_year.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function security.intake_commencement_years_v1(p_text text, p_periods text[])
returns integer[] language sql immutable set search_path to '' as $f$
  -- CF-247 s2107 (release 94 §2): the years printed next to a planned term ("Semester 1, 2026", "2027 Semester 1") in the matched wording.
  -- The term words are the calendar's own period labels; separators between term and year are limited to a few non-word characters.
  select coalesce(array_agg(distinct z.y order by z.y), '{}'::int[])
    from (select regexp_replace(regexp_replace(lower(btrim(p)), '([.^$*+?(){}|\[\]\\])', '\\\1', 'g'), '[ _-]+', '[ _-]*', 'g') lbl
            from unnest(coalesce(p_periods, '{}'::text[])) p where btrim(coalesce(p, '')) <> '') l
    cross join lateral (
      select (m)[1]::int y from regexp_matches(coalesce(p_text, ''), '\m' || l.lbl || '\M[^0-9a-z]{0,6}(20[0-9]{2})\M', 'gi') m
      union all
      select (m)[1]::int from regexp_matches(coalesce(p_text, ''), '\m(20[0-9]{2})[^0-9a-z]{0,6}' || l.lbl || '\M', 'gi') m) z
$f$;
comment on function security.intake_commencement_years_v1(text, text[]) is
  'CF-247 s2107: the years printed next to one of the planned terms in an intake''s matched page wording (term words from the approved calendar).';
revoke all on function security.intake_commencement_years_v1(text, text[]) from public, anon, authenticated;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2107 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2107 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- Fix 1: the gate takes the commencement year from the planned term in the matched wording
select pg_temp.cf_edit_def('security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure, '33dd6f98aad89ac31dac7759454329bf',
  array[
$oa$        v_text text; v_excl text; v_year int; v_years jsonb; v_cp jsonb;$oa$,
$ob$  if jsonb_typeof(v_years) = 'array' then
    if jsonb_array_length(v_years) > 0 and not (v_years @> to_jsonb(v_year)) then return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED'); end if;$ob$],
  array[
$na$        v_text text; v_excl text; v_year int; v_years jsonb; v_cp jsonb; v_block int[];  -- CF-247 s2107$na$,
$nb$  -- CF-247 s2107 (release 94 §2): when the matched wording dates the planned term, that year alone proves commencement; years elsewhere on the
  -- page (navigation, fees, deadlines, other editions) never do. Undated printed terms keep the rule below.
  v_block := security.intake_commencement_years_v1(p_page_text, p_periods);
  if cardinality(v_block) = 0 then  -- the matched wording does not date the term: the container's retained reading of the same page
    if v_text is null then
      select (array_agg(t.output->>'text' order by t.recorded_at desc))[1] into v_text from pipeline.reader_job_results t
       where t.evidence_id = i.evidence_id and t.route = 'page_text_v1' and t.evidence_sha256 = v_hash and t.status = 'ok' and nullif(t.output->>'text', '') is not null;
    end if;
    v_block := security.intake_commencement_years_v1(v_text, p_periods);
  end if;
  if cardinality(v_block) > 0 then
    if not (v_year = any (v_block)) then return jsonb_build_object('hold', 'TARGET_YEAR_NOT_COMMENCEMENT'); end if;
  elsif jsonb_typeof(v_years) = 'array' then
    if jsonb_array_length(v_years) > 0 and not (v_years @> to_jsonb(v_year)) then return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED'); end if;$nb$]);

-- Fix 2: Admit now re-proves dated calendar fills against the course's current evidence
select pg_temp.cf_edit_def('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure, '27b458c9d312313c859a0d0eec123152',
  array[
$oc$        v_rows uuid[]; v_courses uuid[]; v_dated int;$oc$,
$od$  -- then the empty dates the intake dates writer can fill (the course's page and the university's calendar; a day is never inferred)$od$],
  array[
$nc$        v_rows uuid[]; v_courses uuid[]; v_dated int;
        rp record; v_fams text[]; v_gate jsonb; v_rp_courses uuid[]; v_rp_fence jsonb; v_prev_receipt bigint; v_ev uuid;  -- CF-247 s2107$nc$,
$nd$  -- CF-247 s2107 (release 94 §2): re-proof. Each active dated calendar fill of the chosen courses that this unit did not write is checked with
  -- every gate against the course's current bound evidence. A newer bound copy that proves it takes the row (re-proof receipt, previous evidence
  -- and receipt kept; the value is unchanged). A value the current evidence does not prove is held NOT_PROVED_BY_CURRENT_EVIDENCE, never counted
  -- unchanged, and is not changed here.
  v_rp_courses := array(select distinct i.course_id from catalogue.course_intakes i join pipeline.course_intake_dates d on d.intake_id = i.id and d.outcome = 'filled'
                         where i.course_id = any (p_courses) and i.status = 'active' and i.start_date is not null and not (i.id = any (coalesce(v_rows, '{}'::uuid[])))
                           and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = i.course_id and m.field in ('intakes', 'all')));
  if cardinality(v_rp_courses) > 0 then
    v_fams := array(select distinct regexp_replace(lower(s.period), '[ _-]*[0-9]+$', '')
                      from security.calendar_dated_periods_v2(p_provider) s
                     where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$');
    v_rp_fence := security.mdg_governed_begin_v1('admit_now_reproof:' || p_unit, v_rp_courses, array['intakes'], null);
    perform security.mdg_present_v1(v_rp_fence);
    for rp in select i.id, i.course_id, i.evidence_id, i.intake_year, i.start_date, i.intake_label, d.periods, g.evidence_id bound_ev, e.source_url bound_url
               from catalogue.course_intakes i
               join pipeline.course_intake_dates d on d.intake_id = i.id and d.outcome = 'filled'
               left join pipeline.coverage_course_pages g on g.course_id = i.course_id and g.status = 'bound'
               left join pipeline.evidence_artifacts e on e.id = g.evidence_id
              where i.course_id = any (v_rp_courses) and i.status = 'active' and i.start_date is not null
                and i.course_id = any (array(select x::uuid from jsonb_array_elements_text(coalesce(v_rp_fence->'claimed', '[]'::jsonb)) x))
              order by i.course_id, i.start_date loop
      v_ev := coalesce(rp.bound_ev, rp.evidence_id);
      if v_ev is distinct from rp.evidence_id then
        update catalogue.course_intakes set evidence_id = v_ev where id = rp.id;  -- the gate reads the row's evidence; reverted below if it holds
      end if;
      v_gate := security.intake_fill_gate_v2(rp.id, rp.periods, security.intake_page_wording_v1(rp.course_id, v_ev, rp.bound_url), null, false, v_fams, rp.intake_year);
      if v_gate ? 'hold' then
        if v_ev is distinct from rp.evidence_id then update catalogue.course_intakes set evidence_id = rp.evidence_id where id = rp.id; end if;
        v := security.admit_now_hold_v1(v, 'NOT_PROVED_BY_CURRENT_EVIDENCE');
      elsif v_ev is distinct from rp.evidence_id then
        select max(ev.id) into v_prev_receipt from pipeline.course_intake_date_events ev where ev.intake_id = rp.id;  -- the fill's own receipt
        insert into pipeline.admin_control_events (area, action, target, detail, actor)
        values ('intakes', 'admit_now_intake_reproof', rp.id::text,
                jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now', 'unit', p_unit, 'table', 'catalogue.course_intakes', 'field', 'intakes',
                                   'write', 'reproof', 'row_id', rp.id, 'course_id', rp.course_id, 'provider_id', p_provider,
                                   'value', jsonb_build_object('intake_label', rp.intake_label, 'intake_year', rp.intake_year, 'start_date', rp.start_date),
                                   'before', jsonb_build_object('evidence_id', rp.evidence_id, 'intake_date_event', v_prev_receipt),
                                   'after', jsonb_build_object('evidence_id', v_ev), 'evidence', jsonb_build_object('id', v_ev),
                                   'reversible', true, 'reverse', jsonb_build_object('evidence_id', rp.evidence_id),
                                   'decision', 'COORD-S1 release 94 §2: an equal value re-proved from newer valid evidence; the previous receipt is kept'), p_actor);
        v_receipts := v_receipts + 1;
      end if;
    end loop;
    perform security.mdg_governed_end_v1(v_rp_fence, 'admit_now_intakes_reproof');
  end if;
  -- then the empty dates the intake dates writer can fill (the course's page and the university's calendar; a day is never inferred)$nd$]);

-- read-back
do $rb$
declare d text;
begin
  d := pg_get_functiondef('security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure);
  if strpos(d, 'v_block := security.intake_commencement_years_v1(p_page_text, p_periods);') = 0 or strpos(d, 'TARGET_YEAR_NOT_COMMENCEMENT') = 0 then
    raise exception 's2107 read-back: the gate does not take the commencement year from the matched wording'; end if;
  d := pg_get_functiondef('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure);
  if strpos(d, 'admit_now_intake_reproof') = 0 or strpos(d, 'NOT_PROVED_BY_CURRENT_EVIDENCE') = 0 then
    raise exception 's2107 read-back: Admit now does not re-prove dated fills'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2107 read-back: build drift is not empty'; end if;
end $rb$;
