-- CF-247 s2106 Engine-ReaderGateMaintenance: a passed case qualification can be switched on, re-checked case by case against its own job with
-- today's rules; fee positives state audience and year disclaimer as JSON booleans; the case scope resolves active course identity
-- (COORD-S1 release 94 §1 (P0); S3-Build QA-9 21 Dec 06:10 on row 501 and #2442).
--   * Defect 1 (P0, release 94 §1): Charles Sturt fees v19 passed its cases (module qualification row 501, baseline cases) and the switch-on
--     refused BOUND_TO_OTHER_BUILD: none. The fees/intakes branch of security.mapping_module_activate_service_v1 used the module row only when it
--     was saved after v.qualified_at; the case qualifier writes both at the same moment, so the row was ignored, the version's own
--     qualification (against_cases) holds no reader_build, and the agreement figures (fee_agree, fee_pilot_read) do not exist for a cases baseline.
--   * Fix 1: new security.mapping_case_switch_v1(provider, module, version, intended build, confirmation time). It applies when the newest module
--     row of that exact version and module is a cases row, and refuses unless:
--       - the module passed, every case matched, and the cases are at least the settings mapping.case_min_positives and
--         mapping.case_min_must_be_empty (G2);
--       - the row, its result and its binding name the intended confirmed build, and the row was saved at or after the confirmation;
--       - the binding is this provider, this module and the row's own job, and its module digest is the version's own digest and the digest of
--         the version the job read;
--       - the case set of the version the job read is the bound set, with the same positives and must-be-empty cases;
--       - every bound case still matches when re-checked now against the job's stored results with today's case rules (QA-9: "re-evaluate the
--         original bound results before relying on a historic pass").
--     The switch-on uses these case results in place of the agreement figures. A failed case set, another build, another module, a digest that
--     is not the version's own, or a case that no longer matches each refuse with the reason and leave the active version unchanged.
--   * Defect 2 (QA-9): a fee positive with international_view, domestic_view or year_disclaimer left out of the proof still passed; the second
--     check loop reads only the keys supplied.
--   * Fix 2: a fee positive must also hold international_view as JSON true and domestic_view and year_disclaimer as JSON false (present). The
--     per-case check moves, unchanged otherwise, into security.mapping_case_verdict_v1, which the case qualifier and the switch-on both call.
--   * Defect 3 (QA-9): security.case_evidence_in_scope_v1 returned true for any bound copy before testing the course's status, ambiguity or the
--     stored copy's own identity: a sole inactive binding, or a page bound to A that prints B, passed.
--   * Fix 3: a binding counts only for an active course of the university. The stored copy's identity (GOLD2 order) must name at most one active
--     course and, when it names one, that course must be among the active bound courses; with no identity, the page must be bound to exactly
--     one active course. The unbound route (identity, then address) is unchanged.
-- No case, mapping, qualification, activation or catalogue row is changed by this migration. Two settings are added. G3 untouched. Nothing
-- dropped or deleted. No catalogue value in code. No job, schedule or spend.
-- Replaces: the fees/intakes switch-on reading only agreement figures for a cases qualification; the per-case check inside the case qualifier;
--   the bound-first case scope
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2106-case-switch-on-contract.spec.mjs; rolled-back database test supabase/tests/s2106_case_switch_on.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

-- the definitions this migration replaces are the ones read on 21 Dec 2026
do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure, '00422f5a97ffb4b058859def55ba98b3'),
      ('security.case_evidence_in_scope_v1(uuid,text,uuid)'::regprocedure, 'a1ebfa2734063cd003c47bd125a828af'),
      ('security.mapping_module_activate_service_v1(uuid,text,integer,text,text)'::regprocedure, '92a86f19aa0edea68abfb5eaeb74ce43')) t(sig, m) loop
    if md5(replace(pg_get_functiondef(r.sig), chr(13), '')) <> r.m then
      raise exception 's2106 pre-check: % changed since it was read (definition md5 %)', r.sig, md5(replace(pg_get_functiondef(r.sig), chr(13), ''));
    end if;
  end loop;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'mapping.case_min_positives', 'Switch-on: fewest positive cases in a case qualification',
        'A reader version qualified against its test cases is switched on only when its passed case set holds at least this many positive cases (a value is expected).',
        'number', to_jsonb(1), 1, 1000, 'cases', 3539, 'CF-247 s2106 (release 94 §1)', 'Job sizes', 'security.mapping_case_switch_v1 (s2106)'),
       ('pipeline', 'mapping.case_min_must_be_empty', 'Switch-on: fewest must-be-empty cases in a case qualification',
        'A reader version qualified against its test cases is switched on only when its passed case set holds at least this many must-be-empty cases (no value may be read).',
        'number', to_jsonb(1), 1, 1000, 'cases', 3540, 'CF-247 s2106 (release 94 §1)', 'Job sizes', 'security.mapping_case_switch_v1 (s2106)')
on conflict (toolset_key, key) do nothing;

-- Fix 3: the case scope resolves active course identity before a binding counts
create or replace function security.case_evidence_in_scope_v1(p_provider uuid, p_field text, p_evidence uuid)
returns boolean language plpgsql stable security definer set search_path to '' as $f$
-- CF-247 s2104 (release 93 §1): a qualification case's evidence is in scope when it is a page the read path uses for one course of this
-- university and this field: the university's own page, bound to one of its courses, or tied to exactly one of its active courses by the stored
-- copy's identity (GOLD2 order) or, with no identity, by its address. Another field's companion page alone is not this field's page.
-- CF-247 s2106 (QA-9): a binding counts only for an active course; the stored copy's identity must agree with it, and with no identity the page
-- must be bound to exactly one active course.
declare v_url text; v_ident uuid[]; v_tied uuid[]; v_bound uuid[];
begin
  select e.source_url into v_url from pipeline.evidence_artifacts e where e.id = p_evidence;
  if v_url is null or security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then return false; end if;
  -- another field's configured companion page, and not this field's
  if exists (select 1 from (select distinct s.module from pipeline.mapping_module_state s where s.provider_id = p_provider and s.module <> p_field) f
              cross join lateral jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, f.module, 'companion_pages', '[]'::jsonb)) = 'array'
                                                                then security.reader_rule_v1(p_provider, f.module, 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
              where v_url ~ cp)
     and not exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, p_field, 'companion_pages', '[]'::jsonb)) = 'array'
                                                                then security.reader_rule_v1(p_provider, p_field, 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                      where v_url ~ cp) then
    return false;
  end if;
  -- GOLD2 order: the stored copy's identity (CRICOS, own code, exact title) must name at most one active course of this university
  v_ident := array(select distinct s.course_id from security.stored_copy_identity_v1(p_provider, p_evidence) s
                     join catalogue.courses co on co.id = s.course_id and co.provider_id = p_provider and co.lifecycle_status = 'active');
  if cardinality(v_ident) > 1 then return false; end if;
  -- s2106: this copy bound to active courses of this university; the identity, when there is one, must be one of them
  v_bound := array(select distinct g.course_id from pipeline.coverage_course_pages g
                     join catalogue.courses co on co.id = g.course_id and co.provider_id = p_provider and co.lifecycle_status = 'active'
                    where g.evidence_id = p_evidence and g.status = 'bound');
  if cardinality(v_bound) > 0 then
    if cardinality(v_ident) = 1 then return v_ident[1] = any (v_bound); end if;
    return cardinality(v_bound) = 1;
  end if;
  v_tied := array(select distinct g.course_id from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e2 on e2.id = g.evidence_id
                    join catalogue.courses co on co.id = g.course_id and co.provider_id = p_provider and co.lifecycle_status = 'active'
                   where g.status = 'bound' and split_part(e2.source_url, '#', 1) = split_part(v_url, '#', 1));
  if cardinality(v_ident) = 1 then return cardinality(v_tied) = 0 or v_ident[1] = any (v_tied); end if;
  -- no identity: the address must name one course (a bound address, else an active official link to the same course page)
  if cardinality(v_tied) = 0 then
    v_tied := array(select distinct l.course_id from catalogue.course_links l
                      join catalogue.courses co on co.id = l.course_id and co.provider_id = p_provider and co.lifecycle_status = 'active'
                     where l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, v_url));
  end if;
  return cardinality(v_tied) = 1;
end $f$;
comment on function security.case_evidence_in_scope_v1(uuid, text, uuid) is
  'CF-247 s2104, s2106: true when a qualification case''s evidence is a page the read path uses for one active course of the university and that field (own page; bound to an active course its stored identity agrees with, or tied to exactly one active course by stored-copy identity or address).';
revoke all on function security.case_evidence_in_scope_v1(uuid, text, uuid) from public, anon, authenticated;

-- Fix 2: one case's verdict, shared by the case qualifier and the switch-on re-check
create or replace function security.mapping_case_verdict_v1(p_provider uuid, p_version integer, p_module text, p_job uuid, p_evidence uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
-- CF-247 s2106 (release 94 §1, QA-9): the verdict of one case of a mapping version against a finished job's stored results. The checks are the
-- case qualifier's (s2090, s2091, s2097, s2104), with fee positives also requiring international_view true and domestic_view and year_disclaimer
-- false as JSON booleans.
declare v pipeline.uni_adapter_mapping_versions%rowtype; c pipeline.mapping_qualify_cases%rowtype; m text := p_module; o jsonb; pr jsonb; ok boolean := false; why text;
        v_dig text; v_need_period boolean; v_need_year boolean; v_first_year boolean; v_true text[]; v_false text[];
        -- fixed: the proof's check polarity, as d74-proof.ts writes it (true means the check holds, except these, where true means a failure)
        v_bad_when_true text[] := array['domestic_view', 'excluded', 'bands_differ', 'block_incomplete', 'year_disclaimer'];
begin
  select * into v from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.version = p_version;
  select * into c from pipeline.mapping_qualify_cases x where x.provider_id = p_provider and x.version = p_version and x.module = p_module and x.evidence_id = p_evidence;
  if v.provider_id is null or c.evidence_id is null then
    return jsonb_build_object('evidence_id', p_evidence, 'must_be_empty', null, 'matched', false, 'why', 'no such case for this version and module');
  end if;
  v_dig := security.mapping_module_digest_v1(p_provider, p_version, m);
  -- s2097: where the draft declares a period or a year, a positive case must state it so it is checked
  v_need_period := (m = 'fees' and jsonb_typeof(v.mapping -> 'fee') = 'object' and v.mapping -> 'fee' ? 'period') or (m = 'intakes' and v.mapping ? 'calendar');
  v_need_year := (m = 'fees' and (v.mapping ? 'year_context' or (jsonb_typeof(v.mapping -> 'calendar') = 'object' and v.mapping -> 'calendar' ? 'year')))
                 or (m = 'intakes' and v.mapping ? 'calendar');
  -- s2097: scope, digest and declared period and year first
  if not exists (select 1 from pipeline.reader_job_items ji where ji.job_id = p_job and ji.evidence_id = c.evidence_id) then
    why := 'cross-scope: the case evidence is not an item of this job';
  -- s2104 (release 93 §1): exactly the evidence the read path uses for a course and this field at this university
  elsif not security.case_evidence_in_scope_v1(p_provider, m, c.evidence_id) then
    why := 'cross-scope: the case evidence is not a page the read path uses for one course and this field at this university';
  elsif c.mapping_module_sha256 is null or c.mapping_module_sha256 is distinct from v_dig then
    why := 'stale: the case was set for another module digest';
  elsif not c.must_be_empty and m = 'fees' and ((v_need_period and not c.expected ? 'period') or (v_need_year and not c.expected ? 'year')) then
    why := 'the case does not state the period and year the draft declares';
  elsif not c.must_be_empty and m = 'intakes' and (v_need_period or v_need_year)
        and exists (select 1 from jsonb_array_elements(c.expected) x where (v_need_period and not x ? 'period') or (v_need_year and not x ? 'year')) then
    why := 'the case does not state the period and year the draft declares';
  end if;
  if why is null then
    select x.output into o from pipeline.reader_job_item_results x where x.job_id = p_job and x.evidence_id = c.evidence_id and x.status = 'ok' limit 1;
    pr := (select e from jsonb_array_elements(coalesce(o -> 'd74_proof' -> 'rows', '[]'::jsonb)) e where e ->> 'field' = m limit 1);
    -- s2104: the first-year exception holds only for a consistent first-year output, proof and expected period
    v_first_year := coalesce(m = 'fees' and pr ->> 'period' = 'first_year' and coalesce(o -> 'fee' ->> 'period', o ->> 'fee_period') = 'first_year'
                             and (not c.expected ? 'period' or c.expected ->> 'period' = 'first_year'), false);
    -- s2104 and s2106 (QA-9): the fee proof keys that must be present as JSON true, and those that must be present as JSON false
    -- (a case that states a year or a period needs the same proof as a draft that declares one)
    v_true := array['quote_on_page', 'aud_value', 'international_view']
              || case when v_need_year or c.expected ? 'year' then array['target_year'] else '{}'::text[] end
              || case when (v_need_period or c.expected ? 'period') and not v_first_year then array['period_allowed', 'basis_proved'] else '{}'::text[] end;
    v_false := array['domestic_view', 'year_disclaimer'];
    if o is null then why := 'no ok result for this evidence in the job';
    elsif m = 'fees' then
      if c.must_be_empty then
        ok := jsonb_typeof(o -> 'fee') is distinct from 'object'; why := case when not ok then 'a fee was read where none is expected' end;
      elsif jsonb_typeof(o -> 'fee') is distinct from 'object' then why := 'no fee read';
      elsif (o -> 'fee' ->> 'amount')::numeric is distinct from (c.expected ->> 'amount')::numeric then why := 'amount differs';
      -- s2104: the output states one period (fee.period, as the reader prefers it, and fee_period agree)
      elsif o -> 'fee' ? 'period' and o ? 'fee_period' and (o -> 'fee' ->> 'period') is distinct from (o ->> 'fee_period') then why := 'conflicting periods in the output';
      elsif c.expected ? 'period' and coalesce(o -> 'fee' ->> 'period', o ->> 'fee_period') is distinct from (c.expected ->> 'period') then why := 'period differs';
      elsif c.expected ? 'year' and (o -> 'fee' ->> 'year') is distinct from (c.expected ->> 'year') then why := 'year differs';
      elsif pr is null then why := 'no fee proof row';
      elsif jsonb_typeof(pr -> 'checks') is distinct from 'object' or pr -> 'checks' = '{}'::jsonb then why := 'empty proof checks (no vacuous pass)';  -- s2097
      elsif exists (select 1 from unnest(v_true) k where (pr -> 'checks' -> k) is distinct from 'true'::jsonb) then
        why := 'a required proof check is missing, null or not true: '
               || (select string_agg(k, ', ' order by k) from unnest(v_true) k where (pr -> 'checks' -> k) is distinct from 'true'::jsonb);
      elsif exists (select 1 from unnest(v_false) k where (pr -> 'checks' -> k) is distinct from 'false'::jsonb) then  -- s2106 (QA-9)
        why := 'a required proof check is missing, null or not false: '
               || (select string_agg(k, ', ' order by k) from unnest(v_false) k where (pr -> 'checks' -> k) is distinct from 'false'::jsonb);
      elsif exists (select 1 from jsonb_each(pr -> 'checks') k
                     where not (v_first_year and k.key in ('period_allowed', 'basis_proved'))  -- as D74 (s2000): first-year wording is its own proof
                       and ((k.key = any (v_bad_when_true) and k.value is distinct from 'false'::jsonb)
                            or (not (k.key = any (v_bad_when_true)) and k.value is distinct from 'true'::jsonb))) then
        why := 'a proof check failed: ' || (select string_agg(k.key, ', ' order by k.key) from jsonb_each(pr -> 'checks') k
                                            where not (v_first_year and k.key in ('period_allowed', 'basis_proved'))
                                              and ((k.key = any (v_bad_when_true) and k.value is distinct from 'false'::jsonb)
                                                   or (not (k.key = any (v_bad_when_true)) and k.value is distinct from 'true'::jsonb)));
      else ok := true; end if;
    else  -- intakes
      if c.must_be_empty then
        ok := coalesce(jsonb_array_length(case when jsonb_typeof(o -> 'intakes') = 'array' then o -> 'intakes' end), 0) = 0;
        why := case when not ok then 'intake rows were read where none are expected' end;
      elsif jsonb_typeof(o -> 'intakes') is distinct from 'array' or jsonb_array_length(o -> 'intakes') <> jsonb_array_length(c.expected) then
        why := 'row count differs (read ' || coalesce(jsonb_array_length(case when jsonb_typeof(o -> 'intakes') = 'array' then o -> 'intakes' end), 0)
               || ', expected ' || jsonb_array_length(c.expected) || ')';
      -- s2091: each expected row is met by its own read row, never one read row for two expectations
      elsif not security.jsonb_rows_contain_match_v1(c.expected, o -> 'intakes') then
        why := 'an expected row is not read';
      elsif pr is null then why := 'no intake proof row';
      elsif jsonb_typeof(pr -> 'checks') is distinct from 'object' or pr -> 'checks' = '{}'::jsonb then why := 'empty proof checks (no vacuous pass)';  -- s2097
      elsif exists (select 1 from jsonb_each(pr -> 'checks') k  -- s2104: JSON booleans, never the text 'true'
                     where (k.key = any (v_bad_when_true) and k.value is distinct from 'false'::jsonb) or (not (k.key = any (v_bad_when_true)) and k.value is distinct from 'true'::jsonb)) then
        why := 'a page proof check failed';
      elsif not security.jsonb_rows_contain_match_v1(c.expected,
                  (select coalesce(jsonb_agg(pw -> 'fact'), '[]'::jsonb) from jsonb_array_elements(coalesce(pr -> 'rows', '[]'::jsonb)) pw
                    where (pw -> 'checks' -> 'quote_on_page') = 'true'::jsonb and (pw -> 'checks' -> 'read_date') = 'true'::jsonb
                      and (pw -> 'checks' -> 'target_year') = 'true'::jsonb)) then  -- s2091: one passing proof row per expected row (s2104: JSON booleans)
        why := 'a row proof check failed (quote on page, read date, target year)';
      else ok := true; end if;
    end if;
  end if;
  return jsonb_build_object('evidence_id', c.evidence_id, 'must_be_empty', c.must_be_empty, 'matched', ok, 'why', why);
end $f$;
comment on function security.mapping_case_verdict_v1(uuid, integer, text, uuid, uuid) is
  'CF-247 s2106: the verdict ({evidence_id, must_be_empty, matched, why}) of one qualification case of a mapping version against a finished job''s stored results; used by the case qualifier and by the switch-on re-check.';
revoke all on function security.mapping_case_verdict_v1(uuid, integer, text, uuid, uuid) from public, anon, authenticated;

-- the case qualifier calls the shared verdict (its binding, successor and records are unchanged)
create or replace function security.uni_adapter_mapping_qualify_cases_v1(p_provider uuid, p_version integer, p_job uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2090: the cases baseline. Per module with cases: every case must match the job's typed output for its evidence and the job's
-- container proof checks for that field must pass (the proof was built with the rules of the mapping the job ran, s2090 part 1).
-- CF-247 s2097 (release 89 item 3): bound to the exact provider, module, mapping version, module digest, evidence, reader build and finished job.
-- CF-247 s2106 (release 94 §1, QA-9): each case's verdict is security.mapping_case_verdict_v1, the check the switch-on repeats.
declare v pipeline.uni_adapter_mapping_versions%rowtype; j pipeline.reader_jobs%rowtype; m text; c record; vd jsonb;
        v_mods jsonb := '{}'::jsonb; v_passed text[] := '{}'; v_res jsonb; v_rows jsonb; v_save jsonb; r jsonb;
        v_build text; v_manifest_sha text; v_dig text; v_pos int; v_neg int; v_target int;
begin
  if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) < 5 then  -- CF-247 s2104 (release 93 §3)
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  select * into v from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.version = p_version;
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if v.provider_id is null or j.id is null then raise exception 'INVALID_INPUT: unknown mapping version or job' using errcode = '22023'; end if;
  if j.state <> 'done' or j.route <> 'fields_v1' then raise exception 'INVALID_INPUT: the job must be a finished fields_v1 job' using errcode = '22023'; end if;
  -- s2097: the job is this draft's own: it read this provider at this mapping version, on the intended confirmed reader build
  select mm->>'mapping_sha256' into v_manifest_sha
    from pipeline.reader_job_manifests mf
    cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) mm
   where mf.job_id = p_job and mm->>'provider_id' = p_provider::text and mm->>'mapping_version' = p_version::text limit 1;
  if not found then raise exception 'INVALID_INPUT: the job did not read this university at mapping version %', p_version using errcode = '22023'; end if;
  -- s2100 (release 90 item 2): the job ran this version's own mapping content (manifest digest = the version's digest), before any case
  if v_manifest_sha is null or v_manifest_sha is distinct from encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') then
    raise exception 'INVALID_INPUT: the job''s manifest mapping digest % is not the digest of mapping version %', coalesce(v_manifest_sha, 'none'), p_version
      using errcode = '22023';
  end if;
  v_build := security.reader_build_intended_v1()->>'build';
  if v_build is null or j.reader_build is distinct from v_build then
    raise exception 'INVALID_INPUT: the job''s reader build % is not the intended confirmed build %', coalesce(j.reader_build, 'none'), coalesce(v_build, 'none') using errcode = '22023';
  end if;
  for m in select distinct c2.module from pipeline.mapping_qualify_cases c2 where c2.provider_id = p_provider and c2.version = p_version order by 1 loop
    v_rows := '[]'::jsonb; v_pos := 0; v_neg := 0;
    v_dig := security.mapping_module_digest_v1(p_provider, p_version, m);
    for c in select * from pipeline.mapping_qualify_cases c2 where c2.provider_id = p_provider and c2.version = p_version and c2.module = m order by c2.evidence_id loop
      if c.must_be_empty then v_neg := v_neg + 1; else v_pos := v_pos + 1; end if;
      vd := security.mapping_case_verdict_v1(p_provider, p_version, m, p_job, c.evidence_id);  -- s2106
      v_rows := v_rows || jsonb_build_object('evidence_id', c.evidence_id, 'must_be_empty', c.must_be_empty,
                                             'matched', coalesce((vd ->> 'matched')::boolean, false), 'why', vd ->> 'why');
    end loop;
    v_res := jsonb_build_object('cases', jsonb_array_length(v_rows), 'positives', v_pos, 'must_be_empty', v_neg,
                                'matched', (select count(*) from jsonb_array_elements(v_rows) x where (x ->> 'matched')::boolean),
                                -- s2097: at least one positive and one must-be-empty case, all matched
                                'passed', v_pos > 0 and v_neg > 0 and not exists (select 1 from jsonb_array_elements(v_rows) x where not (x ->> 'matched')::boolean),
                                'why', case when v_pos = 0 or v_neg = 0 then 'a module needs at least one positive and one must-be-empty case' end,
                                'binding', jsonb_build_object('provider_id', p_provider, 'module', m, 'version', p_version, 'module_digest', v_dig, 'job', p_job,
                                                              'reader_build', j.reader_build, 'manifest_mapping_sha256', v_manifest_sha,
                                                              'evidence_ids', (select coalesce(jsonb_agg(x -> 'evidence_id'), '[]'::jsonb) from jsonb_array_elements(v_rows) x)),
                                'results', v_rows);
    v_mods := v_mods || jsonb_build_object(m, v_res);
    if (v_res ->> 'passed')::boolean then v_passed := v_passed || m; end if;
  end loop;
  r := jsonb_build_object('baseline', 'cases', 'job', p_job, 'version_tested', p_version, 'modules', v_mods,
                          'passed', cardinality(v_passed) > 0, 'modules_passed', to_jsonb(v_passed), 'reader_build', j.reader_build);
  if cardinality(v_passed) > 0 and v.state = 'draft' then
    -- s2097: the qualified successor version, its module results recorded with no existing module row needed; the active mapping is untouched
    v_save := security.uni_adapter_mapping_save_v1(p_provider, v.mapping, 'qualified', jsonb_build_object('against_cases', r),
                                                    coalesce(nullif(btrim(p_reason), ''), 'qualified against its submitted test cases'),
                                                    'qualified from version ' || p_version || ' by job ' || p_job);
    v_target := (v_save ->> 'version')::int;
    insert into pipeline.mapping_module_qualifications (provider_id, version, module, baseline, job_id, reader_build, settings_sha256, result, saved_by)
    select p_provider, v_target, x, 'cases', p_job, j.reader_build, j.settings_sha256, r || jsonb_build_object('qualified_from_version', p_version),
           coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user)
      from unnest(v_passed) x
     where security.mapping_module_digest_v1(p_provider, v_target, x) is not distinct from security.mapping_module_digest_v1(p_provider, p_version, x);
    v_save := v_save || jsonb_build_object('module_results_saved', to_jsonb(v_passed), 'successor_version', v_target);
  elsif cardinality(v_passed) > 0 and v.state in ('qualified', 'active') then
    insert into pipeline.mapping_module_qualifications (provider_id, version, module, baseline, job_id, reader_build, settings_sha256, result, saved_by)
    select p_provider, p_version, x, 'cases', p_job, j.reader_build, j.settings_sha256, r, coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user)
      from unnest(v_passed) x;
    v_save := jsonb_build_object('module_results_saved', to_jsonb(v_passed), 'version', p_version, 'reader_build', j.reader_build);
  end if;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('engine', 'mapping_qualify_cases', p_provider::text || ':' || p_version, r - 'modules' || jsonb_build_object('saved', v_save,
          'counts', (select jsonb_object_agg(k, jsonb_build_object('cases', v_mods -> k -> 'cases', 'matched', v_mods -> k -> 'matched', 'passed', v_mods -> k -> 'passed'))
                       from jsonb_object_keys(v_mods) k)));
  return r || jsonb_build_object('saved', v_save);
end $f$;

-- Fix 1: the switch-on check for a cases qualification
create or replace function security.mapping_case_switch_v1(p_provider uuid, p_module text, p_version integer, p_build text, p_confirmed_at timestamptz)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
-- CF-247 s2106 (release 94 §1): {applies, why, figures}. Applies when the newest module qualification row of this exact version and module is a
-- cases row. why is null only when that row passed on the intended confirmed build, after its confirmation, bound to its own job and to the
-- version's own module digest, with every case matched, the case set unchanged, the settings' minimum positives and must-be-empty cases met,
-- and every bound case still matching today's case rules against the job's stored results.
declare q pipeline.mapping_module_qualifications%rowtype; res jsonb; mr jsonb; b jsonb; v_src int; v_own text; v_src_dig text; v_why text;
        v_min_pos int := ceil(security.pipeline_num_v1('mapping.case_min_positives', 1));
        v_min_neg int := ceil(security.pipeline_num_v1('mapping.case_min_must_be_empty', 1));
        v_bound text[]; v_now text[]; v_pos_now int; v_neg_now int; v_bad jsonb;
begin
  select x.* into q from pipeline.mapping_module_qualifications x
   where x.provider_id = p_provider and x.version = p_version and x.module = p_module order by x.saved_at desc, x.id desc limit 1;
  if q.id is null or q.baseline is distinct from 'cases' then return jsonb_build_object('applies', false); end if;
  res := q.result;
  mr := case when jsonb_typeof(res -> 'modules' -> p_module) = 'object' then res -> 'modules' -> p_module end;
  b := case when jsonb_typeof(mr -> 'binding') = 'object' then mr -> 'binding' end;
  v_src := case when b ->> 'version' ~ '^[0-9]+$' then (b ->> 'version')::int end;
  v_own := security.mapping_module_digest_v1(p_provider, p_version, p_module);
  v_src_dig := case when v_src is not null then security.mapping_module_digest_v1(p_provider, v_src, p_module) end;
  v_bound := array(select e from jsonb_array_elements_text(case when jsonb_typeof(b -> 'evidence_ids') = 'array' then b -> 'evidence_ids' else '[]'::jsonb end) e order by 1);
  v_now := array(select c.evidence_id::text from pipeline.mapping_qualify_cases c
                  where c.provider_id = p_provider and c.version = v_src and c.module = p_module order by 1);
  select count(*) filter (where not c.must_be_empty), count(*) filter (where c.must_be_empty) into v_pos_now, v_neg_now
    from pipeline.mapping_qualify_cases c where c.provider_id = p_provider and c.version = v_src and c.module = p_module;
  v_why := case
    when not coalesce(jsonb_typeof(res -> 'modules_passed') = 'array' and res -> 'modules_passed' ? p_module, false) or mr is null then 'MODULE_NOT_PASSED'
    when mr -> 'passed' is distinct from 'true'::jsonb or res -> 'passed' is distinct from 'true'::jsonb then 'CASES_DID_NOT_PASS'
    when p_build is null or q.reader_build is distinct from p_build or res ->> 'reader_build' is distinct from p_build or b ->> 'reader_build' is distinct from p_build
      then 'BOUND_TO_OTHER_BUILD: ' || coalesce(b ->> 'reader_build', q.reader_build, 'none')
    when p_confirmed_at is null or q.saved_at < p_confirmed_at then 'QUALIFIED_BEFORE_BUILD_CONFIRMATION'
    when b is null or v_src is null or b ->> 'provider_id' is distinct from p_provider::text or b ->> 'module' is distinct from p_module
      or q.job_id is null or b ->> 'job' is distinct from q.job_id::text or res ->> 'job' is distinct from q.job_id::text then 'CASE_BINDING_MISMATCH'
    when v_own is null or b ->> 'module_digest' is distinct from v_own or v_src_dig is distinct from v_own then 'DIGEST_NOT_THE_VERSIONS_OWN'
    when coalesce((mr ->> 'positives')::int, 0) < v_min_pos or coalesce((mr ->> 'must_be_empty')::int, 0) < v_min_neg
      then 'CASES_BELOW_MINIMUM: ' || coalesce(mr ->> 'positives', '0') || ' positive, ' || coalesce(mr ->> 'must_be_empty', '0') || ' must-be-empty; need '
           || v_min_pos || ' and ' || v_min_neg
    when (mr ->> 'matched')::int is distinct from (mr ->> 'cases')::int or (mr ->> 'cases')::int is distinct from cardinality(v_bound)
      or jsonb_typeof(mr -> 'results') is distinct from 'array'
      or exists (select 1 from jsonb_array_elements(mr -> 'results') x where x -> 'matched' is distinct from 'true'::jsonb) then 'CASE_NOT_MATCHED'
    when v_now is distinct from v_bound or v_pos_now is distinct from (mr ->> 'positives')::int or v_neg_now is distinct from (mr ->> 'must_be_empty')::int
      then 'CASE_SET_CHANGED'
  end;
  if v_why is null then
    -- QA-9: re-check every bound case now, with today's rules, against the job's stored results
    select jsonb_agg(z.vd order by z.vd ->> 'evidence_id') into v_bad
      from (select security.mapping_case_verdict_v1(p_provider, v_src, p_module, q.job_id, e::uuid) vd from unnest(v_bound) e) z
     where z.vd -> 'matched' is distinct from 'true'::jsonb;
    if v_bad is not null then
      v_why := 'CASE_RECHECK_FAILED: ' || (select string_agg(left(x ->> 'evidence_id', 8) || ' ' || coalesce(x ->> 'why', 'not matched'), '; ')
                                             from jsonb_array_elements(v_bad) x);
    end if;
  end if;
  return jsonb_build_object('applies', true, 'why', v_why,
    'figures', jsonb_build_object('module', p_module, 'baseline', 'cases', 'qualification', q.id, 'job', q.job_id, 'version_tested', v_src,
                                  'cases', mr -> 'cases', 'positives', mr -> 'positives', 'must_be_empty', mr -> 'must_be_empty', 'matched', mr -> 'matched',
                                  'min_positives', v_min_pos, 'min_must_be_empty', v_min_neg, 'module_digest', v_own,
                                  'bound_build', q.reader_build, 'bound_at', q.saved_at, 'intended_build', p_build, 'confirmed_at', p_confirmed_at,
                                  'recheck_failed', v_bad));
end $f$;
comment on function security.mapping_case_switch_v1(uuid, text, integer, text, timestamptz) is
  'CF-247 s2106: the switch-on check for a cases qualification of an exact mapping version and module: {applies, why, figures}; why is null when it may be switched on.';
revoke all on function security.mapping_case_switch_v1(uuid, text, integer, text, timestamptz) from public, anon, authenticated;

-- the switch-on uses the case results for a cases qualification of fees or intakes
create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2106 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.mapping_module_activate_service_v1(uuid,text,integer,text,text)'::regprocedure,
  array[
$oa$        v_off text[] := '{}'; v_figs jsonb; v_out jsonb;$oa$,
$ob$  if p_module in ('english','entry','scholarships') then$ob$,
$oc$  else
  q := coalesce(v.qualification, '{}'::jsonb);$oc$],
  array[
$na$        v_off text[] := '{}'; v_figs jsonb; v_out jsonb; r_case jsonb;  -- CF-247 s2106$na$,
$nb$  -- CF-247 s2106 (release 94 §1): a cases qualification of fees or intakes is switched on by its case results, never by agreement figures
  r_case := case when p_module in ('fees', 'intakes') then security.mapping_case_switch_v1(p_provider, p_module, p_version, v_build, v_conf.confirmed_at) end;
  if p_module in ('english','entry','scholarships') then$nb$,
$nc$  elsif coalesce((r_case ->> 'applies')::boolean, false) then
    v_figs := r_case -> 'figures' || jsonb_build_object('confirmation', v_conf.id);
    v_why := case
      when v.state not in ('qualified', 'active') then 'NOT_QUALIFIED: the version is ' || v.state
      when coalesce(v_build, '') !~ '^[0-9a-f]{12}$' then 'NO_INTENDED_BUILD'
      when v_conf.id is null then 'BUILD_NOT_CONFIRMED: ' || v_build
      when r_case ->> 'why' is not null then r_case ->> 'why'
      when exists (select 1 from pipeline.mapping_module_state m where m.provider_id = p_provider and m.module = p_module and m.active_version = p_version) then 'ALREADY_ACTIVE'
    end;
  else
  q := coalesce(v.qualification, '{}'::jsonb);$nc$]);

-- read-back
do $rb$
declare d text;
begin
  d := pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text,text)'::regprocedure);
  if strpos(d, 'security.mapping_case_switch_v1(p_provider, p_module, p_version, v_build, v_conf.confirmed_at)') = 0
     or strpos(d, 'elsif coalesce((r_case ->> ''applies'')::boolean, false) then') = 0 then
    raise exception 's2106 read-back: the switch-on does not read case results'; end if;
  d := pg_get_functiondef('security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure);
  if strpos(d, 'security.mapping_case_verdict_v1(p_provider, p_version, m, p_job, c.evidence_id)') = 0 or strpos(d, 'security.caller_is_direct_or_service_v1()') = 0 then
    raise exception 's2106 read-back: the case qualifier does not call the shared verdict'; end if;
  d := pg_get_functiondef('security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)'::regprocedure);
  if strpos(d, 'array[''quote_on_page'', ''aud_value'', ''international_view'']') = 0 or strpos(d, 'v_false := array[''domestic_view'', ''year_disclaimer''];') = 0 then
    raise exception 's2106 read-back: the fee audience and disclaimer keys are not required'; end if;
  if (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key in ('mapping.case_min_positives', 'mapping.case_min_must_be_empty')) <> 2 then
    raise exception 's2106 read-back: the two settings are missing'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2106 read-back: build drift is not empty'; end if;
end $rb$;
