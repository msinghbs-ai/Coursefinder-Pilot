-- CF-247 s2270 Intakes-PlanAcceptsOwnCopyIdentity (named and approved by COORD-S1 under item 2 of 26 Dec 2026, release 439 section 5; author lane S1-Build-3;
-- S1-Build numbers, merges and deploys). Generic engine: no university, country, address or date.
--   security.intake_dates_plan_v3 asks security.course_page_check_v1 whether the address behind an undated intake is the course's own page. That check
--   answers from the address, the page row and the codes printed. Where a page prints no code and its address is not the one bound to the course today, the
--   answer is "unproven" and the row is skipped, although the very copy the row cites proves the course by its name (GOLD2).
--   Change, one statement: an "unproven" answer passes when the row's own copy is matched to exactly this course by security.course_identity_v2, the same
--   identity the intake writers and the fill gate accept since s2240. "refuse" still refuses, as does a copy that proves no course, another or two.
--   Every later rule of the plan (named period, year, withdrawn value, offering, horizon) and security.intake_fill_gate_v2 before a write stay as they are.
--   Rows skipped earlier for this reason are looked at again when their own revisit date passes, as before.
-- Consumer API: untouched (G3). Nothing written by this migration; no job, schedule or setting changed. Nothing dropped or deleted. Spend: none.
-- Replaces: security.intake_dates_plan_v3 (one statement added; every other line is the live definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2270-intakes-plan-own-copy-contract.spec.mjs; rolled-back database test supabase/tests/s2270_intakes_plan_own_copy.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) is distinct from 'ebfbf7bf8e7c6a91aba91f04eab09559' then
    raise exception 's2270 pre-flight: security.intake_dates_plan_v3 is not the live definition this change edits'; end if;
end $pre$;

CREATE OR REPLACE FUNCTION security.intake_dates_plan_v3(p_course_ids uuid[] DEFAULT NULL::uuid[], p_limit integer DEFAULT NULL::integer)
 RETURNS TABLE(intake_id uuid, course_id uuid, provider_id uuid, proposal_id uuid, outcome text, reason text, periods text[], new_year integer, new_start date, new_deadline date, start_precision text, deadline_kind text, deadline_text text, start_quote text, deadline_quote text, before_value jsonb, page_quote text, calendar_evidence_id uuid, calendar_url text, rule text, calendar_set text, inputs_fp text, next_action text, next_revisit_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_lists boolean := security.pipeline_num_v1('intake_dates.name_period_lists', 0) = 1;
  v_unique boolean := security.pipeline_num_v1('intake_dates.month_unique_match', 0) = 1;
  -- Decision 271 (Rule B): providers listed here take the nearest main-teaching start (security.intake_nearest_start_v1); empty: none
  v_near uuid[] := coalesce((select array_agg(x::uuid) from pipeline.platform_toolset_settings s, jsonb_array_elements_text(s.value) x
                              where s.toolset_key = 'pipeline' and s.key = 'intake_dates.nearest_start_providers' and jsonb_typeof(s.value) = 'array'), '{}');
  v_near_days int := security.pipeline_num_v1('intake_dates.nearest_start_days', 35)::int;
  -- 13 Nov 2026 (Platform Admin decision, Intake Process Record §14): providers listed here take a named period's next start in the intake's month even when
  -- another named period starts sooner (Canterbury, Massey: "Semester 1 or 2 (February or July)"); empty: none
  v_next uuid[] := coalesce((select array_agg(x::uuid) from pipeline.platform_toolset_settings s, jsonb_array_elements_text(s.value) x
                              where s.toolset_key = 'pipeline' and s.key = 'intake_dates.next_cycle_period_providers' and jsonb_typeof(s.value) = 'array'), '{}');
  -- S2-INT s986 (23 Nov 2026): a university that holds intakes skipped with "the named period starts sooner in another month" is planned again under the
  -- month-stated rescue below; its rows carry ";rescue=1" in the inputs fingerprint, so they are looked at once more and no other university's rows are
  v_resc uuid[] := coalesce((select array_agg(distinct d.provider_id) from pipeline.course_intake_dates d
                              where d.outcome = 'skipped' and d.reason like 'the named period starts sooner%'), '{}');
  v_settings text := 'lists=' || v_lists::text || ';unique=' || v_unique::text || ';rules=fair-evidence-1';
  v_today date := (now() at time zone 'Australia/Melbourne')::date;  -- fixed: the calendar day in Australia (month roll-over)
  v_max_before int := security.pipeline_num_v1('intake_dates.deadline_max_days_before', 366)::int;
  v_limit int := coalesce(p_limit, security.pipeline_num_v1('batch.intake_dates_apply', 200)::int);
  -- direction 5 Nov 2026 15:50 §3: rows taken round by round, this many a university a round (focus rank first within a round)
  v_share int := greatest(1, security.pipeline_num_v1('intake_dates.provider_share', 25)::int);
  -- Platform Admin 5 Nov 2026 18:00: the approved pilot (run_now.cohort_top_au_universities) takes up to this many rows of each batch
  v_pilot uuid[] := case when p_course_ids is null then (select coalesce(array_agg((e->>'id')::uuid), '{}') from jsonb_array_elements(security.intake_ui_scopes_v1()) e) else '{}' end;
  v_pilot_rows int := floor(coalesce(p_limit, security.pipeline_num_v1('batch.intake_dates_apply', 200)::int) * least(100, greatest(0, security.pipeline_num_v1('intake_dates.pilot_batch_share', 60))) / 100.0)::int;
  -- P0 IQ-00313: a calendar date is taken only within this many months of today
  v_ahead int := greatest(1, security.pipeline_num_v1('intake_dates.max_months_ahead', 18)::int);
  v_page_admit boolean := security.pipeline_num_v1('intake_dates.page_date_admit', 0) = 1;  -- F-INT D1: a date printed on the course page, default off
  v_pd jsonb;
  r record; v_m int; v_year int; v_starts date[]; v_start date; v_pers text[]; v_sq text; v_dl date[]; v_dq text; v_roll text; v_url text; v_chk jsonb;
  v_raw text; v_pq text; v_named text[]; v_named_all text[]; v_spec text; v_generic boolean := false; v_rescued boolean := false; v_narrow date; v_cal jsonb := '[]'::jsonb; v_cal_provider uuid; v_n int; v_page_dates date[]; v_intl boolean;
begin
  for r in
    with prov as materialized (
      select distinct c.provider_id from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id
       where i.status = 'active' and c.lifecycle_status = 'active' and (p_course_ids is null or i.course_id = any (p_course_ids))
         and (i.intake_year is null or i.start_date is null or i.application_deadline is null)
         and exists (select 1 from pipeline.provider_policy_proposals p where p.provider_id = c.provider_id and p.kind = 'intake_calendar' and p.status = 'approved')),
    -- direction 5 Nov 2026 15:50 §3: when each university was last served, so a round that does not fit the batch starts with the one waiting longest
    sets as materialized (select prov.provider_id, security.calendar_set_v1(prov.provider_id) s,
                                 (select max(d.applied_at) from pipeline.course_intake_dates d where d.provider_id = prov.provider_id) served,
                                 -- s1555: when the university's intake calendar was last approved, and whether it is in a focus country (enrich.focus_countries)
                                 (select max(z.decided_at) from pipeline.provider_policy_proposals z where z.provider_id = prov.provider_id and z.kind = 'intake_calendar' and z.status = 'approved') approved_at,
                                 security.provider_in_focus_country_v1(prov.provider_id) focus_cc from prov)
    select q.id, q.course_id, q.provider_id, q.intake_label, q.intake_year, q.start_date, q.application_deadline, q.evidence_id, q.course_url, q.cal_set, q.fp, q.pdready, q.pdsfx from (
    select q0.*, row_number() over (partition by q0.pilot order by q0.rnd, q0.served nulls first, q0.frank nulls last, q0.provider_id, q0.course_id, q0.id) pilot_seq from (
    select i.id, i.course_id, c.provider_id, i.intake_label, i.intake_year, i.start_date, i.application_deadline, i.evidence_id, c.course_url, sets.s cal_set,
           security.intake_inputs_fp_v1(sets.s, i.evidence_id, c.course_url, v_settings || case when c.provider_id = any (v_near) then ';near=' || v_near_days else '' end || case when c.provider_id = any (v_next) then ';nextcycle=1' else '' end || case when c.provider_id = any (v_resc) then ';rescue=1' else '' end) fp, pd.ready pdready, pd.sfx pdsfx,
           ceil(row_number() over (partition by c.provider_id, pd.ready order by i.course_id, i.id)::numeric / v_share) rnd, sets.served, f.rank frank, c.provider_id = any (v_pilot) pilot,
           (sets.served is null or sets.served < sets.approved_at) fresh, sets.focus_cc
      from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id join sets on sets.provider_id = c.provider_id
      -- F-INT (10 Nov 2026): while intake_dates.page_date_admit is 1, an undated intake whose stored wording prints a dated candidate for its month is looked at now and taken first
      -- (a row the page route has already filled keeps the suffix, so its fingerprint is the same before and after the fill and it is not looked at again for that)
      cross join lateral (select r0.ready, r0.ready or (v_page_admit and i.start_date is not null and exists (select 1 from pipeline.course_intake_dates k0 where k0.intake_id = i.id and k0.rule = 'page-date-v1')) as sfx
                            from (select case when v_page_admit and i.start_date is null then security.intake_page_date_hint_v1(i.course_id, i.evidence_id, i.intake_label) else false end as ready) r0) pd
      left join pipeline.enrich_focus_providers f on f.provider_id = c.provider_id and f.in_focus
     where i.status = 'active' and c.lifecycle_status = 'active'
       and (p_course_ids is null or i.course_id = any (p_course_ids))
       and (i.intake_year is null or i.start_date is null or i.application_deadline is null)
       -- decision §7.9, §8: looked at again only when an input changed or the row's revisit time passed
       and not exists (select 1 from pipeline.course_intake_dates d where d.intake_id = i.id
                          and d.inputs_fp is not distinct from security.intake_inputs_fp_v1(sets.s, i.evidence_id, c.course_url, v_settings || case when c.provider_id = any (v_near) then ';near=' || v_near_days else '' end || case when c.provider_id = any (v_next) then ';nextcycle=1' else '' end || case when c.provider_id = any (v_resc) then ';rescue=1' else '' end || ';wording=' || security.intake_wording_fp_v1(i.course_id, i.evidence_id) || case when pd.sfx then ';pagedate=1' else '' end)
                          and (d.next_revisit_at is null or d.next_revisit_at > now()))
    ) q0) q
     -- the pilot's reserved rows first, then every other provider (focus first, longest waiting first), then any pilot rows beyond its share
     -- s1555 (Platform Admin 3 Dec 2026 09:43): a university whose calendar was approved after it was last served takes its first round before anything else, focus countries first
     order by case when q.fresh and q.rnd = 1 then 0 when q.pdready then 1 when q.pilot and q.pilot_seq <= v_pilot_rows then 2 when not q.pilot then 3 else 4 end,
              case when q.fresh and q.rnd = 1 and not q.focus_cc then 1 else 0 end,
              q.rnd, (q.frank is null), q.served nulls first, q.frank nulls last, q.provider_id, q.course_id, q.id  -- focus universities first within a round (direction 5 Nov 2026 15:50 §3)
     limit v_limit
  loop
    intake_id := r.id; course_id := r.course_id; provider_id := r.provider_id; periods := null; new_year := null; new_start := null; new_deadline := null;
    outcome := null; start_precision := null; deadline_kind := null; deadline_text := null; start_quote := null; deadline_quote := null; reason := null; proposal_id := null;
    page_quote := null; calendar_evidence_id := null; calendar_url := null; rule := 'calendar-v3'; calendar_set := r.cal_set; inputs_fp := security.intake_inputs_fp_v1(r.cal_set, r.evidence_id, r.course_url, v_settings || case when r.provider_id = any (v_near) then ';near=' || v_near_days else '' end || case when r.provider_id = any (v_next) then ';nextcycle=1' else '' end || case when r.provider_id = any (v_resc) then ';rescue=1' else '' end || ';wording=' || security.intake_wording_fp_v1(r.course_id, r.evidence_id) || case when r.pdsfx then ';pagedate=1' else '' end);
    before_value := jsonb_build_object('year', r.intake_year, 'start_date', r.start_date, 'application_deadline', r.application_deadline);
    if v_cal_provider is distinct from r.provider_id then
      -- P0 IQ-00313: a calendar value recorded as rejected is never used again (provider, reading, quote, year)
      v_cal := coalesce((select jsonb_agg(to_jsonb(s)) from security.calendar_dated_periods_v2(r.provider_id) s
                          where not exists (select 1 from pipeline.intake_date_rejections j
                                             where j.provider_id = r.provider_id and j.proposal_id is not distinct from s.proposal_id
                                               and j.quote is not distinct from s.quote and j.year is not distinct from s.year)), '[]'::jsonb);
      v_cal_provider := r.provider_id;
    end if;
    -- a university whose approved calendars are all set aside, or give nothing, has no valid calendar
    if r.cal_set like 'none:%' then
      outcome := 'skipped';
      reason := case when split_part(r.cal_set, ':', 2)::int > 0 then 'no valid academic calendar: the approved calendars are set aside (not the main teaching calendar)'
                     else 'no valid academic calendar' end;
      next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action);
      return next; continue;
    end if;
    v_m := array_position(array['january','february','march','april','may','june','july','august','september','october','november','december'], lower(btrim(r.intake_label)));
    if exists (select 1 from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = r.course_id and k.field in ('intakes', 'intake')) then
      outcome := 'skipped'; reason := 'intakes locked by hand';
    elsif security.course_held_v1(r.course_id) then outcome := 'skipped'; reason := 'course held';
    elsif v_m is null then outcome := 'skipped'; reason := 'intake is not a month';
    end if;
    if outcome = 'skipped' then
      next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action); return next; outcome := null; continue;
    end if;
    select e.source_url into v_url from pipeline.evidence_artifacts e where e.id = r.evidence_id;
    if v_url is null then reason := 'no page behind the intake';
    elsif security.page_refused_v1(r.course_id, v_url) then reason := 'page refused for this course';
    else
      v_chk := security.course_page_check_v1(r.course_id, v_url, null, null);
      -- CF-247 s2270: the address alone proves nothing for or against ("unproven"), yet the row's own stored copy proves exactly this course
      -- (security.course_identity_v2, any GOLD2 step). A page check that refuses still refuses.
      if v_chk->>'verdict' = 'unproven' and coalesce((select count(*) = 1 and bool_and(ci.course_id = r.course_id) from security.course_identity_v2(r.provider_id, r.evidence_id) ci), false) then
        v_chk := v_chk || jsonb_build_object('verdict', 'pass', 'rule', 'own_copy_identity');
      end if;
      if v_chk->>'verdict' is distinct from 'pass' then reason := 'page not proved to be the course''s own (E16 ' || coalesce(v_chk->>'verdict', 'no verdict') || ')'; end if;
    end if;
    if reason is not null then
      outcome := 'skipped'; next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action);
      return next; outcome := null; continue;
    end if;
    v_raw := security.intake_page_wording_v1(r.course_id, r.evidence_id, v_url);
    page_quote := left(v_raw, 600);
    if security.intake_month_negated_v1(v_raw, v_m) then
      outcome := 'skipped'; reason := 'the page excludes this month (listed for withdrawal)';
      next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := null; return next; outcome := null; continue;
    end if;
    v_pq := security.intake_period_text_canonical_v1(security.intake_period_text_v1(v_raw, v_lists));
    select array_agg(distinct s.period) into v_named
      from jsonb_to_recordset(v_cal) s(period text, kind text)
     where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$' and v_pq ~ ('\m' || regexp_replace(s.period, '[ _-]+', '[ _-]*', 'g') || '\M');
    -- P0 IQ-00313 (s925, 21 Nov 2026): a study period or month named only in general wording ("Most courses start in Semester 1 each year, usually in the last
    -- week of February") does not prove this course's start day. The periods are read again from the course-specific wording only (security.intake_wording_specific_v1).
    v_named_all := v_named;
    v_spec := security.intake_wording_specific_v1(v_raw);
    v_pq := security.intake_period_text_canonical_v1(security.intake_period_text_v1(v_spec, v_lists));
    select array_agg(distinct s.period) into v_named
      from jsonb_to_recordset(v_cal) s(period text, kind text)
     where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$' and v_pq ~ ('\m' || regexp_replace(s.period, '[ _-]+', '[ _-]*', 'g') || '\M');
    v_generic := coalesce(v_raw, '') <> '' and v_named is null
                 and v_spec !~* ('\m' || (array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'])[v_m])
                 and (v_named_all is not null or v_raw ~* ('\m' || (array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'])[v_m]));
    -- P0 IQ-00313 (s925): the intake is named only in general wording. No route (named period, unique month, Rule B nearest start) takes a start day: the
    -- year of the calendar's next start in this month within the horizon is taken (year and month), else the intake stays month only.
    if v_generic then
      select min(s.year) into v_year from jsonb_to_recordset(v_cal) s(kind text, period text, year int, month int, on_date date, year_ok boolean)
       where s.kind = 'start' and s.month = v_m and s.year is not null and s.year_ok
         and (v_named_all is null or s.period = any (v_named_all))
         and (s.on_date >= v_today or (s.on_date is null and make_date(s.year, s.month, 1) >= date_trunc('month', v_today)::date))
         and (r.intake_year is null or s.year = r.intake_year);
      periods := v_named_all; start_precision := 'year'; start_quote := null; deadline_kind := 'not_stated';
      reason := 'the course page names this intake only in general wording (for example "most courses start in ..."): year and month only, no start day';
      if v_year is null or make_date(v_year, v_m, 1) > (date_trunc('month', v_today) + make_interval(months => v_ahead))::date then
        outcome := 'skipped'; start_precision := 'month';
        reason := 'the course page names this intake only in general wording and the calendar has no next start in this month within the horizon (month only)';
      elsif r.intake_year is not null then
        outcome := 'nothing_new';
      elsif exists (select 1 from pipeline.course_intake_date_events w where w.intake_id = r.id and w.outcome = 'withdrawn'
                       and (w.before_value->>'year')::int is not distinct from v_year and w.after_value->>'year' is null) then
        outcome := 'skipped'; start_precision := 'month';
        reason := 'withdrawn: this year was rejected earlier and is not admitted again (a person decides)';
      else
        select min(s.proposal_id::text)::uuid, min(s.url), min(s.evidence_id::text)::uuid into proposal_id, calendar_url, calendar_evidence_id
          from jsonb_to_recordset(v_cal) s(proposal_id uuid, kind text, period text, year int, month int, url text, evidence_id uuid, year_ok boolean)
         where s.kind = 'start' and s.month = v_m and s.year = v_year and s.year_ok and (v_named_all is null or s.period = any (v_named_all));
        outcome := 'filled'; new_year := v_year;
      end if;
      next_action := case when reason like 'withdrawn:%' then 'human_decision_required' else security.intake_next_action_v1(outcome, reason, false) end;
      next_revisit_at := case when reason like 'withdrawn:%' then null else security.intake_revisit_at_v1(next_action) end;
      return next; outcome := null; continue;
    end if;
    -- F-INT D1 (setting intake_dates.page_date_admit, default off): where the calendar route finds no named study period, the single full date the course page
    -- prints for this month is admitted when it is corroborated (security.intake_page_date_v1) and the course-specific offering gate passes
    if v_page_admit and v_named is null and r.start_date is null and coalesce(v_raw, '') <> '' then
      v_pd := security.intake_page_date_v1(r.provider_id, r.id, r.course_id, r.evidence_id, v_url, v_m, r.intake_year, v_cal, v_today, v_ahead);
      if (v_pd->>'admit')::boolean then
        v_start := (v_pd->>'date')::date; v_year := extract(year from v_start)::int;
        reason := security.intake_course_applicability_v1(coalesce(v_pd->>'gate', v_raw), v_m, v_year, v_cal, false, null, null);
        if reason is null then
          rule := 'page-date-v1'; start_precision := 'day'; start_quote := v_pd->>'quote'; deadline_kind := 'not_stated';
          periods := case when jsonb_typeof(v_pd->'periods') = 'array' then array(select jsonb_array_elements_text(v_pd->'periods')) end;
          proposal_id := nullif(v_pd->>'proposal_id', '')::uuid;
          calendar_url := coalesce(v_pd->>'calendar_url', v_url); calendar_evidence_id := coalesce(nullif(v_pd->>'calendar_evidence_id', '')::uuid, r.evidence_id);
          new_year := case when r.intake_year is null then v_year end; new_start := v_start;
          outcome := 'filled';
          next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action);
          return next; outcome := null; continue;
        end if;
        outcome := 'skipped'; start_precision := 'month'; start_quote := null;
        next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action);
        return next; outcome := null; continue;
      elsif v_pd->>'skip' is not null and not v_unique then   -- with the unique-month path on (intake_dates.month_unique_match) a page that is not admitted falls through to it, as before
        outcome := 'skipped'; start_precision := 'month'; reason := v_pd->>'skip';
        next_action := case when reason like 'withdrawn:%' then 'human_decision_required' else security.intake_next_action_v1(outcome, reason, false) end;
        next_revisit_at := case when reason like 'withdrawn:%' then null else security.intake_revisit_at_v1(next_action) end;
        return next; outcome := null; continue;
      end if;
    end if;
    -- F-INT (10 Nov 2026): a row that already holds its start date and year (admitted from the course page or the calendar) and whose page names no period has nothing new to add; it is kept
    -- as nothing_new with the rule, quote and source it was admitted with, not overwritten as skipped (that erased the quote of an admitted date the next time its fingerprint changed)
    if v_named is null and r.start_date is not null and r.intake_year is not null then
      select d.rule, d.start_quote, d.proposal_id, d.calendar_url, d.calendar_evidence_id, d.periods into rule, start_quote, proposal_id, calendar_url, calendar_evidence_id, periods
        from pipeline.course_intake_dates d where d.intake_id = r.id and d.outcome in ('filled', 'nothing_new');
      rule := coalesce(rule, 'calendar-v3'); outcome := 'nothing_new'; start_precision := 'day'; deadline_kind := 'not_stated';
      next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := null;   -- nothing to look at again until an input changes (the fingerprint)
      return next; outcome := null; continue;
    end if;
    if v_named is null then
      if coalesce(v_raw, '') = '' then
        outcome := 'skipped'; start_precision := 'month'; reason := 'no stored reading of the page''s intake wording (month only)';
        next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := null; return next; outcome := null; continue;
      end if;
      -- Decision 271 (Rule B), listed providers only (intake_dates.nearest_start_providers): the one main-teaching start in the stated month, else the one
      -- within intake_dates.nearest_start_days after it; the withdrawn-value and course offering checks apply as on the page-date route
      if r.provider_id = any (v_near) then
        v_pd := security.intake_nearest_start_v1(r.course_id, r.id, v_m, r.intake_year, v_raw, v_cal, v_today, v_ahead, v_near_days);
        if coalesce((v_pd->>'admit')::boolean, false) then
          v_start := (v_pd->>'date')::date; v_year := extract(year from v_start)::int;
          if exists (select 1 from pipeline.course_intake_date_events w where w.intake_id = r.id and w.outcome = 'withdrawn'
                        and (w.before_value->>'start_date')::date is not distinct from v_start) then
            outcome := 'skipped'; start_precision := 'month';
            reason := 'withdrawn: this value was rejected earlier and is not admitted again (a person decides)';
            next_action := 'human_decision_required'; next_revisit_at := null; return next; outcome := null; continue;
          end if;
          reason := security.intake_course_applicability_v1(v_raw, v_m, coalesce((v_pd->>'target_year')::int, v_year), v_cal, false, null, null);
          if reason is null then
            rule := 'calendar-v3-nearest-start'; start_precision := 'day'; start_quote := v_pd->>'quote'; deadline_kind := 'not_stated';
            periods := case when v_pd->>'period' is not null then array[v_pd->>'period'] end;
            proposal_id := nullif(v_pd->>'proposal_id', '')::uuid;
            calendar_url := v_pd->>'calendar_url'; calendar_evidence_id := nullif(v_pd->>'calendar_evidence_id', '')::uuid;
            new_year := case when r.intake_year is null then v_year end; new_start := v_start;
            outcome := 'filled';
            next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action);
            return next; outcome := null; continue;
          end if;
          outcome := 'skipped'; start_precision := 'month'; start_quote := null;
          next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action);
          return next; outcome := null; continue;
        end if;
        outcome := 'skipped'; start_precision := 'month'; reason := coalesce(v_pd->>'skip', 'the course page names no study period of the calendar (month only)');
        next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action);
        return next; outcome := null; continue;
      end if;
      if not v_unique then
        outcome := 'skipped'; start_precision := 'month'; reason := 'the course page names no study period of the calendar (month only)';
        next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := null; return next; outcome := null; continue;
      end if;
      -- decision §3: the month takes the date only when exactly one eligible teaching start falls in that month of the intake's year
      select min(s.year) into v_year from jsonb_to_recordset(v_cal) s(kind text, year int, month int, on_date date, year_ok boolean)
       where s.kind = 'start' and s.month = v_m and s.year is not null
         and (s.year_ok or v_pq ~ ('\m' || s.year || '\M'))
         and (s.on_date >= v_today or (s.on_date is null and make_date(s.year, s.month, 1) >= date_trunc('month', v_today)::date))
         and (r.intake_year is null or s.year = r.intake_year);
      if v_year is null then
        outcome := 'skipped'; start_precision := 'month';
        reason := case when r.intake_year is not null then 'the calendar prints no start in this month of the intake''s own year (month only)'
                       when exists (select 1 from jsonb_to_recordset(v_cal) s(kind text, month int, year int, year_ok boolean) where s.kind = 'start' and s.month = v_m and s.year_ok)
                         then 'the calendar''s starts in this month are past (month only)'
                       when exists (select 1 from jsonb_to_recordset(v_cal) s(kind text, month int) where s.kind = 'start' and s.month = v_m)
                         then 'the calendar does not print the year of its start in this month (month only)'
                       else 'the calendar has no future start in this month (month only)' end;
        next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action);
        return next; outcome := null; continue;
      end if;
      -- one entry per period (its dated start when any calendar dates it); two periods, or two dates, are ambiguous
      select count(distinct coalesce(z.pd::text, z.period)), array_agg(distinct z.period) into v_n, v_named
        from (select s.period, min(s.on_date) pd from jsonb_to_recordset(v_cal) s(kind text, period text, year int, month int, on_date date, year_ok boolean)
               where s.kind = 'start' and s.month = v_m and s.year = v_year and (s.year_ok or v_pq ~ ('\m' || s.year || '\M')) group by s.period) z;
      if v_n > 1 then
        outcome := 'skipped'; start_precision := 'month'; periods := v_named;
        reason := 'several study periods start in this month (month only)';
        next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := null; return next; outcome := null; continue;
      end if;
      rule := 'calendar-v3-unique-month';
    end if;
    -- the next start of the period(s) in this month, on or after today, in the intake's own year when it holds one
    select min(s.year) into v_year from jsonb_to_recordset(v_cal) s(kind text, period text, year int, month int, on_date date, year_ok boolean)
     where s.kind = 'start' and s.period = any (v_named) and s.month = v_m and s.year is not null
       and (s.year_ok or v_pq ~ ('\m' || s.year || '\M'))
       and (s.on_date >= v_today or (s.on_date is null and make_date(s.year, s.month, 1) >= date_trunc('month', v_today)::date))
       and (r.intake_year is null or s.year = r.intake_year);
    if v_year is null then
      outcome := 'skipped'; start_precision := 'month';
      reason := case when r.intake_year is not null then 'the calendar prints no start of the named period in the intake''s own year'
                     when exists (select 1 from jsonb_to_recordset(v_cal) s(kind text, period text, year int, month int, year_ok boolean) where s.kind = 'start' and s.period = any (v_named)
                                     and s.month = v_m and s.year is not null and (s.year_ok or v_pq ~ ('\m' || s.year || '\M')))
                       then 'the named period''s starts in this month are past'
                     when exists (select 1 from jsonb_to_recordset(v_cal) s(kind text, period text, month int) where s.kind = 'start' and s.period = any (v_named) and s.month = v_m)
                       then 'the year of the named period is not printed (month only)'
                     else 'the named period does not start in this month' end;
      next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action);
      return next; outcome := null; continue;
    end if;
    -- 11 Nov 2026 (F-INT): the named period's next start must be the one in this month. When the period starts sooner in another month (Monash "Semester one
    -- (February)": Semester 1 = 1 Mar 2027, its February start is 28 Feb 2028), a later year's start in this month is never taken. A provider listed for Rule B
    -- takes the nearest start by Rule B (Decision 271); any other is held.
    select min(s.on_date) into v_start from jsonb_to_recordset(v_cal) s(kind text, period text, on_date date, year_ok boolean)
     where s.kind = 'start' and s.period = any (v_named) and s.year_ok and s.on_date >= v_today and s.on_date < make_date(v_year, v_m, 1)
       -- §14: for a listed provider only a named period that itself starts in this month is checked, so Semester 1 starting sooner in February
       -- does not hold the July intake of Semester 2 (a period that starts sooner in another month still holds it, as for Monash)
       and (not (r.provider_id = any (v_next))
            or exists (select 1 from jsonb_to_recordset(v_cal) s2(kind text, period text, month int, year_ok boolean)
                        where s2.kind = 'start' and s2.period = s.period and s2.month = v_m and s2.year_ok));
    -- S2-INT s986 (23 Nov 2026): the §14 narrowing for any university, when the course page itself states this month as an intake. A named period that does not
    -- start in this month holds the intake only when it starts sooner in another month AND also starts in this month (Monash "Semester one (February)"). Here no
    -- named period that starts in this month starts sooner, and the page states the month as an intake or start in a sentence that is not about applications
    -- opening or closing ("applications for Semester 1 open in August" is not an August intake), as for a listed university. Nothing else changes.
    v_rescued := false;
    if v_start is not null and not (r.provider_id = any (v_next)) then
      select min(s.on_date) into v_narrow from jsonb_to_recordset(v_cal) s(kind text, period text, on_date date, year_ok boolean)
       where s.kind = 'start' and s.period = any (v_named) and s.year_ok and s.on_date >= v_today and s.on_date < make_date(v_year, v_m, 1)
         and exists (select 1 from jsonb_to_recordset(v_cal) s2(kind text, period text, month int, year_ok boolean)
                      where s2.kind = 'start' and s2.period = s.period and s2.month = v_m and s2.year_ok);
      if v_narrow is null and security.intake_course_applicability_v1(v_raw, v_m, v_year, v_cal, false, null, null) is null
         and regexp_replace(lower(coalesce(v_raw, '')), '[^.;|]*(applications? (open|close|due)|apply by|closing date|clos(e|es|ing))[^.;|]*', ' ', 'g')
             ~* ('\m' || (array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'])[v_m] || '[a-z]*\M') then
        v_rescued := true; v_start := null;
      end if;
    end if;
    -- §14 item 4: an offering the course page ties to other years is never rolled into the next year's start
    if v_start is null and (r.provider_id = any (v_next) or v_rescued) and v_year > extract(year from v_today)::int
       and exists (select 1 from jsonb_to_recordset(v_cal) s3(kind text, period text, on_date date, year_ok boolean)
                    where s3.kind = 'start' and s3.period = any (v_named) and s3.year_ok and s3.on_date >= v_today and s3.on_date < make_date(v_year, v_m, 1))
       and coalesce(v_raw, '') ~ '\m20\d\d\M' and coalesce(v_raw, '') !~ ('\m' || v_year || '\M') then
      outcome := 'skipped'; start_precision := 'month'; periods := v_named; start_quote := null;
      reason := 'the course page names only other years for its intakes: the ' || v_year || ' start in this month is not taken (month only)';
      next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action);
      return next; outcome := null; continue;
    end if;
    if v_start is not null then
      if r.provider_id = any (v_near) then
        v_pd := security.intake_nearest_start_v1(r.course_id, r.id, v_m, r.intake_year, v_raw, v_cal, v_today, v_ahead, v_near_days);
        if coalesce((v_pd->>'admit')::boolean, false)
           and not exists (select 1 from pipeline.course_intake_date_events w where w.intake_id = r.id and w.outcome = 'withdrawn'
                              and (w.before_value->>'start_date')::date is not distinct from (v_pd->>'date')::date) then
          reason := security.intake_course_applicability_v1(v_raw, v_m, coalesce((v_pd->>'target_year')::int, extract(year from (v_pd->>'date')::date)::int), v_cal, false, null, null);
          if reason is null then
            v_start := (v_pd->>'date')::date; v_year := extract(year from v_start)::int;
            rule := 'calendar-v3-nearest-start'; start_precision := 'day'; start_quote := v_pd->>'quote'; deadline_kind := 'not_stated';
            periods := case when v_pd->>'period' is not null then array[v_pd->>'period'] end;
            proposal_id := nullif(v_pd->>'proposal_id', '')::uuid;
            calendar_url := v_pd->>'calendar_url'; calendar_evidence_id := nullif(v_pd->>'calendar_evidence_id', '')::uuid;
            new_year := case when r.intake_year is null then v_year end; new_start := v_start;
            outcome := 'filled';
            next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action);
            return next; outcome := null; continue;
          end if;
        end if;
      end if;
      outcome := 'skipped'; start_precision := 'month'; periods := v_named; start_quote := null;
      reason := 'the named period starts sooner in another month (' || v_start || '): a later year''s start in this month is not taken (month only)';
      next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action);
      return next; outcome := null; continue;
    end if;
    -- P0 IQ-00313: the next dated start must lie within the horizon (intake_dates.max_months_ahead); a later one is a later cycle whose year is not proved
    if make_date(v_year, v_m, 1) > (date_trunc('month', v_today) + make_interval(months => v_ahead))::date then
      outcome := 'skipped'; start_precision := 'month';
      reason := 'the year of the named period is not printed for the next cycle: its next dated start is more than ' || v_ahead || ' months away (month only)';
      next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action);
      return next; outcome := null; continue;
    end if;
    select array_agg(distinct s.on_date) filter (where s.on_date is not null), array_agg(distinct s.period), min(s.quote), min(s.proposal_id::text)::uuid, min(s.url), min(s.evidence_id::text)::uuid
      into v_starts, v_pers, v_sq, proposal_id, calendar_url, calendar_evidence_id
      from jsonb_to_recordset(v_cal) s(proposal_id uuid, kind text, period text, year int, month int, on_date date, quote text, url text, evidence_id uuid, year_ok boolean)
     where s.kind = 'start' and s.period = any (v_named) and s.month = v_m and s.year = v_year and (s.year_ok or v_pq ~ ('\m' || s.year || '\M'));
    periods := v_pers; start_quote := v_sq;
    v_start := case when cardinality(v_starts) = 1 then v_starts[1] end;
    -- P0 IQ-00313: a value withdrawn from this intake (the withdrawn event's before_value is the rejected value) is not admitted to it again
    if exists (select 1 from pipeline.course_intake_date_events w
                where w.intake_id = r.id and w.outcome = 'withdrawn'
                  and (w.before_value->>'year')::int is not distinct from v_year and (w.before_value->>'start_date')::date is not distinct from v_start) then
      outcome := 'skipped'; start_precision := 'month'; start_quote := null;
      reason := 'withdrawn: this value was rejected earlier and is not admitted again (a person decides)';
      next_action := 'human_decision_required'; next_revisit_at := null;
      return next; outcome := null; continue;
    end if;
    -- decision §3: no more specific course-level date may contradict it (a full date of this month and year printed on the course page)
    select array_agg(distinct make_date(v_year, v_m, m[1]::int)) into v_page_dates
      from regexp_matches(coalesce(v_raw, ''), '\m(\d{1,2})(?:st|nd|rd|th)?(?:\s+|-)' || (array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'])[v_m] || '[a-z]*(?:,?\s+|-)' || v_year || '\M', 'gi') m
     where m[1]::int between 1 and 28 or (m[1]::int <= extract(day from (make_date(v_year, v_m, 1) + interval '1 month - 1 day'))::int);  -- fixed: the last day of the month
    if v_page_dates is not null and (v_start is null or not (v_start = all (v_page_dates))) then
      outcome := 'skipped'; start_precision := 'month';
      reason := 'the course page gives its own start date for this intake (' || array_to_string(v_page_dates, ', ') || ')';
      next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := null; return next; outcome := null; continue;
    end if;
    -- direction 5 Nov 2026 15:50 §1, §2: the course page must offer this intake, and a month-only match needs a calendar that applies to the course
    reason := security.intake_course_applicability_v1(v_raw, v_m, v_year, v_cal, rule = 'calendar-v3-unique-month', case when rule <> 'calendar-v3-unique-month' then v_pers end, v_pq);
    if reason is not null then
      outcome := 'skipped'; start_precision := 'month'; periods := v_pers; start_quote := null;
      next_action := security.intake_next_action_v1(outcome, reason, false); next_revisit_at := security.intake_revisit_at_v1(next_action);
      return next; outcome := null; continue;
    end if;
    start_precision := case when v_start is not null then 'day' else 'year' end;
    if cardinality(v_starts) > 1 then reason := 'two start days in this month: year only'; end if;
    -- the deadline of the matched period(s): one dated closing date before the start; one for international applicants first
    select bool_or(s.applies_to = 'international') into v_intl from jsonb_to_recordset(v_cal) s(kind text, period text, on_date date, applies_to text)
     where s.kind = 'deadline' and s.period = any (v_pers) and s.on_date is not null
       and s.on_date <= coalesce(v_start, make_date(v_year, v_m, 1)) and s.on_date >= coalesce(v_start, make_date(v_year, v_m, 1)) - v_max_before;
    select array_agg(distinct s.on_date), min(s.quote) into v_dl, v_dq
      from jsonb_to_recordset(v_cal) s(kind text, period text, on_date date, quote text, applies_to text)
     where s.kind = 'deadline' and s.period = any (v_pers) and s.on_date is not null
       and coalesce(s.applies_to, 'unstated') in ('international', 'all', 'unstated')
       and (not coalesce(v_intl, false) or s.applies_to = 'international')
       and s.on_date <= coalesce(v_start, make_date(v_year, v_m, 1)) and s.on_date >= coalesce(v_start, make_date(v_year, v_m, 1)) - v_max_before;
    select min(s.rolling_text) into v_roll from jsonb_to_recordset(v_cal) s(kind text, period text, rolling_text text) where s.kind = 'rolling' and s.period = any (v_pers);
    if cardinality(v_dl) = 1 then deadline_kind := 'date'; new_deadline := v_dl[1]; deadline_quote := v_dq;
    elsif v_roll is not null then deadline_kind := 'rolling'; deadline_text := v_roll; deadline_quote := v_roll;
    else deadline_kind := 'not_stated'; end if;
    new_year := case when r.intake_year is null then v_year end;
    new_start := case when r.start_date is null then v_start end;
    new_deadline := case when r.application_deadline is null then new_deadline end;
    outcome := case when new_year is not null or new_start is not null or new_deadline is not null then 'filled' else 'nothing_new' end;
    next_action := security.intake_next_action_v1(outcome, reason,
                     coalesce(r.intake_year, new_year) is not null and coalesce(r.start_date, new_start) is not null and coalesce(r.application_deadline, new_deadline) is not null);
    next_revisit_at := security.intake_revisit_at_v1(next_action);
    return next; outcome := null;
  end loop;
end $function$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) is distinct from '2f05a06f2bbdc5657406e7d7cd467ec4' then
    raise exception 's2270 read-back: security.intake_dates_plan_v3 is not the definition of this change'; end if;
end $post$;
