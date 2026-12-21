-- CF-247 s2094 Engine-ReaderGateMaintenance / Admit now: the calendar intake fill goes through the reader path's gates; a hedged closing sentence
-- is not proved for one course (COORD-S1 release 87 items 2 and 3, P0; S1-Build standing order v7.4.3 §2, inside the approved on-demand engine item
-- and Engine-ReaderGateMaintenance fixes; MANDATE-V743 rules 4 and 5, one admittance flow).
--   * Defect (item 2): the fill-where-empty pass (security.intake_dates_apply_v1 over security.intake_dates_plan_v3) dated intake rows from the
--     university calendar on pages the container never read. 23 rows were dated whose page prints another course's code, is not for international
--     students, shows a domestic view, is 2026-only or names another variant, some with a term family the page never binds. None of those rows'
--     own evidence had a container result.
--   * Fix (item 2): one gate, security.intake_fill_gate_v1, inside security.intake_dates_apply_v1, so every caller of the fill (Admit now's intake
--     step included) goes through it. A planned fill is applied only when:
--       1. the intake row's own evidence has a container result (reader_job_item_results, status ok) - else held INTAKE_EVIDENCE_NOT_READ;
--       2. that result's printed registry code is the course's own code (GOLD2 first identifier) - else held COURSE_IDENTITY_UNRESOLVED;
--       3. the page is not a domestic view (the existing rule key all.domestic_view_patterns) - else held AUDIENCE_DOMESTIC_VIEW;
--       4. the planned period's family is one the page names, when the page names any family that the approved calendars use (the family words are
--          read from the calendars themselves, never written here); when the page names none, the configuration's binding stands - else held
--          TERM_FAMILY_NOT_BOUND.
--     A held row is recorded skipped with its reason (and the reason as its next action), so Admit now shows it held by reason.
--   * Fix (item 3): a calendar closing date is taken only when its sentence is not hedged. The hedge wording is the new rule key
--     intakes.deadline_hedge_patterns (provider, country or global rows; set by configuration). A hedged sentence holds the closing date
--     (DEADLINE_NOT_PROVED_FOR_COURSE); while the key has no row, every calendar closing date is held (DEADLINE_HEDGE_RULE_NOT_SET). The start
--     date still fills when its own gates pass.
--   * The calendar still applies to international courses that pass these gates (charter §4). No row is changed by this migration; the 23 rows'
--     governed withdrawal stays with the Platform Admin.
-- G3 untouched. Nothing dropped. Spend: none.
-- Replaces: the ungated calendar fill in security.intake_dates_apply_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2094-intake-fill-gates-contract.spec.mjs; rolled-back database test supabase/tests/s2094_intake_fill_gates.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
select 'intakes', 'deadline_hedge_patterns', 'Closing dates: wording that does not hold for every course',
       'Patterns for a university-wide closing sentence that is hedged (it does not say it holds for every course). A calendar closing date whose sentence matches is not proved for one course and is held. While no row is set, every calendar closing date is held.',
       'regex_list', null, 0, 'patterns', 'security.intake_fill_gate_v1 (s2094)', true, 760, 'CF-247 s2094 (COORD-S1 release 87 item 3)'
where not exists (select 1 from pipeline.reader_rule_keys r where r.field = 'intakes' and r.rule_key = 'deadline_hedge_patterns');

create or replace function security.intake_fill_gate_v1(p_intake uuid, p_periods text[], p_page_text text, p_deadline_quote text,
                                                         p_takes_deadline boolean, p_families text[])
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
-- CF-247 s2094: the reader path's gates for one planned calendar fill. Returns {} to apply, {"hold": reason} to hold the row, or
-- {"deadline_hold": reason} to apply the start but hold the closing date. p_families: the period family words the approved calendars use.
declare i record; v_out jsonb; v_code text; v_url text; v_named text[]; v_plan text[]; v_hedge jsonb; v_res jsonb := '{}'::jsonb;
begin
  select x.course_id, x.evidence_id, c.course_code, c.provider_id into i
    from catalogue.course_intakes x join catalogue.courses c on c.id = x.course_id where x.id = p_intake;
  if i.course_id is null then return jsonb_build_object('hold', 'INTAKE_ROW_NOT_FOUND'); end if;
  -- 1. the row's own evidence was read by the container
  select r.output into v_out from pipeline.reader_job_item_results r
   where r.evidence_id = i.evidence_id and r.status = 'ok' order by r.recorded_at desc limit 1;
  if v_out is null then return jsonb_build_object('hold', 'INTAKE_EVIDENCE_NOT_READ'); end if;
  -- 2. GOLD2: the printed registry code is the course's own
  v_code := nullif(btrim(v_out->>'cricos'), '');
  if v_code is null or upper(v_code) <> upper(coalesce(i.course_code, '')) then return jsonb_build_object('hold', 'COURSE_IDENTITY_UNRESOLVED'); end if;
  -- 3. audience: not a domestic view (rule key all.domestic_view_patterns)
  select e.source_url into v_url from pipeline.evidence_artifacts e where e.id = i.evidence_id;
  if v_url is not null and security.d74_domestic_course_url_v2(i.provider_id, v_url) then return jsonb_build_object('hold', 'AUDIENCE_DOMESTIC_VIEW'); end if;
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
end $f$;
comment on function security.intake_fill_gate_v1(uuid, text[], text, text, boolean, text[]) is
  'CF-247 s2094: the reader path''s gates for one planned calendar intake fill (container-read evidence, GOLD2 code, domestic view, term family bound by the page) and the hedged closing-sentence rule (intakes.deadline_hedge_patterns).';
revoke all on function security.intake_fill_gate_v1(uuid, text[], text, text, boolean, text[]) from public, anon, authenticated;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2094 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2094 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- the fill: each planned fill passes the gate; a held row is recorded skipped with its reason; a held closing date is not written
select pg_temp.cf_edit_def('security.intake_dates_apply_v1(integer,uuid[])'::regprocedure, '1f92f1518dab546222b9311501ace621',
  array[$oa$v_ro text[] := '{}'; v_pp jsonb;$oa$,
        $ob$  for p in select * from security.intake_dates_plan_v3(p_course_ids, p_limit) loop$ob$,
        $oc$    v_seen := v_seen + 1;
    if p.outcome = 'filled' then$oc$],
  array[$na$v_ro text[] := '{}'; v_pp jsonb; v_fams text[]; v_gate jsonb;$na$,
        $nb$  -- CF-247 s2094: the period family words the approved calendars use (read from the calendars, never written in code)
  v_fams := array(select distinct regexp_replace(lower(s.period), '[ _-]*[0-9]+$', '')
                    from (select distinct z.provider_id from pipeline.provider_policy_proposals z where z.kind = 'intake_calendar' and z.status = 'approved') pp
                    cross join lateral security.calendar_dated_periods_v2(pp.provider_id) s
                   where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$');
  for p in select * from security.intake_dates_plan_v3(p_course_ids, p_limit) loop$nb$,
        $nc$    v_seen := v_seen + 1;
    -- CF-247 s2094 (release 87 items 2 and 3): the reader path's gates before a calendar fill; a hedged closing sentence holds the closing date
    if p.outcome = 'filled' then
      v_gate := security.intake_fill_gate_v1(p.intake_id, p.periods, p.page_quote, p.deadline_quote, p.new_deadline is not null, v_fams);
      if v_gate ? 'deadline_hold' then
        p.new_deadline := null; p.deadline_kind := 'not_stated';
        p.reason := concat_ws('; ', p.reason, 'closing date held: ' || (v_gate->>'deadline_hold'));
        if p.new_year is null and p.new_start is null then
          p.outcome := 'skipped'; p.next_action := lower(v_gate->>'deadline_hold'); p.next_revisit_at := null;
        end if;
      end if;
      if v_gate ? 'hold' then
        p.outcome := 'skipped'; p.reason := 'held by the reader path gate: ' || (v_gate->>'hold');
        p.next_action := lower(v_gate->>'hold'); p.next_revisit_at := null;
      end if;
    end if;
    if p.outcome = 'filled' then$nc$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.intake_dates_apply_v1(integer,uuid[])'::regprocedure);
begin
  if strpos(d, 'v_gate := security.intake_fill_gate_v1(p.intake_id, p.periods, p.page_quote, p.deadline_quote, p.new_deadline is not null, v_fams);') = 0 then
    raise exception 's2094 read-back: the fill does not pass the gate'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys where field = 'intakes' and rule_key = 'deadline_hedge_patterns' and used_by is not null) then
    raise exception 's2094 read-back: the hedge rule key is not registered'; end if;
  if has_function_privilege('authenticated', 'security.intake_fill_gate_v1(uuid,text[],text,text,boolean,text[])', 'execute') then
    raise exception 's2094 read-back: the gate is open to signed-in users'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2094 read-back: build drift is not empty'; end if;
end $rb$;
