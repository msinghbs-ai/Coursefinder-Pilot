-- CF-247 s2111 Engine-ReaderGateMaintenance: an intake's commencement year is proved only by the container's signed match for the course's
-- commencement block and term; Admit now re-proves only the eligible rows, on a current valid binding, after a freshness check and a day-level
-- comparison with the approved calendar (COORD-S1 release 96 item 1 (P0), decided by release 97 §1-2; S3-Build QA-10 07:12 on s2107; release 94 §2).
--   * Defect (a): s2107 gathered every year printed next to any planned term in the matched wording and accepted the target when it was any one of
--     them ("Commencement Semester 1, 2026. Tuition fees Semester 1, 2027" gave {2026, 2027} and allowed 2027), and, when the wording did not
--     date the term, searched the retained page text the same way ("2027 Semester 1 fees" proved 2027).
--   * Fix (a): new security.intake_commencement_year_proof_v1. The year is proved only by the container's signed match: the d74_proof intakes
--     rows of the evidence's own latest fields_v1 read on the confirmed intended reader build (security.reader_build_intended_v1), whose quote
--     is on the page, whose period is the planned term, and whose own quote (never its year_quote: a "year_basis: page" fact whose year comes
--     from a fee or other heading never proves a dated term) prints exactly the target year next to that term. The matched wording (not signed) can only refuse: any explicit other year next to the planned
--     term holds TARGET_YEAR_NOT_COMMENCEMENT; the target together with another year holds TARGET_YEAR_AMBIGUOUS; the same for signed
--     matches. The retained-page-text search is removed. A term no signed match dates keeps the approved calendar rule (s2100 3c), where
--     page-wide years only ever refuse. No day is invented.
--   * Defect (b): the s2107 re-proof loop excluded this unit's new rows only when choosing courses, then re-selected every dated fill on those
--     courses; it fell back to the row's own evidence when no binding existed; it treated any other id as newer; and it receipted the stored
--     start date without comparing it with the approved calendar's day.
--   * Fix (b): the eligible intake ids are fixed first (active, dated, calendar-filled, not written by this unit, no manual lock) and only those
--     ids enter the loop. Each needs the course's current valid binding (bound, a stored address, evidence still valid); no substitution. A bound
--     copy other than the row's own must be newer than it. The approved calendar's complete result for the row's term and year (exactly one start
--     date, day included) must equal the stored start date. Only then are the gates run on the bound copy. Otherwise the row is held
--     NOT_PROVED_BY_CURRENT_EVIDENCE with no receipt and no change. The re-proof receipt also records the calendar result it compared.
-- No intake value is changed by this migration. G3 untouched. Nothing dropped or deleted. No catalogue value in code (term words come from the
-- approved calendars and the planned periods). No job, schedule or spend.
-- Replaces: the s2107 matched-wording year set and retained-page-text year search as proof of commencement; the s2107 course-level re-proof
--   selection, prior-evidence fallback and day-blind equal-value receipt
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2111-intake-year-signed-match-contract.spec.mjs; rolled-back database test supabase/tests/s2111_intake_year_signed_match.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pin$
begin
  if md5(replace(pg_get_functiondef('security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure), chr(13), '')) <> 'd7fe39ef9fa4857d20c973153ce8440a' then
    raise exception 's2111 pre-check: intake_fill_gate_v2 changed since it was read'; end if;
  if md5(replace(pg_get_functiondef('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure), chr(13), '')) <> '25a16a09815a57f239fe1046ab6e6926' then
    raise exception 's2111 pre-check: admit_now_intakes_v1 changed since it was read'; end if;
end $pin$;

create or replace function security.intake_commencement_year_proof_v1(p_facts jsonb, p_wording text, p_periods text[], p_year integer)
returns jsonb language plpgsql immutable set search_path to '' as $f$
-- CF-247 s2111 (release 96 item 1(a)): the commencement year of one planned term.
--   p_facts: the container's signed intake facts for the evidence (period, quote); p_wording: the matched wording (refuses only);
--   p_periods: the planned term labels (from the approved calendar); p_year: the year being written.
-- Returns {"basis":"signed_match"} when a signed fact for the term prints exactly p_year next to it, {"hold": reason, "years": [...]} when a
-- signed fact or the wording prints another year next to the term, else {"basis":"undated"} (the approved calendar rule decides).
declare v_terms text[]; f jsonb; v_y int[]; v_signed int[] := '{}'; v_exact boolean := false; v_all int[];
begin
  v_terms := array(select distinct regexp_replace(lower(btrim(p)), '[ _-]+', ' ', 'g') from unnest(coalesce(p_periods, '{}'::text[])) p where btrim(coalesce(p, '')) <> '');
  if cardinality(v_terms) = 0 then return jsonb_build_object('basis', 'undated'); end if;
  for f in select x from jsonb_array_elements(case when jsonb_typeof(p_facts) = 'array' then p_facts else '[]'::jsonb end) x
            where jsonb_typeof(x) = 'object' and regexp_replace(lower(btrim(coalesce(x->>'period', ''))), '[ _-]+', ' ', 'g') = any (v_terms) loop
    v_y := security.intake_commencement_years_v1(f->>'quote', v_terms);
    if cardinality(v_y) > 0 then
      v_signed := v_signed || v_y;
      if v_y = array[p_year] then v_exact := true; end if;
    end if;
  end loop;
  v_all := array(select distinct y from unnest(v_signed || security.intake_commencement_years_v1(p_wording, v_terms)) y order by 1);
  if cardinality(v_all) > 0 and (p_year is null or v_all <> array[p_year]) then
    return jsonb_build_object('hold', case when p_year = any (v_all) then 'TARGET_YEAR_AMBIGUOUS' else 'TARGET_YEAR_NOT_COMMENCEMENT' end, 'years', to_jsonb(v_all));
  end if;
  if v_exact then return jsonb_build_object('basis', 'signed_match'); end if;
  return jsonb_build_object('basis', 'undated');
end $f$;
comment on function security.intake_commencement_year_proof_v1(jsonb, text, text[], integer) is
  'CF-247 s2111: the commencement year of a planned term: proved only by a signed container match for the term; the matched wording only refuses (other or ambiguous year).';
revoke all on function security.intake_commencement_year_proof_v1(jsonb, text, text[], integer) from public, anon, authenticated;

-- Fix (a): the gate
CREATE OR REPLACE FUNCTION security.intake_fill_gate_v2(p_intake uuid, p_periods text[], p_page_text text, p_deadline_quote text, p_takes_deadline boolean, p_families text[], p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2100: the reader path's gates for one planned calendar fill. Returns {} to apply, {"hold": reason} to hold the row, or
-- {"deadline_hold": reason} to apply the start but hold the closing date. p_families: the period family words the approved calendars use.
-- p_year: the year the fill would write (null: the row's own year, else the container's target year).
declare i record; v_out jsonb; v_code text; v_url text; v_hash text; v_named text[]; v_plan text[]; v_hedge jsonb; v_res jsonb := '{}'::jsonb;
        v_text text; v_excl text; v_year int; v_years jsonb; v_cp jsonb;
        v_facts jsonb; v_proof jsonb;  -- CF-247 s2111
begin
  select x.course_id, x.evidence_id, x.intake_year, c.course_code, c.provider_id into i
    from catalogue.course_intakes x join catalogue.courses c on c.id = x.course_id where x.id = p_intake;
  if i.course_id is null then return jsonb_build_object('hold', 'INTAKE_ROW_NOT_FOUND'); end if;
  -- 1. the row's own evidence was read by the container
  select r.output into v_out from pipeline.reader_job_item_results r
   where r.evidence_id = i.evidence_id and r.status = 'ok' order by r.recorded_at desc limit 1;
  if v_out is null then return jsonb_build_object('hold', 'INTAKE_EVIDENCE_NOT_READ'); end if;
  -- 2. GOLD2: the printed registry code is the course's own
  v_code := nullif(btrim(v_out->>'cricos'), '');
  if v_code is null or upper(v_code) <> upper(coalesce(i.course_code, '')) then return jsonb_build_object('hold', 'COURSE_IDENTITY_UNRESOLVED'); end if;
  -- 2a. variant (s2100): the printed code resolves to exactly one active course of the university, and it is this one (the reader's resolver)
  if (select array_agg(distinct cr.course_id) from catalogue.course_registrations cr
        join catalogue.courses c2 on c2.id = cr.course_id and c2.provider_id = i.provider_id and c2.lifecycle_status = 'active'
       where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = upper(v_code)) is distinct from array[i.course_id] then
    return jsonb_build_object('hold', 'VARIANT_MISMATCH');
  end if;
  select e.source_url, e.content_hash into v_url, v_hash from pipeline.evidence_artifacts e where e.id = i.evidence_id;
  -- 2b. binding (s2100): the course's own active official page, or a configured companion page whose stored copy is this course (as the reader path)
  v_cp := security.reader_rule_v1(i.provider_id, 'intakes', 'companion_pages', '[]'::jsonb);
  if v_url is null or not (
       exists (select from catalogue.course_links l where l.course_id = i.course_id and l.status = 'active' and l.link_type in ('official_course', 'official')
                 and security.d74_same_course_page_v1(i.provider_id, l.url, v_url))
       or (exists (select from catalogue.course_links l2 where l2.course_id = i.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
           and exists (select from jsonb_array_elements_text(case when jsonb_typeof(v_cp) = 'array' then v_cp else '[]'::jsonb end) cp where v_url ~ cp)
           and exists (select from security.stored_copy_identity_v1(i.provider_id, i.evidence_id) s where s.course_id = i.course_id))) then
    return jsonb_build_object('hold', 'OFFICIAL_COURSE_BINDING_MISSING');
  end if;
  -- 3. audience: not a domestic view (rule key all.domestic_view_patterns)
  if security.d74_domestic_course_url_v2(i.provider_id, v_url) then return jsonb_build_object('hold', 'AUDIENCE_DOMESTIC_VIEW'); end if;
  -- 3a. audience (s2100): the container proved the international view, as the reader path requires
  if v_out->'international_view' is distinct from 'true'::jsonb then return jsonb_build_object('hold', 'INTERNATIONAL_VIEW_UNPROVED'); end if;
  -- 3b. audience (s2100): the page does not exclude international students (rule key all.capture_domestic_patterns; no row: no words)
  v_excl := security.mapping_autobuild_alt_v1(security.reader_rule_v1(i.provider_id, 'all', 'capture_domestic_patterns', '[]'::jsonb));
  v_years := v_out->'year_presence'->'intake_years';
  if v_excl is not null or jsonb_typeof(v_years) is distinct from 'array' then
    -- the retained page reading (on the primary key: evidence and route), only when a check needs the page text
    select (array_agg(t.output->>'text' order by t.recorded_at desc))[1] into v_text from pipeline.reader_job_results t
     where t.evidence_id = i.evidence_id and t.route = 'page_text_v1' and t.evidence_sha256 = v_hash and t.status = 'ok' and nullif(t.output->>'text', '') is not null;
    v_text := coalesce(v_text, p_page_text);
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
    if jsonb_typeof(v_years) = 'array' then
      if jsonb_array_length(v_years) > 0 and not (v_years @> to_jsonb(v_year)) then return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED'); end if;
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

-- Fix (b): Admit now re-proof
CREATE OR REPLACE FUNCTION security.admit_now_intakes_v1(p_provider uuid, p_courses uuid[], p_unit uuid, p_actor uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 Admit now (on-demand tool): replacement of the same intake's different date, then security.intake_dates_apply_v1 for the chunk
declare v jsonb := security.admit_now_zero_v1(); v_res jsonb; h record; v_none int; n record; v_old jsonb; v_fence jsonb; v_held uuid[] := '{}'; v_receipts int := 0;
        v_rows uuid[]; v_courses uuid[]; v_dated int;
        rp record; v_fams text[]; v_gate jsonb; v_rp_courses uuid[]; v_rp_fence jsonb; v_prev_receipt bigint;  -- CF-247 s2107
        v_rp_ids uuid[]; v_cal date[]; v_terms text[];  -- CF-247 s2111
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select array(select (r #>> '{}')::uuid from jsonb_array_elements(coalesce(u.detail->'intake_rows', '[]'::jsonb)) r) into v_rows
    from pipeline.admit_now_units u where u.id = p_unit;
  v_courses := array(select distinct i.course_id from catalogue.course_intakes i where i.id = any (coalesce(v_rows, '{}'::uuid[])) and i.course_id = any (p_courses));
  if cardinality(v_courses) > 0 then
    v_fence := security.mdg_governed_begin_v1('admit_now:' || p_unit, v_courses, array['intakes'], null);
    perform security.mdg_present_v1(v_fence);
    -- a course is governed only when the fence claimed it; any other is held for the writer that holds it
    v_held := array(select c from unnest(v_courses) c where not c = any (array(select x::uuid from jsonb_array_elements_text(coalesce(v_fence->'claimed', '[]'::jsonb)) x)));
    for n in select i.* from catalogue.course_intakes i where i.id = any (v_rows) and i.course_id = any (v_courses) and i.status = 'active' order by i.course_id, i.start_date loop
      if n.course_id = any (v_held) then v := security.admit_now_hold_v1(v, 'HELD:FENCED'); continue; end if;
      select jsonb_agg(jsonb_build_object('intake_id', o.id, 'start_date', o.start_date, 'application_deadline', o.application_deadline, 'status', o.status,
                                          'evidence_id', o.evidence_id, 'source_intake_key', o.source_intake_key) order by o.id),
             count(*) filter (where o.start_date is not null)
        into v_old, v_dated
        from catalogue.course_intakes o
       where o.course_id = n.course_id and o.id <> n.id and o.status = 'active'
         and lower(btrim(o.intake_label)) = lower(btrim(n.intake_label)) and o.intake_year is not distinct from n.intake_year
         and o.campus_id is not distinct from n.campus_id and o.start_date is distinct from n.start_date;
      if v_old is not null then
        if exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = n.course_id and m.field in ('intakes', 'all')) then
          v := security.admit_now_hold_v1(v, 'MANUAL_LOCK'); continue;
        end if;
        update catalogue.course_intakes o set status = 'inactive' where o.id in (select (z->>'intake_id')::uuid from jsonb_array_elements(v_old) z) and o.status = 'active';
      end if;
      insert into pipeline.admin_control_events (area, action, target, detail, actor)
      values ('intakes', 'admit_now_intake_' || case when v_dated > 0 then 'replace' else 'fill' end, n.id::text,
              jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now', 'unit', p_unit, 'table', 'catalogue.course_intakes', 'field', 'intakes',
                                 'write', case when v_dated > 0 then 'replace' else 'fill' end, 'row_id', n.id, 'course_id', n.course_id, 'provider_id', p_provider,
                                 'before', coalesce(v_old, '[]'::jsonb),
                                 'after', jsonb_build_object('intake_id', n.id, 'intake_label', n.intake_label, 'intake_year', n.intake_year, 'start_date', n.start_date,
                                                             'campus_id', n.campus_id, 'evidence_id', n.evidence_id),
                                 'evidence', jsonb_build_object('id', n.evidence_id), 'reversible', true,
                                 'reverse', jsonb_build_object('reactivate', coalesce(v_old, '[]'::jsonb), 'deactivate', n.id),
                                 'decision', 'COORD-S1 release 69 §3 (Platform Admin overwrite rule): the same intake''s proved date replaces a different one'), p_actor);
      v_receipts := v_receipts + 1;
      if v_dated > 0 then v := jsonb_set(v, '{replaced}', to_jsonb((v->>'replaced')::int + 1));
      else v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + 1)); end if;
    end loop;
    perform security.mdg_governed_end_v1(v_fence, 'admit_now_intakes');
  end if;
  -- CF-247 s2107 (release 94 §2), s2111 (release 96 item 1(b); QA-10): re-proof. The eligible rows are fixed first, by id: each active dated
  -- calendar fill of the chosen courses that this unit did not write and no manual lock covers. Only those ids enter the loop. Each is checked
  -- against the course's current valid binding only (no fallback to the row's own older evidence):
  --   - no current valid binding, or a bound copy older than the row's own evidence: held NOT_PROVED_BY_CURRENT_EVIDENCE;
  --   - the approved calendar's complete result for the row's term and year (one start date, day included) must equal the stored start date,
  --     else held NOT_PROVED_BY_CURRENT_EVIDENCE;
  --   - then every gate on the bound copy. A newer bound copy that proves it takes the row (re-proof receipt, previous evidence and receipt kept;
  --     the value is unchanged). Anything else is held with no receipt and no change.
  v_rp_ids := array(select i.id from catalogue.course_intakes i join pipeline.course_intake_dates d on d.intake_id = i.id and d.outcome = 'filled'
                     where i.course_id = any (p_courses) and i.status = 'active' and i.start_date is not null and not (i.id = any (coalesce(v_rows, '{}'::uuid[])))
                       and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = i.course_id and m.field in ('intakes', 'all')));
  v_rp_courses := array(select distinct i.course_id from catalogue.course_intakes i where i.id = any (v_rp_ids));
  if cardinality(v_rp_courses) > 0 then
    v_fams := array(select distinct regexp_replace(lower(s.period), '[ _-]*[0-9]+$', '')
                      from security.calendar_dated_periods_v2(p_provider) s
                     where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$');
    v_rp_fence := security.mdg_governed_begin_v1('admit_now_reproof:' || p_unit, v_rp_courses, array['intakes'], null);
    perform security.mdg_present_v1(v_rp_fence);
    for rp in select i.id, i.course_id, i.evidence_id, i.intake_year, i.start_date, i.intake_label, d.periods, g.evidence_id bound_ev, e.source_url bound_url,
                     coalesce(e.captured_at, e.created_at) bound_at, (e.valid_to is null or e.valid_to > now()) bound_valid,
                     coalesce(o.captured_at, o.created_at) own_at
               from catalogue.course_intakes i
               join pipeline.course_intake_dates d on d.intake_id = i.id and d.outcome = 'filled'
               left join pipeline.coverage_course_pages g on g.course_id = i.course_id and g.status = 'bound'
               left join pipeline.evidence_artifacts e on e.id = g.evidence_id
               left join pipeline.evidence_artifacts o on o.id = i.evidence_id
              where i.id = any (v_rp_ids) and i.status = 'active' and i.start_date is not null
                and i.course_id = any (array(select x::uuid from jsonb_array_elements_text(coalesce(v_rp_fence->'claimed', '[]'::jsonb)) x))
              order by i.course_id, i.start_date, i.id loop
      -- a current valid binding, never the row's own evidence in its place
      if rp.bound_ev is null or nullif(btrim(coalesce(rp.bound_url, '')), '') is null or not coalesce(rp.bound_valid, false) then
        v := security.admit_now_hold_v1(v, 'NOT_PROVED_BY_CURRENT_EVIDENCE'); continue;
      end if;
      -- freshness before any change of evidence: another bound copy must be newer than the row's own evidence
      if rp.bound_ev is distinct from rp.evidence_id and (rp.bound_at is null or (rp.evidence_id is not null and (rp.own_at is null or rp.bound_at <= rp.own_at))) then
        v := security.admit_now_hold_v1(v, 'NOT_PROVED_BY_CURRENT_EVIDENCE'); continue;
      end if;
      -- the approved calendar's complete result for this term and year, day included, equals the stored value
      v_terms := array(select distinct regexp_replace(lower(btrim(p)), '[ _-]+', ' ', 'g') from unnest(coalesce(rp.periods, '{}'::text[])) p where btrim(coalesce(p, '')) <> '');
      v_cal := array(select distinct s.on_date from security.calendar_dated_periods_v2(p_provider) s
                      where s.kind = 'start' and s.year = rp.intake_year and s.year_ok is not false
                        and regexp_replace(lower(btrim(s.period)), '[ _-]+', ' ', 'g') = any (v_terms));
      if rp.intake_year is null or cardinality(v_terms) = 0 or cardinality(v_cal) <> 1 or v_cal[1] is null or v_cal[1] is distinct from rp.start_date then
        v := security.admit_now_hold_v1(v, 'NOT_PROVED_BY_CURRENT_EVIDENCE'); continue;
      end if;
      if rp.bound_ev is distinct from rp.evidence_id then
        update catalogue.course_intakes set evidence_id = rp.bound_ev where id = rp.id;  -- the gate reads the row's evidence; reverted below if it holds
      end if;
      v_gate := security.intake_fill_gate_v2(rp.id, rp.periods, security.intake_page_wording_v1(rp.course_id, rp.bound_ev, rp.bound_url), null, false, v_fams, rp.intake_year);
      if v_gate ? 'hold' then
        if rp.bound_ev is distinct from rp.evidence_id then update catalogue.course_intakes set evidence_id = rp.evidence_id where id = rp.id; end if;
        v := security.admit_now_hold_v1(v, 'NOT_PROVED_BY_CURRENT_EVIDENCE');
      elsif rp.bound_ev is distinct from rp.evidence_id then
        select max(ev.id) into v_prev_receipt from pipeline.course_intake_date_events ev where ev.intake_id = rp.id;  -- the fill's own receipt
        insert into pipeline.admin_control_events (area, action, target, detail, actor)
        values ('intakes', 'admit_now_intake_reproof', rp.id::text,
                jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now', 'unit', p_unit, 'table', 'catalogue.course_intakes', 'field', 'intakes',
                                   'write', 'reproof', 'row_id', rp.id, 'course_id', rp.course_id, 'provider_id', p_provider,
                                   'value', jsonb_build_object('intake_label', rp.intake_label, 'intake_year', rp.intake_year, 'start_date', rp.start_date),
                                   'calendar', jsonb_build_object('periods', to_jsonb(rp.periods), 'start_date', v_cal[1]),
                                   'before', jsonb_build_object('evidence_id', rp.evidence_id, 'intake_date_event', v_prev_receipt),
                                   'after', jsonb_build_object('evidence_id', rp.bound_ev), 'evidence', jsonb_build_object('id', rp.bound_ev),
                                   'reversible', true, 'reverse', jsonb_build_object('evidence_id', rp.evidence_id),
                                   'decision', 'COORD-S1 releases 94 §2 and 96 item 1: an equal value, day included, re-proved from newer valid evidence; the previous receipt is kept'), p_actor);
        v_receipts := v_receipts + 1;
      end if;
    end loop;
    perform security.mdg_governed_end_v1(v_rp_fence, 'admit_now_intakes_reproof');
  end if;
  -- then the empty dates the intake dates writer can fill (the course's page and the university's calendar; a day is never inferred)
  v_res := security.intake_dates_apply_v1(null, p_courses);
  if not coalesce((v_res->>'enabled')::boolean, false) then
    v := security.admit_now_hold_v1(v, 'INTAKE_APPLY_SWITCHED_OFF', cardinality(p_courses));
  else
    v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + coalesce((v_res->>'filled')::int, 0)));
    v_receipts := v_receipts + coalesce((v_res->>'looked_at')::int, 0);
    for h in select x.key, x.value from jsonb_array_elements(coalesce(v_res->'by_provider', '[]'::jsonb)) p, jsonb_each_text(coalesce(p->'held_by_reason', '{}'::jsonb)) x loop
      v := security.admit_now_hold_v1(v, upper(h.key), h.value::int);
    end loop;
  end if;
  select count(*) into v_none from unnest(p_courses) x(id)
   where not exists (select 1 from catalogue.course_intakes i where i.course_id = x.id and i.status = 'active');
  if v_none > 0 then v := security.admit_now_hold_v1(v, 'NO_INTAKE_ROW', v_none); end if;
  return v || jsonb_build_object('receipts', v_receipts);
end $function$;

-- read-back
do $rb$
declare d text;
begin
  d := pg_get_functiondef('security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure);
  if strpos(d, 'v_proof := security.intake_commencement_year_proof_v1(v_facts, p_page_text, p_periods, v_year);') = 0
     or strpos(d, 'v_block := security.intake_commencement_years_v1(v_text, p_periods);') > 0 then
    raise exception 's2111 read-back: the gate does not take the commencement year from the signed match only'; end if;
  d := pg_get_functiondef('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure);
  if strpos(d, 'where i.id = any (v_rp_ids) and i.status = ''active''') = 0 or strpos(d, 'coalesce(rp.bound_ev, rp.evidence_id)') > 0
     or strpos(d, 'v_cal[1] is distinct from rp.start_date') = 0 then
    raise exception 's2111 read-back: Admit now re-proof is not limited to eligible ids on a current binding with a day comparison'; end if;
  if has_function_privilege('authenticated', 'security.intake_commencement_year_proof_v1(jsonb,text,text[],integer)', 'execute')
     or has_function_privilege('authenticated', 'security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)', 'execute') then
    raise exception 's2111 read-back: a gate function is open to signed-in users'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2111 read-back: build drift is not empty'; end if;
end $rb$;
