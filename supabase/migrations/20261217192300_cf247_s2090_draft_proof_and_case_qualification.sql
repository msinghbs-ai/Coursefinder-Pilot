-- CF-247 s2090 a draft reader can be proved and qualified (COORD-S1 release 85, P0, 20 Dec 2026; Engine-ReaderGateMaintenance, D74 check
-- machinery, generic, no university values). S3-FieldConfig FC-1, Melbourne and UTS; confirmed by COORD-S1.
--   1. Draft-aware proof. A container test of a draft mapping (svc_ondemand_submit_v1 with p_mapping) extracted with the draft but built the
--      proof snapshot from the active rules, so a draft's new rules never reached the proof checks. New security.d74_proof_snapshot_v2(provider,
--      year, year_context, mapping) is the same snapshot, built from security.d74_proof_snapshot_v1's own text with each provider rule read
--      through security.reader_rule_in_mapping_v1 (provider row, then the given mapping's rules block, then country, then global) and the
--      given mapping's calendar; with no mapping it is v1. svc_ondemand_submit_v1 uses it only when the caller passes a mapping; the active
--      pipeline (no p_mapping) still calls v1 unchanged.
--   2. Qualification of new values. New baseline 'cases' for security.uni_adapter_mapping_qualify_v2: the expected values are submitted
--      test cases (pipeline.mapping_qualify_cases, set with security.mapping_qualify_case_set_v1): evidence id, expected typed value, or a
--      must-be-empty negative, per module (fees, intakes). A module passes only if it has cases, every case matches the job's typed output
--      and every proof check of the job's container proof passes for it. Logged in the result and, as for the other baselines, saved on the
--      draft as qualified (modules_passed) or kept per module for a qualified or active version.
-- Build identity: this release declares its own security.d74_* body (d74_proof_snapshot_v2); key kept. G3 untouched. Nothing dropped. Spend: none.
-- Replaces: the proof snapshot built from the active rules for a draft test; qualification limited to pages with admitted values
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2090-draft-proof-case-qualification-contract.spec.mjs; rolled-back database test supabase/tests/s2090_draft_proof_cases.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

-- 1. d74_proof_snapshot_v2, generated from v1's own text so the two never part
do $snap$
declare v_def text := replace(pg_get_functiondef('security.d74_proof_snapshot_v1(uuid,integer,jsonb)'::regprocedure), chr(13), ''); v_n int;
begin
  if md5(v_def) <> '59bbe60243fc515c66aa561799fb37b2' then raise exception 's2090 pre-check: d74_proof_snapshot_v1 changed (md5 %)', md5(v_def); end if;
  v_n := (length(v_def) - length(replace(v_def, 'security.reader_rule_v1(p_provider, ', ''))) / length('security.reader_rule_v1(p_provider, ');
  if v_n < 20 then raise exception 's2090 pre-check: expected the provider rule reads in d74_proof_snapshot_v1 (found %)', v_n; end if;
  v_def := replace(v_def, 'CREATE OR REPLACE FUNCTION security.d74_proof_snapshot_v1(p_provider uuid, p_year integer, p_year_context jsonb DEFAULT NULL::jsonb)',
                          'CREATE OR REPLACE FUNCTION security.d74_proof_snapshot_v2(p_provider uuid, p_year integer, p_year_context jsonb, p_mapping jsonb)');
  if strpos(v_def, 'security.d74_proof_snapshot_v2(') = 0 then raise exception 's2090 pre-check: the v1 signature line was not found'; end if;
  v_def := replace(v_def, 'security.reader_rule_v1(p_provider, ', 'security.reader_rule_in_mapping_v1(p_provider, p_mapping, ');
  if (length(v_def) - length(replace(v_def, $c$security.d74_active_mapping_v1(p_provider, 'intakes') -> 'calendar'$c$, ''))) / length($c$security.d74_active_mapping_v1(p_provider, 'intakes') -> 'calendar'$c$) <> 1 then
    raise exception 's2090 pre-check: the calendar read is not found exactly once'; end if;
  v_def := replace(v_def, $c$security.d74_active_mapping_v1(p_provider, 'intakes') -> 'calendar'$c$,
                          $c$coalesce(p_mapping -> 'calendar', security.d74_active_mapping_v1(p_provider, 'intakes') -> 'calendar')$c$);
  v_def := replace(v_def, '-- PR J: the rules the container''s page checks read',
                          '-- CF-247 s2090: d74_proof_snapshot_v1 with the given mapping''s rules in place of the active one (null: v1). PR J: the rules the container''s page checks read');
  execute v_def;
end $snap$;
comment on function security.d74_proof_snapshot_v2(uuid, integer, jsonb, jsonb) is
  'CF-247 s2090: the D74 proof snapshot with the given mapping''s rules (provider row, mapping rules block, country, global) and calendar; with no mapping it equals d74_proof_snapshot_v1. Used for draft container tests.';
revoke all on function security.d74_proof_snapshot_v2(uuid, integer, jsonb, jsonb) from public, anon, authenticated;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2090 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2090 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- the draft test uses its own mapping's rules for the proof; the active pipeline (no p_mapping) is unchanged
select pg_temp.cf_edit_def('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure, 'fffcaf7533d245e35985b744a5f3a23d',
  array[$oa$                  select x.pid, security.d74_proof_snapshot_v1(x.pid, v_year, coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping')->'year_context') snap$oa$],
  array[$na$                  -- CF-247 s2090 (COORD-S1 release 85): a draft test (p_mapping given) is proved with the rules of the mapping it ran
                  select x.pid, case when p_mapping is null
                                     then security.d74_proof_snapshot_v1(x.pid, v_year, coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping')->'year_context')
                                     else security.d74_proof_snapshot_v2(x.pid, v_year, coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping')->'year_context',
                                                                         coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping')) end snap$na$]);

-- 2. submitted test cases and the 'cases' baseline
create table if not exists pipeline.mapping_qualify_cases (
  provider_id uuid not null,
  version integer not null,
  module text not null check (module in ('fees', 'intakes')),
  evidence_id uuid not null,
  expected jsonb,
  must_be_empty boolean not null default false,
  reason text not null,
  submitted_by text,
  submitted_at timestamptz not null default now(),
  primary key (provider_id, version, module, evidence_id),
  check ((must_be_empty and expected is null) or (not must_be_empty and expected is not null)));
comment on table pipeline.mapping_qualify_cases is 'CF-247 s2090: test cases a mapping version is qualified against with the cases baseline: per module, an evidence id with its expected typed value (fees: amount and optionally period and year; intakes: the rows, each matched on the keys given) or a must-be-empty negative.';
alter table pipeline.mapping_qualify_cases enable row level security;
revoke all on pipeline.mapping_qualify_cases from public, anon, authenticated;

create or replace function security.mapping_qualify_case_set_v1(p_provider uuid, p_version integer, p_module text, p_evidence uuid,
                                                               p_expected jsonb, p_must_be_empty boolean, p_reason text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2090: records one test case for the cases baseline (insert or replace). Expected values are typed: fees an object with amount,
-- intakes an array of row objects; a negative has no expected value.
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if not exists (select 1 from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.version = p_version) then
    raise exception 'INVALID_INPUT: unknown mapping version' using errcode = '22023'; end if;
  if coalesce(p_module, '') not in ('fees', 'intakes') then raise exception 'INVALID_INPUT: the module is fees or intakes' using errcode = '22023'; end if;
  if not exists (select 1 from pipeline.evidence_artifacts e where e.id = p_evidence) then raise exception 'INVALID_INPUT: unknown evidence' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 10 then raise exception 'INVALID_INPUT: give a reason of at least 10 characters' using errcode = '22023'; end if;
  if coalesce(p_must_be_empty, false) then
    if p_expected is not null then raise exception 'INVALID_INPUT: a must-be-empty case has no expected value' using errcode = '22023'; end if;
  elsif p_module = 'fees' and not (jsonb_typeof(p_expected) = 'object' and jsonb_typeof(p_expected -> 'amount') = 'number') then
    raise exception 'INVALID_INPUT: a fee case expects an object with a numeric amount' using errcode = '22023';
  elsif p_module = 'intakes' and not (jsonb_typeof(p_expected) = 'array' and jsonb_array_length(p_expected) > 0
                                      and not exists (select 1 from jsonb_array_elements(p_expected) x where jsonb_typeof(x) <> 'object' or x = '{}'::jsonb)) then
    raise exception 'INVALID_INPUT: an intake case expects an array of row objects' using errcode = '22023';
  end if;
  insert into pipeline.mapping_qualify_cases (provider_id, version, module, evidence_id, expected, must_be_empty, reason, submitted_by)
  values (p_provider, p_version, p_module, p_evidence, case when coalesce(p_must_be_empty, false) then null else p_expected end, coalesce(p_must_be_empty, false),
          btrim(p_reason), coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user))
  on conflict (provider_id, version, module, evidence_id) do update
     set expected = excluded.expected, must_be_empty = excluded.must_be_empty, reason = excluded.reason, submitted_by = excluded.submitted_by, submitted_at = now();
  return jsonb_build_object('ok', true, 'provider_id', p_provider, 'version', p_version, 'module', p_module, 'evidence_id', p_evidence,
                            'cases', (select count(*) from pipeline.mapping_qualify_cases c where c.provider_id = p_provider and c.version = p_version and c.module = p_module));
end $f$;
revoke all on function security.mapping_qualify_case_set_v1(uuid, integer, text, uuid, jsonb, boolean, text) from public, anon, authenticated;

create or replace function security.uni_adapter_mapping_qualify_cases_v1(p_provider uuid, p_version integer, p_job uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2090: the cases baseline. Per module with cases: every case must match the job's typed output for its evidence and the job's
-- container proof checks for that field must pass (the proof was built with the rules of the mapping the job ran, s2090 part 1).
declare v pipeline.uni_adapter_mapping_versions%rowtype; j pipeline.reader_jobs%rowtype; m text; c record; o jsonb; pr jsonb; ok boolean; why text;
        v_mods jsonb := '{}'::jsonb; v_passed text[] := '{}'; v_res jsonb; v_rows jsonb; v_save jsonb; r jsonb;
        -- fixed: the proof's check polarity, as d74-proof.ts writes it (true means the check holds, except these, where true means a failure)
        v_bad_when_true text[] := array['domestic_view', 'excluded', 'bands_differ', 'block_incomplete', 'year_disclaimer'];
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  select * into v from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.version = p_version;
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if v.provider_id is null or j.id is null then raise exception 'INVALID_INPUT: unknown mapping version or job' using errcode = '22023'; end if;
  if j.state <> 'done' or j.route <> 'fields_v1' then raise exception 'INVALID_INPUT: the job must be a finished fields_v1 job' using errcode = '22023'; end if;
  for m in select distinct c2.module from pipeline.mapping_qualify_cases c2 where c2.provider_id = p_provider and c2.version = p_version order by 1 loop
    v_rows := '[]'::jsonb;
    for c in select * from pipeline.mapping_qualify_cases c2 where c2.provider_id = p_provider and c2.version = p_version and c2.module = m order by c2.evidence_id loop
      select x.output into o from pipeline.reader_job_item_results x where x.job_id = p_job and x.evidence_id = c.evidence_id and x.status = 'ok' limit 1;
      pr := (select e from jsonb_array_elements(coalesce(o -> 'd74_proof' -> 'rows', '[]'::jsonb)) e where e ->> 'field' = m limit 1);
      ok := false; why := null;
      if o is null then why := 'no ok result for this evidence in the job';
      elsif m = 'fees' then
        if c.must_be_empty then
          ok := jsonb_typeof(o -> 'fee') is distinct from 'object'; why := case when not ok then 'a fee was read where none is expected' end;
        elsif jsonb_typeof(o -> 'fee') <> 'object' then why := 'no fee read';
        elsif (o -> 'fee' ->> 'amount')::numeric is distinct from (c.expected ->> 'amount')::numeric then why := 'amount differs';
        elsif c.expected ? 'period' and (o ->> 'fee_period') is distinct from (c.expected ->> 'period') then why := 'period differs';
        elsif c.expected ? 'year' and (o -> 'fee' ->> 'year') is distinct from (c.expected ->> 'year') then why := 'year differs';
        elsif pr is null then why := 'no fee proof row';
        elsif exists (select 1 from jsonb_each_text(coalesce(pr -> 'checks', '{}'::jsonb)) k
                       where not (pr ->> 'period' = 'first_year' and k.key in ('period_allowed', 'basis_proved'))  -- as D74 (s2000): first-year wording is its own proof
                         and ((k.key = any (v_bad_when_true) and k.value <> 'false') or (not (k.key = any (v_bad_when_true)) and k.value <> 'true'))) then
          why := 'a proof check failed: ' || (select string_agg(k.key, ', ' order by k.key) from jsonb_each_text(coalesce(pr -> 'checks', '{}'::jsonb)) k
                                              where not (pr ->> 'period' = 'first_year' and k.key in ('period_allowed', 'basis_proved'))
                                                and ((k.key = any (v_bad_when_true) and k.value <> 'false') or (not (k.key = any (v_bad_when_true)) and k.value <> 'true')));
        else ok := true; end if;
      else  -- intakes
        if c.must_be_empty then
          ok := coalesce(jsonb_array_length(case when jsonb_typeof(o -> 'intakes') = 'array' then o -> 'intakes' end), 0) = 0;
          why := case when not ok then 'intake rows were read where none are expected' end;
        elsif jsonb_typeof(o -> 'intakes') <> 'array' or jsonb_array_length(o -> 'intakes') <> jsonb_array_length(c.expected) then
          why := 'row count differs (read ' || coalesce(jsonb_array_length(case when jsonb_typeof(o -> 'intakes') = 'array' then o -> 'intakes' end), 0)
                 || ', expected ' || jsonb_array_length(c.expected) || ')';
        elsif exists (select 1 from jsonb_array_elements(c.expected) ex where not exists (select 1 from jsonb_array_elements(o -> 'intakes') got where got @> ex)) then
          why := 'an expected row is not read';
        elsif pr is null then why := 'no intake proof row';
        elsif exists (select 1 from jsonb_each_text(coalesce(pr -> 'checks', '{}'::jsonb)) k
                       where (k.key = any (v_bad_when_true) and k.value <> 'false') or (not (k.key = any (v_bad_when_true)) and k.value <> 'true')) then
          why := 'a page proof check failed';
        elsif exists (select 1 from jsonb_array_elements(c.expected) ex
                       where not exists (select 1 from jsonb_array_elements(coalesce(pr -> 'rows', '[]'::jsonb)) pw
                                          where pw -> 'fact' @> ex and (pw -> 'checks' ->> 'quote_on_page') = 'true'
                                            and (pw -> 'checks' ->> 'read_date') = 'true' and (pw -> 'checks' ->> 'target_year') = 'true')) then
          why := 'a row proof check failed (quote on page, read date, target year)';
        else ok := true; end if;
      end if;
      v_rows := v_rows || jsonb_build_object('evidence_id', c.evidence_id, 'must_be_empty', c.must_be_empty, 'matched', ok, 'why', why);
    end loop;
    v_res := jsonb_build_object('cases', jsonb_array_length(v_rows), 'matched', (select count(*) from jsonb_array_elements(v_rows) x where (x ->> 'matched')::boolean),
                                'passed', jsonb_array_length(v_rows) > 0 and not exists (select 1 from jsonb_array_elements(v_rows) x where not (x ->> 'matched')::boolean),
                                'results', v_rows);
    v_mods := v_mods || jsonb_build_object(m, v_res);
    if (v_res ->> 'passed')::boolean then v_passed := v_passed || m; end if;
  end loop;
  r := jsonb_build_object('baseline', 'cases', 'job', p_job, 'version_tested', p_version, 'modules', v_mods,
                          'passed', cardinality(v_passed) > 0, 'modules_passed', to_jsonb(v_passed), 'reader_build', j.reader_build);
  if cardinality(v_passed) > 0 and v.state = 'draft' then
    v_save := security.uni_adapter_mapping_save_v1(p_provider, v.mapping, 'qualified', jsonb_build_object('against_cases', r),
                                                    coalesce(nullif(btrim(p_reason), ''), 'qualified against its submitted test cases'),
                                                    'qualified from version ' || p_version || ' by job ' || p_job);
  elsif cardinality(v_passed) > 0 and v.state in ('qualified', 'active') then
    insert into pipeline.mapping_module_qualifications (provider_id, version, module, baseline, job_id, reader_build, settings_sha256, result, saved_by)
    select p_provider, p_version, x, 'cases', p_job, j.reader_build, j.settings_sha256, r, coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user)
      from unnest(v_passed) x;
    v_save := jsonb_build_object('module_results_saved', to_jsonb(v_passed), 'version', p_version, 'reader_build', j.reader_build);
  end if;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('engine', 'mapping_qualify_cases', p_provider::text || ':' || p_version, r - 'modules' || jsonb_build_object('saved', v_save,
          'counts', (select jsonb_object_agg(k, jsonb_build_object('cases', v_mods -> k -> 'cases', 'matched', v_mods -> k -> 'matched')) from jsonb_object_keys(v_mods) k)));
  return r || jsonb_build_object('saved', v_save);
end $f$;
comment on function security.uni_adapter_mapping_qualify_cases_v1(uuid, integer, uuid, text) is
  'CF-247 s2090: qualifies a mapping version against its submitted test cases (pipeline.mapping_qualify_cases): every case matches the job''s typed output and its container proof checks pass; reached through uni_adapter_mapping_qualify_v2 with baseline cases.';
revoke all on function security.uni_adapter_mapping_qualify_cases_v1(uuid, integer, uuid, text) from public, anon, authenticated;

select pg_temp.cf_edit_def('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure, '2c6260ddef94ffd157e930ecb4487a30',
  array[$oa$  if coalesce(p_baseline, '') not in ('pilot', 'admitted', 'admitted_subset', 'sample_only') then$oa$],
  array[$na$  -- CF-247 s2090 (COORD-S1 release 85): the expected values are the submitted test cases
  if p_baseline = 'cases' then return security.uni_adapter_mapping_qualify_cases_v1(p_provider, p_version, p_job, p_reason); end if;
  if coalesce(p_baseline, '') not in ('pilot', 'admitted', 'admitted_subset', 'sample_only') then$na$]);

-- build identity: declare this release's own security.d74_* body (key kept); refuse any other drift
do $declare$
declare v_unexpected text;
begin
  select string_agg(fn, ', ' order by fn) into v_unexpected from security.d74_build_drift_v1()
   where fn not like 'd74_proof_snapshot_v2(%';
  if v_unexpected is not null then raise exception 's2090: build drift holds bodies this release did not change: %', v_unexpected; end if;
  if exists (select from security.d74_build_drift_v1()) then
    perform security.d74_build_declare_v1('s2090 Engine-ReaderGateMaintenance (release 85): draft-aware proof snapshot; key kept', false);
  end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2090 read-back: build drift is not empty after the declaration'; end if;
end $declare$;

do $rb$
declare p uuid;
begin
  -- with no mapping, v2 is v1 (the active pipeline is unchanged)
  for p in select distinct m.provider_id from pipeline.mapping_module_state m limit 5 loop
    if (security.d74_proof_snapshot_v2(p, 2027, null, null) - 'registrations') is distinct from (security.d74_proof_snapshot_v1(p, 2027, null) - 'registrations') then
      raise exception 's2090 read-back: d74_proof_snapshot_v2 without a mapping differs from v1 for %', p; end if;
  end loop;
  if strpos(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure), 'uni_adapter_mapping_qualify_cases_v1') = 0 then
    raise exception 's2090 read-back: the cases baseline is not reachable'; end if;
end $rb$;
