-- CF-247 s2110 AdmitNow-Field-AcademicEntry and AdmitNow-Field-English: case sets, case qualification and switch-on for the english and entry modules
-- (COORD-S1 release 94 §4(a); S3-FieldConfig-EN EN-1, S3-FieldConfig-AE AE-2).
--   * Gap: first-write English and academic entry readers have no case route. security.mapping_qualify_case_set_v1 and the case qualifier accept
--     fees and intakes only (EN-1), the qualifier judges only fields_v1 jobs, and the english/entry switch-on reads only the retained-receipt
--     comparison (pipeline.module_comparison_results). A university with no admitted English or entry rows can never qualify a reader.
--   * Fix, the same case route as fees and intakes (positives, must-be-empty cases, evidence that is an item of the bound job, every required
--     proof key), module names english and entry:
--       - security.mapping_qualify_case_set_v1 accepts english ({overall, minimum_band[, components]}, minimum at most the overall) and entry
--         ({rows[, absent][, row_count]}). Their cases are kept in the new pipeline.mapping_qualify_field_cases, because the module check of
--         pipeline.mapping_qualify_cases cannot be widened by an applied migration. pipeline.mapping_qualify_cases_all_v1 reads both. The caller
--         test becomes security.caller_is_direct_or_service_v1() (s2101).
--       - security.mapping_case_verdict_v1: an English positive matches the container's English proof row (portable; overall, minimum band and
--         any stated components equal) with the checks D74 reads (security.d74_english_proofs_from_candidates_v1): international_view,
--         source_allowed, quote_len, quote_on_page, band_range, overall_proved and minimum_proved JSON true; domestic_view, block_incomplete,
--         excluded and bands_differ JSON false; reporting_year or year_not_required JSON true. An English must-be-empty case has no English proof
--         row and no IELTS read. An entry positive needs a finished, proven entry table read; every read row complete (country, qualification,
--         grade), its grade and qualification printed in its own signed quote, and a course name only when it is the exact title of exactly one
--         active course (GOLD2); each expected row met by its own read row (s2091); no read row containing a row the case lists as absent; the
--         row count when stated. An entry must-be-empty case reads no rows. No page text is searched in the database (design rule 3).
--       - security.uni_adapter_mapping_qualify_cases_v1 judges the case modules whose reader route in pipeline.module_registry is the job's
--         route (fees, intakes and english on fields_v1, entry on entry_tables_v1) and lists the others as skipped. The job, manifest digest,
--         build and successor rules are unchanged.
--       - security.case_evidence_in_scope_v1: for entry, the university's registered entry source (pipeline.entry_matrix_sources, its exact
--         stored copy, status read) is in scope without a course binding. Inactive and unread registrations stay out (AE-4).
--       - security.mapping_case_switch_v1 reads the case set from both tables; security.mapping_module_activate_service_v1 sends english and entry
--         with a cases qualification through the same case branch as fees and intakes (release 94 §1). English and entry with no cases
--         qualification keep the comparison branch unchanged.
-- No case, mapping, qualification, activation or catalogue row is changed by this migration. One table and one view are added. G3 untouched.
-- Nothing dropped or deleted. No catalogue value in code. No job, schedule, setting or spend.
-- Replaces: the fees-and-intakes-only case route (case set, verdict, qualifier route test, switch-on branch) for english and entry
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2110-entry-english-case-route-contract.spec.mjs; rolled-back database test supabase/tests/s2110_entry_english_case_route.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

-- the definitions this migration replaces are the ones read on 21 Dec 2026
do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.case_evidence_in_scope_v1(uuid,text,uuid)'::regprocedure, 'fd02c3547992c98041bbfd3db93848c8'),
      ('security.mapping_case_switch_v1(uuid,text,integer,text,timestamptz)'::regprocedure, '42eaf76d14d11c9f6d639f88f59f635a'),
      ('security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)'::regprocedure, 'f7d52c99ce818296b6f21b6a638e0c9e'),
      ('security.mapping_qualify_case_set_v1(uuid,integer,text,uuid,jsonb,boolean,text)'::regprocedure, '9bbcea22700261a09e543f0b44c82951'),
      ('security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure, 'e75960c16f5a84523757e6edad549d33'),
      ('security.mapping_module_activate_service_v1(uuid,text,integer,text,text)'::regprocedure, '22979b9a546baac61bfc46ba2c893d60')) t(sig, m) loop
    if md5(replace(pg_get_functiondef(r.sig), chr(13), '')) <> r.m then
      raise exception 's2110 pre-check: % changed since it was read (definition md5 %)', r.sig, md5(replace(pg_get_functiondef(r.sig), chr(13), ''));
    end if;
  end loop;
end $pre$;

-- english and entry cases, beside the fees and intakes cases (same columns, same keys, same one-value-or-empty rule)
create table if not exists pipeline.mapping_qualify_field_cases (
  provider_id uuid not null,
  version integer not null,
  module text not null check (module in ('english', 'entry')),
  evidence_id uuid not null,
  expected jsonb,
  must_be_empty boolean not null default false,
  reason text,
  submitted_by text,
  submitted_at timestamptz not null default now(),
  mapping_module_sha256 text,
  primary key (provider_id, version, module, evidence_id),
  check ((must_be_empty and expected is null) or (not must_be_empty and expected is not null))
);
comment on table pipeline.mapping_qualify_field_cases is 'CF-247 s2110 (release 94 §4(a)): the english and entry test cases of a mapping version (positives with an expected value, must-be-empty cases with none), set by security.mapping_qualify_case_set_v1 and judged by security.mapping_case_verdict_v1. Fees and intakes cases stay in pipeline.mapping_qualify_cases.';
alter table pipeline.mapping_qualify_field_cases enable row level security;
revoke all on table pipeline.mapping_qualify_field_cases from public, anon, authenticated;

create or replace view pipeline.mapping_qualify_cases_all_v1 with (security_invoker = true) as
  select c.provider_id, c.version, c.module, c.evidence_id, c.expected, c.must_be_empty, c.reason, c.submitted_by, c.submitted_at, c.mapping_module_sha256
    from pipeline.mapping_qualify_cases c
  union all
  select f.provider_id, f.version, f.module, f.evidence_id, f.expected, f.must_be_empty, f.reason, f.submitted_by, f.submitted_at, f.mapping_module_sha256
    from pipeline.mapping_qualify_field_cases f;
comment on view pipeline.mapping_qualify_cases_all_v1 is 'CF-247 s2110: every mapping test case (fees and intakes from pipeline.mapping_qualify_cases, english and entry from pipeline.mapping_qualify_field_cases), as the case verdict, the case qualifier and the switch-on read them.';
revoke all on table pipeline.mapping_qualify_cases_all_v1 from public, anon, authenticated;

-- the case scope: a registered entry source is the entry read path's page
CREATE OR REPLACE FUNCTION security.case_evidence_in_scope_v1(p_provider uuid, p_field text, p_evidence uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2104 (release 93 §1): a qualification case's evidence is in scope when it is a page the read path uses for one course of this
-- university and this field: the university's own page, bound to one of its courses, or tied to exactly one of its active courses by the stored
-- copy's identity (GOLD2 order) or, with no identity, by its address. Another field's companion page alone is not this field's page.
-- CF-247 s2106 (QA-9): a binding counts only for an active course; the stored copy's identity must agree with it, and with no identity the page
-- must be bound to exactly one active course.
-- CF-247 s2110 (release 94 §4(a)): for entry, the university's registered entry source (its exact stored copy, read) is in scope unbound.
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
  if p_field = 'entry' and exists (select 1 from pipeline.entry_matrix_sources s where s.provider_id = p_provider and s.evidence_id = p_evidence and s.status = 'read') then
    return true;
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
end $function$
;

CREATE OR REPLACE FUNCTION security.mapping_case_switch_v1(p_provider uuid, p_module text, p_version integer, p_build text, p_confirmed_at timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2106 (release 94 §1): {applies, why, figures}. Applies when the newest module qualification row of this exact version and module is a
-- cases row. why is null only when that row passed on the intended confirmed build, after its confirmation, bound to its own job and to the
-- version's own module digest, with every case matched, the case set unchanged, the settings' minimum positives and must-be-empty cases met,
-- and every bound case still matching today's case rules against the job's stored results.
-- CF-247 s2110 (release 94 §4(a)): the same for english and entry; the case set is read from fees, intakes, english and entry cases alike.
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
  v_now := array(select c.evidence_id::text from pipeline.mapping_qualify_cases_all_v1 c
                  where c.provider_id = p_provider and c.version = v_src and c.module = p_module order by 1);
  select count(*) filter (where not c.must_be_empty), count(*) filter (where c.must_be_empty) into v_pos_now, v_neg_now
    from pipeline.mapping_qualify_cases_all_v1 c where c.provider_id = p_provider and c.version = v_src and c.module = p_module;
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
end $function$
;

CREATE OR REPLACE FUNCTION security.mapping_case_verdict_v1(p_provider uuid, p_version integer, p_module text, p_job uuid, p_evidence uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2106 (release 94 §1, QA-9): the verdict of one case of a mapping version against a finished job's stored results. The checks are the
-- case qualifier's (s2090, s2091, s2097, s2104), with fee positives also requiring international_view true and domestic_view and year_disclaimer
-- false as JSON booleans.
-- CF-247 s2110 (release 94 §4(a)): english and entry cases. An English positive matches the container's English proof row (overall, minimum band,
-- optional components) with its checks as D74 reads them; an entry positive matches its expected rows one to one in a proven entry table read,
-- every read row complete, printed in its own signed quote and naming at most one exact active course title; no row the case lists as absent.
declare v pipeline.uni_adapter_mapping_versions%rowtype; c pipeline.mapping_qualify_cases%rowtype; v_rows jsonb; m text := p_module; o jsonb; pr jsonb; ok boolean := false; why text;
        v_dig text; v_need_period boolean; v_need_year boolean; v_first_year boolean; v_true text[]; v_false text[];
        -- fixed: the proof's check polarity, as d74-proof.ts writes it (true means the check holds, except these, where true means a failure)
        v_bad_when_true text[] := array['domestic_view', 'excluded', 'bands_differ', 'block_incomplete', 'year_disclaimer'];
        -- fixed: the English proof keys, as d74-proof.ts writes them and security.d74_english_proofs_from_candidates_v1 reads them (s2110)
        v_en_true text[] := array['international_view', 'source_allowed', 'quote_len', 'quote_on_page', 'band_range', 'overall_proved', 'minimum_proved'];
        v_en_false text[] := array['domestic_view', 'block_incomplete', 'excluded', 'bands_differ'];
begin
  select * into v from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.version = p_version;
  select * into c from pipeline.mapping_qualify_cases_all_v1 x where x.provider_id = p_provider and x.version = p_version and x.module = p_module and x.evidence_id = p_evidence;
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
    elsif m = 'english' then  -- s2110: the English proof row of the job's result for this evidence
      if c.must_be_empty then
        ok := pr is null and jsonb_typeof(o -> 'ielts') is distinct from 'object';
        why := case when not ok then 'an English requirement was read where none is expected' end;
      elsif pr is null then why := 'no English proof row';
      elsif pr -> 'portable' is distinct from 'true'::jsonb then why := 'the English proof is not portable';
      elsif jsonb_typeof(pr -> 'overall') is distinct from 'number' or (pr ->> 'overall')::numeric is distinct from (c.expected ->> 'overall')::numeric then
        why := 'overall differs';
      elsif jsonb_typeof(pr -> 'minimum_band') is distinct from 'number' or (pr ->> 'minimum_band')::numeric is distinct from (c.expected ->> 'minimum_band')::numeric then
        why := 'minimum band differs';
      elsif c.expected ? 'components' and not coalesce(jsonb_typeof(pr -> 'components') = 'object' and (pr -> 'components') @> (c.expected -> 'components'), false) then
        why := 'components differ';
      elsif jsonb_typeof(pr -> 'checks') is distinct from 'object' or pr -> 'checks' = '{}'::jsonb then why := 'empty proof checks (no vacuous pass)';
      elsif exists (select 1 from unnest(v_en_true) k where (pr -> 'checks' -> k) is distinct from 'true'::jsonb) then
        why := 'a required proof check is missing, null or not true: '
               || (select string_agg(k, ', ' order by k) from unnest(v_en_true) k where (pr -> 'checks' -> k) is distinct from 'true'::jsonb);
      elsif exists (select 1 from unnest(v_en_false) k where (pr -> 'checks' -> k) is distinct from 'false'::jsonb) then
        why := 'a required proof check is missing, null or not false: '
               || (select string_agg(k, ', ' order by k) from unnest(v_en_false) k where (pr -> 'checks' -> k) is distinct from 'false'::jsonb);
      elsif (pr -> 'checks' -> 'reporting_year') is distinct from 'true'::jsonb and (pr -> 'checks' -> 'year_not_required') is distinct from 'true'::jsonb then
        why := 'the reporting year is not proved and not exempt';
      else ok := true; end if;
    elsif m = 'entry' then  -- s2110: the proven entry table read of the job's result for this evidence
      v_rows := coalesce(case when jsonb_typeof(o #> '{result,rows}') = 'array' then o #> '{result,rows}' end, '[]'::jsonb)
                || coalesce(case when jsonb_typeof(o #> '{result,qualification_rows}') = 'array' then o #> '{result,qualification_rows}' end, '[]'::jsonb);
      if o -> 'ok' is distinct from 'true'::jsonb then why := 'the entry read did not finish';
      elsif c.must_be_empty then
        ok := jsonb_array_length(v_rows) = 0; why := case when not ok then 'entry rows were read where none are expected' end;
      elsif o -> 'proven' is distinct from 'true'::jsonb then why := 'the entry table is not proven: ' || coalesce(o ->> 'reason', 'no reason given');
      elsif c.expected ? 'row_count' and jsonb_array_length(v_rows) <> (c.expected ->> 'row_count')::int then
        why := 'row count differs (read ' || jsonb_array_length(v_rows) || ', expected ' || (c.expected ->> 'row_count') || ')';
      elsif exists (select 1 from jsonb_array_elements(v_rows) x
                     where nullif(btrim(x ->> 'country_code'), '') is null or nullif(btrim(x ->> 'qualification_name'), '') is null
                        or nullif(btrim(x ->> 'min_grade'), '') is null) then
        why := 'a read row is incomplete (country, qualification or grade)';
      elsif exists (select 1 from jsonb_array_elements(v_rows) x
                     where not security.gdam_printed_v1(x ->> 'quote', x ->> 'min_grade') or not security.gdam_printed_v1(x ->> 'quote', x ->> 'qualification_name')) then
        why := 'a read row''s grade or qualification is not in its own quote';
      elsif exists (select 1 from jsonb_array_elements(v_rows) x where nullif(btrim(x ->> 'course_name'), '') is not null
                      and (select count(*) from catalogue.courses co where co.provider_id = p_provider and co.lifecycle_status = 'active'
                            and lower(btrim(co.canonical_title)) = lower(btrim(x ->> 'course_name'))) <> 1) then  -- GOLD2: exact unique title
        why := 'a read row names a course that is not the exact title of one active course';
      elsif not security.jsonb_rows_contain_match_v1(c.expected -> 'rows', v_rows) then  -- s2091: one read row for each expected row
        why := 'an expected row is not read';
      elsif exists (select 1 from jsonb_array_elements(case when jsonb_typeof(c.expected -> 'absent') = 'array' then c.expected -> 'absent' else '[]'::jsonb end) a
                     cross join lateral jsonb_array_elements(v_rows) x where x @> a) then
        why := 'a row was read that the case says must be absent';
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
end $function$
;

CREATE OR REPLACE FUNCTION security.mapping_qualify_case_set_v1(p_provider uuid, p_version integer, p_module text, p_evidence uuid, p_expected jsonb, p_must_be_empty boolean, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2090: records one test case for the cases baseline (insert or replace). Expected values are typed: fees an object with amount,
-- intakes an array of row objects; a negative has no expected value.
-- CF-247 s2110 (release 94 §4(a)): english and entry cases too, kept in pipeline.mapping_qualify_field_cases (the fees and intakes table's module
-- check cannot be widened by an applied migration). English expects {overall, minimum_band[, components]}; entry {rows[, absent][, row_count]}.
-- The caller test is security.caller_is_direct_or_service_v1() (s2101), never current_user.
begin
  if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if not exists (select 1 from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.version = p_version) then
    raise exception 'INVALID_INPUT: unknown mapping version' using errcode = '22023'; end if;
  if coalesce(p_module, '') not in ('fees', 'intakes', 'english', 'entry') then
    raise exception 'INVALID_INPUT: the module is fees, intakes, english or entry' using errcode = '22023'; end if;
  if not exists (select 1 from pipeline.evidence_artifacts e where e.id = p_evidence) then raise exception 'INVALID_INPUT: unknown evidence' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 10 then raise exception 'INVALID_INPUT: give a reason of at least 10 characters' using errcode = '22023'; end if;
  if coalesce(p_must_be_empty, false) then
    if p_expected is not null then raise exception 'INVALID_INPUT: a must-be-empty case has no expected value' using errcode = '22023'; end if;
  elsif p_module = 'fees' and not (jsonb_typeof(p_expected) = 'object' and jsonb_typeof(p_expected -> 'amount') = 'number') then
    raise exception 'INVALID_INPUT: a fee case expects an object with a numeric amount' using errcode = '22023';
  elsif p_module = 'intakes' and not (jsonb_typeof(p_expected) = 'array' and jsonb_array_length(p_expected) > 0
                                      and not exists (select 1 from jsonb_array_elements(p_expected) x where jsonb_typeof(x) <> 'object' or x = '{}'::jsonb)) then
    raise exception 'INVALID_INPUT: an intake case expects an array of row objects' using errcode = '22023';
  elsif p_module = 'english' and not coalesce(jsonb_typeof(p_expected) = 'object' and jsonb_typeof(p_expected -> 'overall') = 'number'
                                      and jsonb_typeof(p_expected -> 'minimum_band') = 'number'
                                      and (p_expected ->> 'minimum_band')::numeric <= (p_expected ->> 'overall')::numeric
                                      and (not p_expected ? 'components' or (jsonb_typeof(p_expected -> 'components') = 'object' and p_expected -> 'components' <> '{}'::jsonb))
                                      and not exists (select 1 from jsonb_object_keys(p_expected) k where k not in ('overall', 'minimum_band', 'components')), false) then
    raise exception 'INVALID_INPUT: an English case expects an object with numeric overall and minimum_band (at most the overall) and optional components' using errcode = '22023';
  elsif p_module = 'entry' and not coalesce(jsonb_typeof(p_expected) = 'object' and jsonb_typeof(p_expected -> 'rows') = 'array' and jsonb_array_length(p_expected -> 'rows') > 0
                                    and not exists (select 1 from jsonb_array_elements(p_expected -> 'rows') x where jsonb_typeof(x) <> 'object' or x = '{}'::jsonb)
                                    and (not p_expected ? 'absent' or (jsonb_typeof(p_expected -> 'absent') = 'array'
                                         and not exists (select 1 from jsonb_array_elements(p_expected -> 'absent') x where jsonb_typeof(x) <> 'object' or x = '{}'::jsonb)))
                                    and (not p_expected ? 'row_count' or (jsonb_typeof(p_expected -> 'row_count') = 'number' and (p_expected ->> 'row_count') ~ '^[0-9]+$'
                                         and (p_expected ->> 'row_count')::int >= jsonb_array_length(p_expected -> 'rows')))
                                    and not exists (select 1 from jsonb_object_keys(p_expected) k where k not in ('rows', 'absent', 'row_count')), false) then
    raise exception 'INVALID_INPUT: an entry case expects an object with a non-empty rows array of row objects, optional absent row objects and an optional row_count' using errcode = '22023';
  end if;
  -- CF-247 s2097: the case is bound to the module digest of the version it is set for
  if p_module in ('english', 'entry') then  -- s2110
    insert into pipeline.mapping_qualify_field_cases (provider_id, version, module, evidence_id, expected, must_be_empty, reason, submitted_by, mapping_module_sha256)
    values (p_provider, p_version, p_module, p_evidence, case when coalesce(p_must_be_empty, false) then null else p_expected end, coalesce(p_must_be_empty, false),
            btrim(p_reason), coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user),
            security.mapping_module_digest_v1(p_provider, p_version, p_module))
    on conflict (provider_id, version, module, evidence_id) do update
       set expected = excluded.expected, must_be_empty = excluded.must_be_empty, reason = excluded.reason, submitted_by = excluded.submitted_by, submitted_at = now(),
           mapping_module_sha256 = excluded.mapping_module_sha256;
  else
  insert into pipeline.mapping_qualify_cases (provider_id, version, module, evidence_id, expected, must_be_empty, reason, submitted_by, mapping_module_sha256)
  values (p_provider, p_version, p_module, p_evidence, case when coalesce(p_must_be_empty, false) then null else p_expected end, coalesce(p_must_be_empty, false),
          btrim(p_reason), coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user),
          security.mapping_module_digest_v1(p_provider, p_version, p_module))
  on conflict (provider_id, version, module, evidence_id) do update
     set expected = excluded.expected, must_be_empty = excluded.must_be_empty, reason = excluded.reason, submitted_by = excluded.submitted_by, submitted_at = now(),
         mapping_module_sha256 = excluded.mapping_module_sha256;
  end if;
  return jsonb_build_object('ok', true, 'provider_id', p_provider, 'version', p_version, 'module', p_module, 'evidence_id', p_evidence,
                            'cases', (select count(*) from pipeline.mapping_qualify_cases_all_v1 c where c.provider_id = p_provider and c.version = p_version and c.module = p_module));
end $function$
;

CREATE OR REPLACE FUNCTION security.uni_adapter_mapping_qualify_cases_v1(p_provider uuid, p_version integer, p_job uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2090: the cases baseline. Per module with cases: every case must match the job's typed output for its evidence and the job's
-- container proof checks for that field must pass (the proof was built with the rules of the mapping the job ran, s2090 part 1).
-- CF-247 s2097 (release 89 item 3): bound to the exact provider, module, mapping version, module digest, evidence, reader build and finished job.
-- CF-247 s2106 (release 94 §1, QA-9): each case's verdict is security.mapping_case_verdict_v1, the check the switch-on repeats.
-- CF-247 s2110 (release 94 §4(a)): english and entry cases too. A job judges the case modules whose reader route (pipeline.module_registry) is the
-- job's route: fees, intakes and english on fields_v1, entry on entry_tables_v1. Case modules on another route are listed as skipped.
declare v pipeline.uni_adapter_mapping_versions%rowtype; j pipeline.reader_jobs%rowtype; m text; c record; vd jsonb;
        v_mods jsonb := '{}'::jsonb; v_passed text[] := '{}'; v_res jsonb; v_rows jsonb; v_save jsonb; r jsonb;
        v_build text; v_manifest_sha text; v_dig text; v_pos int; v_neg int; v_target int; v_on_route text[]; v_skipped text[];
begin
  if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) < 5 then  -- CF-247 s2104 (release 93 §3)
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  select * into v from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.version = p_version;
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if v.provider_id is null or j.id is null then raise exception 'INVALID_INPUT: unknown mapping version or job' using errcode = '22023'; end if;
  if j.state <> 'done' then raise exception 'INVALID_INPUT: the job must be a finished job' using errcode = '22023'; end if;
  -- s2110: the case modules this job's route reads, by the module registry's reader route; the rest are skipped
  v_on_route := array(select distinct c2.module from pipeline.mapping_qualify_cases_all_v1 c2
                       where c2.provider_id = p_provider and c2.version = p_version
                         and replace((select r2.reader_route from pipeline.module_registry r2 where r2.module = c2.module), '-', '_') is not distinct from j.route
                       order by 1);
  v_skipped := array(select distinct c2.module from pipeline.mapping_qualify_cases_all_v1 c2
                      where c2.provider_id = p_provider and c2.version = p_version and not (c2.module = any (v_on_route)) order by 1);
  if cardinality(v_on_route) = 0 then
    raise exception 'INVALID_INPUT: the job''s route % reads none of the case modules of mapping version %', j.route, p_version using errcode = '22023';
  end if;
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
  for m in select x from unnest(v_on_route) x order by 1 loop
    v_rows := '[]'::jsonb; v_pos := 0; v_neg := 0;
    v_dig := security.mapping_module_digest_v1(p_provider, p_version, m);
    for c in select * from pipeline.mapping_qualify_cases_all_v1 c2 where c2.provider_id = p_provider and c2.version = p_version and c2.module = m order by c2.evidence_id loop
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
                          'passed', cardinality(v_passed) > 0, 'modules_passed', to_jsonb(v_passed), 'reader_build', j.reader_build,
                          'route', j.route, 'modules_skipped', to_jsonb(v_skipped));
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
end $function$
;

-- the switch-on sends english and entry with a cases qualification through the case branch
create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2110 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.mapping_module_activate_service_v1(uuid,text,integer,text,text)'::regprocedure,
  array[
$oa$  r_case := case when p_module in ('fees', 'intakes') then security.mapping_case_switch_v1(p_provider, p_module, p_version, v_build, v_conf.confirmed_at) end;
  if p_module in ('english','entry','scholarships') then$oa$],
  array[
$na$  r_case := case when p_module in ('fees', 'intakes', 'english', 'entry') then security.mapping_case_switch_v1(p_provider, p_module, p_version, v_build, v_conf.confirmed_at) end;
  -- CF-247 s2110 (release 94 §4(a)): english and entry with a cases qualification take the case branch, like fees and intakes
  if p_module in ('english','entry','scholarships') and not coalesce((r_case ->> 'applies')::boolean, false) then$na$]);

-- read-back
do $rb$
declare d text;
begin
  d := pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text,text)'::regprocedure);
  if strpos(d, 'r_case := case when p_module in (''fees'', ''intakes'', ''english'', ''entry'') then') = 0
     or strpos(d, 'if p_module in (''english'',''entry'',''scholarships'') and not coalesce((r_case ->> ''applies'')::boolean, false) then') = 0 then
    raise exception 's2110 read-back: the switch-on does not send english and entry cases to the case branch'; end if;
  d := pg_get_functiondef('security.mapping_case_verdict_v1(uuid,integer,text,uuid,uuid)'::regprocedure);
  if strpos(d, 'elsif m = ''english'' then') = 0 or strpos(d, 'elsif m = ''entry'' then') = 0 or strpos(d, 'pipeline.mapping_qualify_cases_all_v1') = 0 then
    raise exception 's2110 read-back: the case verdict does not judge english and entry'; end if;
  d := pg_get_functiondef('security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure);
  if strpos(d, 'v_on_route') = 0 or strpos(d, '''finished fields_v1 job''') > 0 then
    raise exception 's2110 read-back: the case qualifier does not judge by route'; end if;
  d := pg_get_functiondef('security.mapping_qualify_case_set_v1(uuid,integer,text,uuid,jsonb,boolean,text)'::regprocedure);
  if strpos(d, 'pipeline.mapping_qualify_field_cases') = 0 or strpos(d, 'security.caller_is_direct_or_service_v1()') = 0 then
    raise exception 's2110 read-back: the case set does not keep english and entry cases'; end if;
  d := pg_get_functiondef('security.case_evidence_in_scope_v1(uuid,text,uuid)'::regprocedure);
  if strpos(d, 'pipeline.entry_matrix_sources') = 0 then raise exception 's2110 read-back: the case scope does not know registered entry sources'; end if;
  if (select count(*) from pipeline.mapping_qualify_cases_all_v1) <> (select count(*) from pipeline.mapping_qualify_cases) then
    raise exception 's2110 read-back: the case view does not hold exactly the existing cases'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2110 read-back: build drift is not empty'; end if;
end $rb$;
