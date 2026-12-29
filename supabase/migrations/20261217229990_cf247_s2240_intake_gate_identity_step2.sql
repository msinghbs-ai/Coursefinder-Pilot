-- CF-247 s2240 IntakeGate-IdentityStep2 widened (approved by name by COORD-S1 under item 2 of the Platform Admin's 26 Dec 2026 list, release
-- 399 §6 widened by release 417 §2, recorded in V743-DECISION-AUTHORITY.md; general engine change, no screen, no frozen API).
-- The intake writers accepted a page only when it printed the course's register code. A university whose course pages print no register code
-- (one university read on 29 Dec: 113 courses, 0 of 194 starts past this step) was stopped although its stored copy proves the course by the
-- university's own printed code or the exact unique title (GOLD2 steps 2 and 3, security.course_identity_v2).
--   (a) New security.intake_read_names_course_v2(course, code, output, url, evidence): v1's answer (unchanged), or course_identity_v2 on the
--       read's stored copy gives exactly this course. The intake reader job (security.reader_job_admit_intakes_v1, its names_course column)
--       and Admit now's intake path (security.admit_now_intakes_v1, its signed-read filter) call v2; one line each. v1 is not changed, and the
--       view-binding functions (intake_view_bound_course_v1, field_view_bound_course_v1) keep it.
--   (b) security.intake_fill_gate_v2 step 2: a printed register code equal to the course's own goes through step 2a exactly as before; otherwise
--       course_identity_v2 on the intake row's evidence must give exactly this course, else COURSE_IDENTITY_UNRESOLVED as before (step 2a is
--       the printed code's own resolver, so it applies only where a code is printed).
--   Every later step is unchanged. An ambiguity, a contradiction or a page stating that the course has no register code (A14, inside
--   course_identity_outcome_v2) gives no identity row and stops as today. Live prosrc md5 of each replaced function is checked first; each is
--   the live definition with only the lines named here changed.
-- No catalogue value. G3 untouched. Nothing dropped or deleted. No table, job, setting or schedule. No temporary objects. Spend: none.
-- Replaces: the printed-register-code-only identity step of the intake writers (reader job, Admit now) and of security.intake_fill_gate_v2
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2240-intake-gate-identity-step2-contract.spec.mjs; rolled-back database test supabase/tests/s2240_intake_gate_identity_step2.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure) is distinct from 'bd47c134595aa9613b6adf0dec929c7a' then
    raise exception 's2240 pre-flight: security.intake_fill_gate_v2 is not the live definition this change replaces'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure) is distinct from '1fc501f2e77e97910eae4ff55d875298' then
    raise exception 's2240 pre-flight: security.reader_job_admit_intakes_v1 is not the live definition this change replaces'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure) is distinct from '5b4f1aec2918dde907e4dbf2ad4715f7' then
    raise exception 's2240 pre-flight: security.admit_now_intakes_v1 is not the live definition this change replaces'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_read_names_course_v1(uuid,text,jsonb,text)'::regprocedure) is distinct from 'c4b3b009f9c65587466ccaa122eee4b6' then
    raise exception 's2240 pre-flight: security.intake_read_names_course_v1 is not the definition v2 builds on'; end if;
  if to_regprocedure('security.course_identity_v2(uuid,uuid)') is null then raise exception 's2240 pre-flight: security.course_identity_v2 is missing'; end if;
  if to_regprocedure('security.intake_read_names_course_v2(uuid,text,jsonb,text,uuid)') is not null then raise exception 's2240 pre-flight: v2 already exists'; end if;
end $pre$;

create or replace function security.intake_read_names_course_v2(p_course uuid, p_code text, p_output jsonb, p_url text, p_evidence uuid)
 returns boolean
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- CF-247 s2240 IntakeGate-IdentityStep2 (release 417 §2): a signed read names its course when security.intake_read_names_course_v1 says so
  -- (its own printed register code, or a combined page under the page identity check, unchanged), or when the stored copy's identity
  -- (security.course_identity_v2, GOLD2 steps 1 to 3) gives exactly this course and no other. No row (a hold, a refusal, an ambiguity, or a page
  -- stating no register code, A14) is never a match.
  select coalesce(security.intake_read_names_course_v1(p_course, p_code, p_output, p_url), false)
      or (p_course is not null and p_evidence is not null
          and (select array_agg(s.course_id) from catalogue.courses c cross join lateral security.course_identity_v2(c.provider_id, p_evidence) s
                where c.id = p_course) is not distinct from array[p_course])
$function$;
revoke all on function security.intake_read_names_course_v2(uuid, text, jsonb, text, uuid) from public, anon, authenticated, service_role;  -- as v1: owner only
comment on function security.intake_read_names_course_v2(uuid, text, jsonb, text, uuid) is 'CF-247 s2240 (release 417 §2): v1, or the stored copy''s identity (security.course_identity_v2) gives exactly this course. Used by the intake writers (reader_job_admit_intakes_v1, admit_now_intakes_v1); the view-binding functions keep v1.';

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
end $function$
;

CREATE OR REPLACE FUNCTION security.reader_job_admit_intakes_v1(p_job uuid, p_fence jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- the trusted caller's step after a fields job: each dated intake read on the course's own page (bound, its own CRICOS code) of a university whose
-- intakes module is active is admitted once; a date already live is unchanged; Rule B: a month-only reading takes its calendar date only when
-- that date falls in the month the page states (a day is never inferred from a month alone)
declare j pipeline.reader_jobs%rowtype; r record; v_id uuid; v_campus uuid; v_res jsonb; v_out jsonb := '[]'::jsonb; v_n jsonb := '{}'::jsonb; k text; v_courses uuid[] := '{}'; v_mon int;  -- CF-247 s2123
        v_cs text;  -- CF-247 s2127
        v_sample int := security.pipeline_num_v1('gdam.readback_consumer_sample', 50)::int; v_pub jsonb;
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
  if p_fence is not null then perform security.mdg_present_v1(p_fence); end if;
  for r in
    select g.course_id, c.provider_id, c.course_code, res.evidence_id, x.v, case when pg_input_is_valid(x.v->>'date', 'date') then (x.v->>'date')::date end d,
           case when pg_input_is_valid(x.v->>'year', 'integer') then (x.v->>'year')::int end y,
           -- CF-247 s2183 T10: a start whose date or year is no date or number is held (malformed_reading), never corrected; the others go on
           (x.v->>'date' is not null and not pg_input_is_valid(x.v->>'date', 'date')) or (x.v->>'year' is not null and not pg_input_is_valid(x.v->>'year', 'integer')) malformed,
           nullif(btrim(x.v->>'campus'), '') campus, nullif(btrim(coalesce(x.v->>'period', '')), '') period, x.v->>'kind' kind, x.v->>'quote' quote,
           res.output->'intakes' facts, res.output->'international_view' iv,  -- CF-247 s2126
           x.v->'calendar_scope' cscope,  -- CF-247 s2127
           security.d74_job_mapping_active_v1(c.provider_id, p_job, 'intakes') active,  -- CF-247 s2182 T09: read with the start dates version that is active
           -- CF-247 s2224 stage 4 (release 346 §1), stage 6 (release 349 §1): the audience check of the course's signed bound page (rule key
           -- all.audience_patterns, label not_offered; configuration); every outcome but null is held by name
           security.page_audience_outcome_v1(c.provider_id, g.bound_evidence_id) aud, res.evidence_id is distinct from g.bound_evidence_id via_view,
           -- CF-247 s1966 part 2; s2224 stage 6 (release 349 §1): a start the typed check does not admit is listed by name, never left out unlisted
           coalesce(security.typed_allows_v1(p_job, res.evidence_id, g.course_id, c.provider_id, 'intakes', x.ord::int, x.v->>'date'), false) typed_ok,
           -- CF-247 s2224 stage 5 (release 347 §2): the identity outcome of the stored copy acts first (as in the fee writer): only "matched" for this
           -- very course goes on; a contradiction or an ambiguity is held, no proof refused, each by name; an empty identity is never matched
           case when idn.id_outcome is null then 'refused:no_identity_outcome'
                when idn.id_outcome = 'hold' then 'held:identity_' || coalesce(idn.id_reason, '')
                when idn.id_outcome is distinct from 'matched' then 'refused:identity_' || coalesce(idn.id_reason, '')
                when idn.id_course is distinct from g.course_id then 'held:identity_names_another_course' end id_block,
           -- the read names the course by its own register code (unchanged rule, now named when it does not)
           -- CF-247 s2240 (release 417 §2): or the stored copy's identity gives exactly this course by any GOLD2 step
           security.intake_read_names_course_v2(g.course_id, c.course_code, res.output, g.url, res.evidence_id) names_course
      from pipeline.reader_job_item_results res
      -- CF-247 s2161 (release 142): the course's bound page, or the bound page whose switched-on intakes view this signed copy is
      join lateral (select g0.course_id, g0.url, g0.evidence_id bound_evidence_id from pipeline.coverage_course_pages g0 where g0.evidence_id = res.evidence_id and g0.status = 'bound'
                    union all
                    select g1.course_id, g1.url, g1.evidence_id
                      from (select security.intake_view_bound_course_v1(res.job_id, res.evidence_id, res.output) cid) vw
                      join pipeline.coverage_course_pages g1 on g1.course_id = vw.cid and g1.status = 'bound') g on true
      join catalogue.courses c on c.id = g.course_id
      -- CF-247 s2224 stage 5 (release 347 §2): identity steps 1 to 3 of the stored copy (security.course_identity_outcome_v2: one row)
      left join lateral (select o.outcome id_outcome, o.reason id_reason, o.course_id id_course
                           from security.course_identity_outcome_v2(c.provider_id, res.evidence_id) o limit 1) idn on true
      cross join lateral jsonb_array_elements(case when jsonb_typeof(res.output->'intakes') = 'array' then res.output->'intakes' else '[]'::jsonb end) with ordinality x(v, ord)
     where res.job_id = p_job and res.status = 'ok' and res.output->>'intake_status' = 'read'
       -- CF-247 s2156 (release 137): security.intake_read_names_course_v1 still decides; stage 5 lists a reading it refuses by name (below)
       and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope
  loop
    v_res := null; v_id := null; v_campus := null;
    -- CF-247 s2123 (release 111 §1(b)): the one calendar month the entry's own period names, if it names exactly one
    v_mon := (select min(m) from generate_series(1, 12) m
               where lower(coalesce(r.period, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1);
    -- CF-247 s2127 (release 115 item 1(a)): a calendar date (a month or session entry dated from the official calendar, carrying the scope its
    -- configuration declares) stands only for a course whose study level that scope names; otherwise the date is dropped before any write and the
    -- entry is a month-only entry (its month from its own quote when the period names none) under the month-only proofs, or held by the reason.
    -- The stamped scope and the switched-on scope must both prove the level, the same rule as the fill gate (QA HOLD #2464 21:20)
    v_cs := case when r.d is not null
                 then security.intake_calendar_date_fault_v1(r.course_id, r.provider_id,
                        jsonb_build_object('date', r.d, 'kind', r.kind, 'calendar_scope', r.cscope)) end;
    if v_cs is not null then
      r.d := null;
      v_mon := coalesce(v_mon, (select min(m) from generate_series(1, 12) m
                                 where lower(coalesce(r.quote, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1));
    end if;
    -- CF-247 s2224 stage 5 (release 347 §2): identity first, then the read's own register code; each refusal or hold named, nothing written
    if r.id_block is not null then v_res := jsonb_build_object('outcome', split_part(r.id_block, ':', 1), 'reason', substr(r.id_block, strpos(r.id_block, ':') + 1));
    elsif not coalesce(r.names_course, false) then v_res := jsonb_build_object('outcome', 'refused', 'reason', 'read_does_not_name_course');
    elsif not r.active then v_res := jsonb_build_object('outcome', 'held', 'reason', 'module_not_active');
    elsif r.malformed then v_res := jsonb_build_object('outcome', 'held', 'reason', 'malformed_reading');
    -- CF-247 s2224 stage 4 (release 346 §1): a start on a course whose bound page says it is not offered to international students is held, never written
    -- stage 6 (release 349 §1): an invalid pattern, a page that cannot be checked and a declared international view the course page contradicts
    -- each hold with their own reason; a start the typed check does not admit is listed (typed_held)
    elsif r.aud->>'outcome' = 'hold' then v_res := jsonb_build_object('outcome', 'held', 'reason', 'audience_pattern_invalid', 'detail', r.aud->>'detail');
    elsif r.aud->>'outcome' = 'unread' then v_res := jsonb_build_object('outcome', 'held', 'reason', 'audience_unread', 'detail', r.aud->>'reason');
    elsif r.aud->>'outcome' = 'not_offered' and r.via_view then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'international_view_contradicted', 'detail', r.aud->>'words');
    elsif r.aud is not null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'not_offered_to_international', 'detail', r.aud->>'words');
    elsif not r.typed_ok then v_res := jsonb_build_object('outcome', 'held', 'reason', 'typed_held');
    -- s2185 T14: a named campus that cannot be placed is held, never written for the whole course; a date withdrawn from this very copy is held
    elsif r.campus is not null and security.intake_named_campus_v1(r.provider_id, r.campus) is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'campus_unproved');
    elsif r.d is not null and exists (select 1 from catalogue.course_intakes w where w.course_id = r.course_id and w.status = 'withdrawn' and w.start_date = r.d and w.evidence_id = r.evidence_id) then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'withdrawn_from_this_copy');  -- CF-247 s2183 T10
    -- CF-247 s2189 (Untether-Core, releases 215 §4 (iv) and 213 §2): a dated start stands on the read's international view (JSON true), as the month-only
    -- rule below and D74 (DOMESTIC_VIEW_SELECTED, INTERNATIONAL_VIEW_UNPROVED) already require; a domestic or unproved view is held, never written
    elsif r.d is not null and r.iv is distinct from 'true'::jsonb then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'dated_audience_not_proved');
    elsif v_cs is not null and (r.y is null or v_mon is null) then v_res := jsonb_build_object('outcome', 'held', 'reason', v_cs);
    -- CF-247 s2126 (QA HOLDs #2461 18:27; release 97 §1): a month-only row stands on the read's international view (JSON true) and on the entry's own signed quote or period printing the month followed by exactly the target year, no other year
    elsif r.d is null and r.y is not null and v_mon is not null
          and r.iv is distinct from 'true'::jsonb then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_audience_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null
          and (not (coalesce(r.quote, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M')
                    or coalesce(r.period, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M'))
               or security.intake_commencement_year_proof_v1(r.facts, r.quote, array[r.period], r.y) ? 'hold') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_year_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null then
      -- CF-247 s2123 (release 111 §1(b), 113 §2): a month-only entry is a month-only row, the month and year as printed, no day (Rule B: a day is
      -- never inferred from a month); an active row of the same year and month (dated in it, or undated and labelled with it) is unchanged
      if r.campus is not null then
        v_campus := security.intake_named_campus_v1(r.provider_id, r.campus);  -- s2185 T14: the campus is found as D74 finds it
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.intake_year = r.y
         and (extract(month from x.start_date) = v_mon
              or (x.start_date is null and lower(coalesce(x.intake_label, '')) ~ ('\m' || lower(to_char(make_date(2000, v_mon, 1), 'FMMonth')) || '\M')))
         and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(make_date(r.y, v_mon, 1), 'FMMonth YYYY')), null, v_campus, 'active', security.coverage_sweep_source(r.provider_id),
                  r.evidence_id, 0.9, lower(r.course_code) || ':page:month:' || r.y::text || '-' || lpad(v_mon::text, 2, '0') || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'month_only', 'intake_id', v_id, 'month', v_mon, 'year', r.y); v_courses := v_courses || r.course_id;
            -- CF-247 s2126 (QA HOLD #2461 18:27): one reversible receipt for the row on the shared insert path, whichever caller ran the writer
            insert into pipeline.admin_control_events (area, action, target, detail)
            values ('intakes', 'month_only_insert', v_id::text,
                    jsonb_build_object('contract', 'pilot_write_v1', 'table', 'catalogue.course_intakes', 'field', 'intakes', 'write', 'insert', 'row_id', v_id,
                                       'course_id', r.course_id, 'provider_id', r.provider_id, 'job', p_job, 'evidence_id', r.evidence_id, 'month', v_mon, 'year', r.y,
                                       'period', r.period, 'quote', left(r.quote, 300), 'start_date', null, 'reversible', true,
                                       'reverse', jsonb_build_object('deactivate', v_id),
                                       'decision', 'COORD-S1 releases 111 §1(b) and 113 §2: a month-only entry is a month-only row, no day'));
          end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    elsif r.d is null or r.y is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'no_date');
    elsif r.kind = 'month' and lower(coalesce(r.quote, '')) !~ ('\m' || lower(to_char(r.d, 'FMMonth')) || '\M|\m' || lower(to_char(r.d, 'Mon')) || '\M') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'rule_b_month_differs');
    else
      if r.campus is not null then
        v_campus := security.intake_named_campus_v1(r.provider_id, r.campus);  -- s2185 T14: the campus is found as D74 finds it
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.start_date = r.d and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(r.d, 'FMMonth')), r.d, v_campus, 'active', security.coverage_sweep_source(r.provider_id), r.evidence_id, 0.9,
                  lower(r.course_code) || ':page:' || r.d::text || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'admitted', 'intake_id', v_id,
    'first_cycle_after',jsonb_build_object('course_id',r.course_id,'intake_year',r.y,
      'intake_label',coalesce(r.period,to_char(r.d,'FMMonth')),'start_date',r.d,'campus_id',v_campus,
      'status','active','source_id',security.coverage_sweep_source(r.provider_id),'evidence_id',r.evidence_id)); v_courses := v_courses || r.course_id; end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r.course_id, 'date', r.d, 'campus', r.campus) || v_res
                                        || case when v_cs is not null then jsonb_build_object('calendar_date_dropped', v_cs) else '{}'::jsonb end);  -- CF-247 s2127
    k := v_res->>'outcome' || coalesce(':' || (v_res->>'reason'), '');
    v_n := jsonb_set(v_n, array[k], to_jsonb(coalesce((v_n->>k)::int, 0) + 1));
  end loop;
  v_pub := security.gdam_publish_v1(v_courses, 'courses', 'intakes');
  return jsonb_build_object('job', p_job, 'rows', v_out, 'counts', v_n, 'publish', v_pub,
    'readback', (select jsonb_build_object('sampled', coalesce(sum(z.n), 0), 'by_class', coalesce(jsonb_object_agg(z.c, z.n), '{}'::jsonb)) from (
                   select coalesce(b->>'class', '?') || coalesce(':' || (b->>'reason'), '') c, count(*) n
                     from (select security.intake_readback_v1((x->>'intake_id')::uuid) b
                             from jsonb_array_elements(v_out) x where x->>'outcome' = 'admitted' limit v_sample) s group by 1) z));
end $function$
;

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
        v_nr uuid[]; nj record; v_nf jsonb; v_nc uuid[]; v_w jsonb; w jsonb;  -- CF-247 s2123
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
  -- CF-247 s2123 (release 111 §1(a), 113 §2): a chosen course with no active intake row takes the cycle writer's insert path. Its newest signed
  -- fields_v1 read of its bound page, when its intakes were read, its printed code is the course's own (GOLD2) and it does not declare a
  -- non-international view, is admitted by security.reader_job_admit_intakes_v1 for that course only (fence claimed, scope courses): dated rows
  -- are filled, a month-only row is held MONTH_ONLY_NO_DAY (written, no day), anything else is held by the writer's reason; one receipt per row
  v_nr := array(select x from unnest(p_courses) x where not exists (select 1 from catalogue.course_intakes i where i.course_id = x and i.status = 'active'));
  if cardinality(v_nr) > 0 then
    for nj in
      select z.job_id, array_agg(distinct z.course_id) courses
        -- CF-247 s2126 (QA HOLDs #2461 18:27): the newest successful result of the bound page's own bytes, fenced by the job that stored it, current
        -- (security.read_due_v1 finds no newer build, configuration or rule), and international (JSON true)
        -- CF-247 s2161 (release 142): or the course's newest signed read of its switched-on intakes view, taken first when it read intakes
        -- (a view read that read none never displaces the bound page's read)
        from (select distinct on (q.course_id) q.course_id, q.job_id, q.output, q.course_code, q.provider_id, q.evidence_id, q.url, q.signed
                from (select g.course_id, r.job_id, r.output, c.course_code, c.provider_id, g.evidence_id, g.url, r.recorded_at, 1 rank,
                             exists (select 1 from pipeline.reader_job_items i where i.job_id = r.job_id and i.evidence_id = r.evidence_id and i.route = r.route
                                       and i.result_reader_version = r.reader_version and i.fenced) signed
                        from pipeline.coverage_course_pages g
                        join catalogue.courses c on c.id = g.course_id
                        join pipeline.evidence_artifacts e on e.id = g.evidence_id
                        join pipeline.reader_job_results r on r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
                       where g.course_id = any (v_nr) and g.status = 'bound' and g.evidence_id is not null
                      union all
                      select g.course_id, vr.job_id, vr.output, c.course_code, c.provider_id, vr.evidence_id, g.url, vr.recorded_at,
                             case when vr.output->>'intake_status' = 'read' then 0 else 2 end, true
                        from pipeline.coverage_course_pages g
                        join catalogue.courses c on c.id = g.course_id
                        cross join lateral security.intake_view_reads_v1(g.course_id) vr
                       where g.course_id = any (v_nr) and g.status = 'bound' and g.evidence_id is not null) q
               order by q.course_id, q.rank, q.recorded_at desc) z
       -- CF-247 s2156 (release 137): the primary code, or the signed cricos_codes under the page identity check (a combined page)
       where z.signed and z.output->>'intake_status' = 'read' and security.intake_read_names_course_v2(z.course_id, z.course_code, z.output, z.url, z.evidence_id)  -- CF-247 s2240
         and z.output->'international_view' = 'true'::jsonb
         and coalesce(security.read_due_v1(z.course_id, z.evidence_id, 'fields_v1', 'intakes') ->> 'why', '')
             not in ('build_unconfirmed', 'build_superseded', 'module_switched_on', 'rules_changed')
       group by z.job_id
    loop
      v_nf := security.mdg_governed_begin_v1('admit_now_rows:' || p_unit, nj.courses, array['intakes'], null);
      v_nc := array(select x::uuid from jsonb_array_elements_text(coalesce(v_nf->'claimed', '[]'::jsonb)) x);
      if coalesce(cardinality(nj.courses), 0) > coalesce(cardinality(v_nc), 0) then
        v := security.admit_now_hold_v1(v, 'HELD:FENCED', coalesce(cardinality(nj.courses), 0) - coalesce(cardinality(v_nc), 0));
      end if;
      if cardinality(v_nc) > 0 then
        v_w := security.reader_job_admit_intakes_v1(nj.job_id, v_nf || jsonb_build_object('scope_courses', to_jsonb(v_nc)));
        for w in select x from jsonb_array_elements(case when jsonb_typeof(v_w->'rows') = 'array' then v_w->'rows' else '[]'::jsonb end) x loop
          if w->>'outcome' = 'month_only' then
            -- CF-247 s2126: the writer keeps the month-only row's receipt (one per row, whichever caller ran it)
            v_receipts := v_receipts + 1; v := security.admit_now_hold_v1(v, 'MONTH_ONLY_NO_DAY');
          elsif w->>'outcome' = 'admitted' then
            insert into pipeline.admin_control_events (area, action, target, detail, actor)
            values ('intakes', 'admit_now_intake_insert', w->>'intake_id',
                    jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now', 'unit', p_unit, 'table', 'catalogue.course_intakes', 'field', 'intakes',
                                       'write', 'insert', 'row_id', w->>'intake_id', 'course_id', w->>'course_id', 'provider_id', p_provider, 'job', nj.job_id,
                                       'outcome', w->>'outcome', 'after', w - 'course_id', 'reversible', true,
                                       'reverse', jsonb_build_object('deactivate', w->>'intake_id'),
                                       'decision', 'COORD-S1 releases 111 §1 and 113 §2: a course with no intake row takes the rows its signed read proves'), p_actor);
            v_receipts := v_receipts + 1;
            if w->>'outcome' = 'admitted' then v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + 1));
            else v := security.admit_now_hold_v1(v, 'MONTH_ONLY_NO_DAY'); end if;
          elsif w->>'outcome' = 'unchanged' then v := jsonb_set(v, '{unchanged}', to_jsonb((v->>'unchanged')::int + 1));
          else v := security.admit_now_hold_v1(v, upper(coalesce(w->>'reason', w->>'outcome', 'held')));
          end if;
        end loop;
      end if;
      perform security.mdg_governed_end_v1(v_nf, 'admit_now_intake_rows');
    end loop;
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
end $function$
;

do $post$
begin
  if (select prosrc from pg_proc where oid = 'security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure) !~ 'intake_read_names_course_v2\(g\.course_id, c\.course_code, res\.output, g\.url, res\.evidence_id\)'
     or (select prosrc from pg_proc where oid = 'security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure) !~ 'intake_read_names_course_v2\(z\.course_id, z\.course_code, z\.output, z\.url, z\.evidence_id\)'
     or (select prosrc from pg_proc where oid = 'security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure) !~ 's2240'
     or (select md5(prosrc) from pg_proc where oid = 'security.intake_read_names_course_v1(uuid,text,jsonb,text)'::regprocedure) is distinct from 'c4b3b009f9c65587466ccaa122eee4b6' then
    raise exception 's2240 read-back: a definition is not as written'; end if;
end $post$;
