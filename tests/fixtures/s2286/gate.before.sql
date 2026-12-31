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
        v_ywords text; v_signed text;  -- CF-247 s2236
        v_card jsonb;  -- CF-247 s2284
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
  -- CF-247 s2284 (release 464 §2): a page of award cards (rule key intakes.award_cards; no value: nothing here changes): the code and the start wording are those of the
  -- course's own international card and of nothing else on the page; the variant check below still asks that the code is this one course's
  v_card := security.intake_award_card_v1(i.course_id, i.evidence_id);
  if v_card->>'state' = 'refuse' then return jsonb_build_object('hold', 'AWARD_CARD_NOT_PROVED'); end if;
  if v_card->>'state' = 'own' then v_code := v_card->>'code'; p_page_text := left(v_card->>'wording', 600); end if;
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
end $function$
