-- CF-247 s2097 Engine-ReaderGateMaintenance: case qualification is bound to its exact scope (COORD-S1 release 89 item 3; SS-Programme-Control
-- 00:21 P0 hold on s2090; S1-Build standing order v7.4.3 §2, Engine-ReaderGateMaintenance fixes approved by name).
--   * Defect: security.uni_adapter_mapping_qualify_cases_v1 matched cases against any finished fields_v1 job. It did not prove the job read the
--     draft's own version on the intended reader build, nor that each case's evidence was that university's page in that job. A module could pass
--     on positives alone or on an empty proof map, and a case recorded for other configuration still counted.
--   * Fix: each case is bound to the exact provider, module, mapping version, module digest, evidence id, reader build and finished job of the draft:
--     - the job must have read this provider at this mapping version (its manifest), on the intended confirmed reader build;
--     - a case's evidence must be an item of that job and a bound page of that university (else cross-scope);
--     - a case records the module digest when it is set (new column mapping_qualify_cases.mapping_module_sha256); a case whose digest is not the
--       version's module digest is stale;
--     - a module passes only with at least one positive and one must-be-empty case, all matched;
--     - an empty proof map never passes (no vacuous pass);
--     - where the draft declares a fee period or a year context (fees) or a calendar (intakes), a positive case must state the period and year,
--       so they are checked;
--     - a draft that passes is saved as a qualified successor version and its module results are recorded for that successor, with no existing
--       module row needed; the prior active mapping is untouched until the successor is activated (activation is its own step).
--   * The binding (provider, module, version, module digest, job, reader build, manifest mapping digest, evidence ids) is in each module result.
-- G3 untouched. Nothing dropped. No catalogue value in code. Spend: none.
-- Replaces: the unbound cases baseline of s2090/s2091
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2097-case-qualification-binding-contract.spec.mjs; rolled-back database test supabase/tests/s2097_case_qualification_binding.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

alter table pipeline.mapping_qualify_cases add column if not exists mapping_module_sha256 text;
comment on column pipeline.mapping_qualify_cases.mapping_module_sha256 is
  'CF-247 s2097: the module digest (security.mapping_module_digest_v1) of the mapping version when the case was set; a case whose digest differs is stale.';

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2097 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2097 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- a case records the module digest it was set for
select pg_temp.cf_edit_def('security.mapping_qualify_case_set_v1(uuid,integer,text,uuid,jsonb,boolean,text)'::regprocedure, '07a4a45b2d23a6578e98740c2d009bcc',
  array[$oa$  insert into pipeline.mapping_qualify_cases (provider_id, version, module, evidence_id, expected, must_be_empty, reason, submitted_by)
  values (p_provider, p_version, p_module, p_evidence, case when coalesce(p_must_be_empty, false) then null else p_expected end, coalesce(p_must_be_empty, false),
          btrim(p_reason), coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user))
  on conflict (provider_id, version, module, evidence_id) do update
     set expected = excluded.expected, must_be_empty = excluded.must_be_empty, reason = excluded.reason, submitted_by = excluded.submitted_by, submitted_at = now();$oa$],
  array[$na$  -- CF-247 s2097: the case is bound to the module digest of the version it is set for
  insert into pipeline.mapping_qualify_cases (provider_id, version, module, evidence_id, expected, must_be_empty, reason, submitted_by, mapping_module_sha256)
  values (p_provider, p_version, p_module, p_evidence, case when coalesce(p_must_be_empty, false) then null else p_expected end, coalesce(p_must_be_empty, false),
          btrim(p_reason), coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user),
          security.mapping_module_digest_v1(p_provider, p_version, p_module))
  on conflict (provider_id, version, module, evidence_id) do update
     set expected = excluded.expected, must_be_empty = excluded.must_be_empty, reason = excluded.reason, submitted_by = excluded.submitted_by, submitted_at = now(),
         mapping_module_sha256 = excluded.mapping_module_sha256;$na$]);

-- the cases baseline, bound to its exact scope (the s2090/s2091 matching kept)
do $pin$
begin
  if md5(replace(pg_get_functiondef('security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure), chr(13), '')) <> 'cdccd306e122c3c2addea968078736a6' then
    raise exception 's2097 pre-check: uni_adapter_mapping_qualify_cases_v1 changed since it was read';
  end if;
end $pin$;

create or replace function security.uni_adapter_mapping_qualify_cases_v1(p_provider uuid, p_version integer, p_job uuid, p_reason text)
returns jsonb language plpgsql security definer set search_path to '' as $function$
-- CF-247 s2090: the cases baseline. Per module with cases: every case must match the job's typed output for its evidence and the job's
-- container proof checks for that field must pass (the proof was built with the rules of the mapping the job ran, s2090 part 1).
-- CF-247 s2097 (release 89 item 3): bound to the exact provider, module, mapping version, module digest, evidence, reader build and finished job.
declare v pipeline.uni_adapter_mapping_versions%rowtype; j pipeline.reader_jobs%rowtype; m text; c record; o jsonb; pr jsonb; ok boolean; why text;
        v_mods jsonb := '{}'::jsonb; v_passed text[] := '{}'; v_res jsonb; v_rows jsonb; v_save jsonb; r jsonb;
        v_build text; v_manifest_sha text; v_dig text; v_pos int; v_neg int; v_need_period boolean; v_need_year boolean; v_target int;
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
  -- s2097: the job is this draft's own: it read this provider at this mapping version, on the intended confirmed reader build
  select mm->>'mapping_sha256' into v_manifest_sha
    from pipeline.reader_job_manifests mf
    cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) mm
   where mf.job_id = p_job and mm->>'provider_id' = p_provider::text and mm->>'mapping_version' = p_version::text limit 1;
  if not found then raise exception 'INVALID_INPUT: the job did not read this university at mapping version %', p_version using errcode = '22023'; end if;
  v_build := security.reader_build_intended_v1()->>'build';
  if v_build is null or j.reader_build is distinct from v_build then
    raise exception 'INVALID_INPUT: the job''s reader build % is not the intended confirmed build %', coalesce(j.reader_build, 'none'), coalesce(v_build, 'none') using errcode = '22023';
  end if;
  for m in select distinct c2.module from pipeline.mapping_qualify_cases c2 where c2.provider_id = p_provider and c2.version = p_version order by 1 loop
    v_rows := '[]'::jsonb; v_pos := 0; v_neg := 0;
    v_dig := security.mapping_module_digest_v1(p_provider, p_version, m);
    -- s2097: where the draft declares a period or a year, a positive case must state it so it is checked
    v_need_period := (m = 'fees' and jsonb_typeof(v.mapping -> 'fee') = 'object' and v.mapping -> 'fee' ? 'period') or (m = 'intakes' and v.mapping ? 'calendar');
    v_need_year := (m = 'fees' and (v.mapping ? 'year_context' or (jsonb_typeof(v.mapping -> 'calendar') = 'object' and v.mapping -> 'calendar' ? 'year')))
                   or (m = 'intakes' and v.mapping ? 'calendar');
    for c in select * from pipeline.mapping_qualify_cases c2 where c2.provider_id = p_provider and c2.version = p_version and c2.module = m order by c2.evidence_id loop
      if c.must_be_empty then v_neg := v_neg + 1; else v_pos := v_pos + 1; end if;
      o := null; pr := null; ok := false; why := null;
      -- s2097: scope, digest and declared period and year first
      if not exists (select 1 from pipeline.reader_job_items ji where ji.job_id = p_job and ji.evidence_id = c.evidence_id) then
        why := 'cross-scope: the case evidence is not an item of this job';
      elsif not exists (select 1 from pipeline.coverage_course_pages g join catalogue.courses co on co.id = g.course_id
                         where g.evidence_id = c.evidence_id and g.status = 'bound' and co.provider_id = p_provider) then
        why := 'cross-scope: the case evidence is not a bound page of this university';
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
        if o is null then why := 'no ok result for this evidence in the job';
        elsif m = 'fees' then
          if c.must_be_empty then
            ok := jsonb_typeof(o -> 'fee') is distinct from 'object'; why := case when not ok then 'a fee was read where none is expected' end;
          elsif jsonb_typeof(o -> 'fee') <> 'object' then why := 'no fee read';
          elsif (o -> 'fee' ->> 'amount')::numeric is distinct from (c.expected ->> 'amount')::numeric then why := 'amount differs';
          elsif c.expected ? 'period' and (o ->> 'fee_period') is distinct from (c.expected ->> 'period') then why := 'period differs';
          elsif c.expected ? 'year' and (o -> 'fee' ->> 'year') is distinct from (c.expected ->> 'year') then why := 'year differs';
          elsif pr is null then why := 'no fee proof row';
          elsif jsonb_typeof(pr -> 'checks') is distinct from 'object' or pr -> 'checks' = '{}'::jsonb then why := 'empty proof checks (no vacuous pass)';  -- s2097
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
          -- CF-247 s2091 (QA-1 21 Dec 00:09): each expected row is met by its own read row, never one read row for two expectations
          elsif not security.jsonb_rows_contain_match_v1(c.expected, o -> 'intakes') then
            why := 'an expected row is not read';
          elsif pr is null then why := 'no intake proof row';
          elsif jsonb_typeof(pr -> 'checks') is distinct from 'object' or pr -> 'checks' = '{}'::jsonb then why := 'empty proof checks (no vacuous pass)';  -- s2097
          elsif exists (select 1 from jsonb_each_text(coalesce(pr -> 'checks', '{}'::jsonb)) k
                         where (k.key = any (v_bad_when_true) and k.value <> 'false') or (not (k.key = any (v_bad_when_true)) and k.value <> 'true')) then
            why := 'a page proof check failed';
          elsif not security.jsonb_rows_contain_match_v1(c.expected,
                      (select coalesce(jsonb_agg(pw -> 'fact'), '[]'::jsonb) from jsonb_array_elements(coalesce(pr -> 'rows', '[]'::jsonb)) pw
                        where (pw -> 'checks' ->> 'quote_on_page') = 'true' and (pw -> 'checks' ->> 'read_date') = 'true'
                          and (pw -> 'checks' ->> 'target_year') = 'true')) then  -- CF-247 s2091: one passing proof row per expected row
            why := 'a row proof check failed (quote on page, read date, target year)';
          else ok := true; end if;
        end if;
      end if;
      v_rows := v_rows || jsonb_build_object('evidence_id', c.evidence_id, 'must_be_empty', c.must_be_empty, 'matched', ok, 'why', why);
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
end $function$;

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.uni_adapter_mapping_qualify_cases_v1(uuid,integer,uuid,text)'::regprocedure);
begin
  if strpos(d, 'the job did not read this university at mapping version') = 0 or strpos(d, 'is not the intended confirmed build') = 0
     or strpos(d, 'stale: the case was set for another module digest') = 0 or strpos(d, 'empty proof checks (no vacuous pass)') = 0
     or strpos(d, '''passed'', v_pos > 0 and v_neg > 0') = 0 then
    raise exception 's2097 read-back: the cases baseline is not bound';
  end if;
  if strpos(pg_get_functiondef('security.mapping_qualify_case_set_v1(uuid,integer,text,uuid,jsonb,boolean,text)'::regprocedure), 'security.mapping_module_digest_v1(p_provider, p_version, p_module)') = 0 then
    raise exception 's2097 read-back: a case does not record its module digest'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2097 read-back: build drift is not empty'; end if;
end $rb$;
