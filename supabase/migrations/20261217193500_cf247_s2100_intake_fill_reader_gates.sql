-- CF-247 s2100 Engine-ReaderGateMaintenance: the calendar intake fill applies the reader's own audience, target-year and variant checks; case
-- qualification refuses a job whose manifest mapping digest is not the version's (COORD-S1 release 90 items 1 (P0) and 2; QA-1 21 Dec 02:18;
-- S1-Build standing order v7.4.3 §2, Engine-ReaderGateMaintenance fixes approved by name; MANDATE-V743 rules 4 and 5, one admittance flow).
--   * Defect (release 90 item 1, release 87 item 2 partial): security.intake_fill_gate_v1 (s2094) stopped at "own evidence read, own code printed,
--     not a domestic URL, term family named". It did not apply the reader's own international-view, target-year and variant checks before it dated
--     an intake, so a matching-code, container-read, neutral-URL page that excludes international students, prints only another year, or belongs
--     to another variant of the code could still be dated from the calendar.
--   * Fix: security.intake_fill_gate_v2 adds, in the reader path's order (security.d74_intake_proofs_v1), after the GOLD2 code check:
--       a. variant: the printed registry code resolves to exactly one active course of the university, and it is this course - else held
--          VARIANT_MISMATCH;
--       b. binding: the page is the course's own active official page (security.d74_same_course_page_v1) or a configured companion page
--          (rule key intakes.companion_pages) whose stored copy is this course - else held OFFICIAL_COURSE_BINDING_MISSING;
--       c. audience: the container proved the international view (output international_view, as the reader path) - else held
--          INTERNATIONAL_VIEW_UNPROVED; the page text matches none of the configured exclusion words (rule key all.capture_domestic_patterns)
--          - else held AUDIENCE_INTERNATIONAL_EXCLUDED;
--       d. target year: the year being dated is one the page prints (container output year_presence.intake_years); where the page prints years
--          but not that one, or the container recorded no year presence and the page text prints only other years
--          (security.d74_quote_other_year_only_v1), held TARGET_YEAR_UNPROVED. A page that prints no year keeps the calendar's year (charter §4).
--     The s2094 checks (evidence read, own code, domestic URL, term family, hedged closing sentence) are unchanged and keep their order.
--     security.intake_fill_gate_v1 now delegates to v2, and security.intake_dates_apply_v1 passes the year it plans to write, so every caller of
--     the fill goes through the same gates. Words come only from rule keys; no catalogue value is in code.
--   * Defect (release 90 item 2, #2430 proof gap): security.uni_adapter_mapping_qualify_cases_v1 recorded the job's manifest mapping digest but
--     never compared it with the version's own digest, so a job that ran other mapping content under the same provider, version and build could
--     qualify the version.
--   * Fix: before any case is matched, the job's manifest digest must equal the version's digest (sha256 of the stored mapping, the convention of
--     svc_module_compare_submit_v1 and security.engine_module_qualify_v1); otherwise the call is refused and no successor is saved.
--   * No row is changed by this migration. The 23 flagged intake rows' governed withdrawal stays with the Platform Admin.
-- G3 untouched. Nothing dropped. Spend: none.
-- Replaces: the s2094 calendar fill gate (security.intake_fill_gate_v1 body, now a delegate of v2); the unchecked manifest digest in case qualification
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2100-intake-fill-reader-gates-contract.spec.mjs; rolled-back database test supabase/tests/s2100_intake_fill_reader_gates.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pin$
begin
  if md5(replace(pg_get_functiondef('security.intake_fill_gate_v1(uuid,text[],text,text,boolean,text[])'::regprocedure), chr(13), '')) <> '172d9ef7e7b3614442d2d8b7fc4e1821' then
    raise exception 's2100 pre-check: intake_fill_gate_v1 changed since it was read';
  end if;
end $pin$;

create or replace function security.intake_fill_gate_v2(p_intake uuid, p_periods text[], p_page_text text, p_deadline_quote text,
                                                        p_takes_deadline boolean, p_families text[], p_year integer)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
-- CF-247 s2100: the reader path's gates for one planned calendar fill. Returns {} to apply, {"hold": reason} to hold the row, or
-- {"deadline_hold": reason} to apply the start but hold the closing date. p_families: the period family words the approved calendars use.
-- p_year: the year the fill would write (null: the row's own year, else the container's target year).
declare i record; v_out jsonb; v_code text; v_url text; v_hash text; v_named text[]; v_plan text[]; v_hedge jsonb; v_res jsonb := '{}'::jsonb;
        v_text text; v_excl text; v_year int; v_years jsonb; v_cp jsonb;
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
  if jsonb_typeof(v_years) = 'array' then
    if jsonb_array_length(v_years) > 0 and not (v_years @> to_jsonb(v_year)) then return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED'); end if;
  elsif security.d74_quote_other_year_only_v1(v_text, v_year) then
    return jsonb_build_object('hold', 'TARGET_YEAR_UNPROVED');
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
end $f$;
comment on function security.intake_fill_gate_v2(uuid, text[], text, text, boolean, text[], integer) is
  'CF-247 s2100: the reader path''s gates for one planned calendar intake fill: container-read evidence, GOLD2 code, variant (code resolves to this course only), official binding, domestic view, international view, exclusion words (all.capture_domestic_patterns), target year printed, term family bound by the page, and the hedged closing-sentence rule (intakes.deadline_hedge_patterns).';
revoke all on function security.intake_fill_gate_v2(uuid, text[], text, text, boolean, text[], integer) from public, anon, authenticated;

-- v1 delegates, so any caller of the old signature passes every gate
create or replace function security.intake_fill_gate_v1(p_intake uuid, p_periods text[], p_page_text text, p_deadline_quote text,
                                                         p_takes_deadline boolean, p_families text[])
returns jsonb language sql stable security definer set search_path to '' as $f$
  -- CF-247 s2100: delegates to security.intake_fill_gate_v2 (the row's own year, else the container's target year)
  select security.intake_fill_gate_v2(p_intake, p_periods, p_page_text, p_deadline_quote, p_takes_deadline, p_families, null)
$f$;
comment on function security.intake_fill_gate_v1(uuid, text[], text, text, boolean, text[]) is
  'CF-247 s2094, s2100: delegates to security.intake_fill_gate_v2, so every caller passes the reader path''s gates.';
revoke all on function security.intake_fill_gate_v1(uuid, text[], text, text, boolean, text[]) from public, anon, authenticated;

update pipeline.reader_rule_keys
   set used_by = used_by || '; security.intake_fill_gate_v2 (s2100)'
 where field = 'all' and rule_key = 'capture_domestic_patterns' and strpos(coalesce(used_by, ''), 'intake_fill_gate_v2') = 0;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2100 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2100 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- the fill passes the year it plans to write
select pg_temp.cf_edit_def('security.intake_dates_apply_v1(integer,uuid[])'::regprocedure, 'f4c00f1015d897fdfe2d4cadd7f0c7ef',
  array[$oa$      v_gate := security.intake_fill_gate_v1(p.intake_id, p.periods, p.page_quote, p.deadline_quote, p.new_deadline is not null, v_fams);$oa$],
  array[$na$      -- CF-247 s2100 (release 90 item 1): the reader's own variant, binding, audience and target-year checks too, for the year being written
      v_gate := security.intake_fill_gate_v2(p.intake_id, p.periods, p.page_quote, p.deadline_quote, p.new_deadline is not null, v_fams,
                                             coalesce(p.new_year, extract(year from p.new_start)::int));$na$]);

-- case qualification: the job's manifest digest must be the version's own
select pg_temp.cf_edit_def('security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure, '9378ebc13ae682dcde66b1d7f3f7b870',
  array[$ob$  if not found then raise exception 'INVALID_INPUT: the job did not read this university at mapping version %', p_version using errcode = '22023'; end if;$ob$],
  array[$nb$  if not found then raise exception 'INVALID_INPUT: the job did not read this university at mapping version %', p_version using errcode = '22023'; end if;
  -- CF-247 s2100 (release 90 item 2): the job ran this version's own mapping content (manifest digest = the version's digest), before any case
  if v_manifest_sha is null or v_manifest_sha is distinct from encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') then
    raise exception 'INVALID_INPUT: the job''s manifest mapping digest % is not the digest of mapping version %', coalesce(v_manifest_sha, 'none'), p_version
      using errcode = '22023';
  end if;$nb$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.intake_dates_apply_v1(integer,uuid[])'::regprocedure);
        q text := pg_get_functiondef('security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure);
begin
  if strpos(d, 'v_gate := security.intake_fill_gate_v2(p.intake_id, p.periods, p.page_quote, p.deadline_quote, p.new_deadline is not null, v_fams,') = 0 then
    raise exception 's2100 read-back: the fill does not pass the v2 gate'; end if;
  if strpos(pg_get_functiondef('security.intake_fill_gate_v1(uuid,text[],text,text,boolean,text[])'::regprocedure), 'security.intake_fill_gate_v2(') = 0 then
    raise exception 's2100 read-back: v1 does not delegate to v2'; end if;
  if strpos(q, 'v_manifest_sha is distinct from encode(sha256(convert_to(v.mapping::text, ''UTF8'')), ''hex'')') = 0 then
    raise exception 's2100 read-back: case qualification does not compare the manifest digest'; end if;
  if has_function_privilege('authenticated', 'security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)', 'execute') then
    raise exception 's2100 read-back: the gate is open to signed-in users'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2100 read-back: build drift is not empty'; end if;
end $rb$;
