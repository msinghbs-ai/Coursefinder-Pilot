-- CF-247 s1623 integration fixture (COORD-20261204-121, PR-F). Run by scripts/ci/db-test.sh after the migration, inside one transaction that always
-- ends in an exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED; any other error fails it.
-- It writes only inside that transaction (a confirmation, a setting change, a test mapping version, a test cycle and a saved pack) and never
-- calls mdg_cycle_start_v1, mdg_cycle_admit_v1 or mdg_cycle_step_v1.

do $t1$
declare r jsonb; v_build text; v_other text;
begin
  -- (1) nothing is confirmed by the migration; the build is never inferred from the latest job
  r := security.reader_build_intended_v1();
  if r->>'state' <> 'none_confirmed' or r->>'build' is not null then raise exception 'T1.1 expected none_confirmed, got %', r; end if;
  begin perform security.reader_build_confirm_v1('not-a-build', 'fixture'); raise exception 'T1.2 a bad build was accepted';
  exception when sqlstate '22023' then null; end;
  begin perform security.reader_build_confirm_v1('000000000000', 'fixture'); raise exception 'T1.3 a build no job ran was accepted';
  exception when sqlstate '22023' then null; end;
  begin perform security.reader_build_confirm_v1(null, ' '); raise exception 'T1.4 an empty reason was accepted';
  exception when sqlstate '22023' then null; end;
  -- a build a finished job ran is accepted (the fixture picks one; production never does)
  select j.reader_build into v_build from pipeline.reader_jobs j where j.state = 'done' and j.reader_build ~ '^[0-9a-f]{12}$' order by j.created_at desc limit 1;
  r := security.reader_build_confirm_v1(v_build, 'fixture: confirm');
  if (r->'evidence'->>'finished_jobs')::int < 1 then raise exception 'T1.5 no evidence recorded: %', r; end if;
  r := security.reader_build_intended_v1();
  if r->>'state' <> 'confirmed' or r->>'build' <> v_build then raise exception 'T1.6 expected confirmed %, got %', v_build, r; end if;
  -- a change made on Settings without a confirmation is reported and not used
  select j.reader_build into v_other from pipeline.reader_jobs j where j.reader_build ~ '^[0-9a-f]{12}$' and j.reader_build <> v_build limit 1;
  update pipeline.platform_toolset_settings set value = to_jsonb(coalesce(v_other, 'ffffffffffff')) where toolset_key = 'pipeline' and key = 'cycle.intended_reader_build';
  r := security.reader_build_intended_v1();
  if r->>'state' <> 'setting_differs_from_confirmation' or r->>'build' is not null then raise exception 'T1.7 expected setting_differs, got %', r; end if;
  -- clearing the pin
  perform security.reader_build_confirm_v1(null, 'fixture: clear');
  r := security.reader_build_intended_v1();
  if r->>'state' <> 'none_confirmed' then raise exception 'T1.8 expected none_confirmed after clear, got %', r; end if;
  if (select count(*) from pipeline.reader_build_confirmations where superseded_at is null) <> 1 then raise exception 'T1.9 more than one live confirmation'; end if;
end $t1$;

do $t2$
declare j_with uuid; b_with text; s_with text; j_without uuid; q jsonb; v_uts uuid := '9d22a19e-c3f7-4012-b738-17bc0b481e7f';
begin
  -- (2) a new qualification is bound to the tested job's build; a job with no build binds nothing; older qualifications are untouched
  select j.id, j.reader_build, j.settings_sha256 into j_with, b_with, s_with from pipeline.reader_jobs j
   where j.state = 'done' and j.route = 'fields_v1' and j.reader_build ~ '^[0-9a-f]{12}$' order by j.created_at desc limit 1;
  select j.id into j_without from pipeline.reader_jobs j where j.state = 'done' and j.route = 'fields_v1' and j.reader_build is null order by j.created_at desc limit 1;
  insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, qualification, reason, source_ref, created_by)
  select v.provider_id, 9001, v.mapping, 'qualified', jsonb_build_object('against_pilot', jsonb_build_object('job', j_with, 'version_tested', 5, 'passed', true)),
         'fixture', 'fixture', 'fixture'
    from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_uts and v.version = 5;
  select qualification into q from pipeline.uni_adapter_mapping_versions where provider_id = v_uts and version = 9001;
  if q->>'reader_build' is distinct from b_with or q->>'settings_sha256' is distinct from s_with or (q->>'version_tested')::int <> 5 or q->>'bound_at' is null then
    raise exception 'T2.1 binding keys missing or wrong: %', q; end if;
  if not (q ? 'against_pilot') then raise exception 'T2.2 the binding replaced the qualification instead of adding to it'; end if;
  if j_without is not null then
    insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, qualification, reason, source_ref, created_by)
    select v.provider_id, 9002, v.mapping, 'qualified', jsonb_build_object('against_pilot', jsonb_build_object('job', j_without, 'version_tested', 5)), 'fixture', 'fixture', 'fixture'
      from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_uts and v.version = 5;
    if (select qualification ? 'reader_build' from pipeline.uni_adapter_mapping_versions where provider_id = v_uts and version = 9002) then
      raise exception 'T2.3 a job with no recorded build was bound'; end if;
  end if;
  -- existing qualifications report "not bound to a build"
  if exists (select 1 from pipeline.mapping_qualification_binding_v1 b join pipeline.mdg_cycle_proposals p on p.provider_id = b.provider_id and p.version = b.version
              where p.label = 'cycle-a' and b.binding <> 'not bound to a build') then
    raise exception 'T2.4 an existing proposed qualification shows as bound'; end if;
end $t2$;

do $t3$
declare r jsonb; m jsonb;
begin
  -- (4) readiness: five included, UTS held out, not ready while no build is confirmed and the qualifications are unbound
  r := security.mdg_mapping_readiness_v1('cycle-a');
  if jsonb_array_length(r->'mappings') <> 6 then raise exception 'T3.1 expected 6 proposal rows, got %', jsonb_array_length(r->'mappings'); end if;
  if (select count(*) from jsonb_array_elements(r->'mappings') e where (e->>'included')::boolean) <> 5 then raise exception 'T3.2 expected 5 included'; end if;
  select e into m from jsonb_array_elements(r->'mappings') e where e->>'provider' = '9d22a19e-c3f7-4012-b738-17bc0b481e7f';
  if (m->>'included')::boolean then raise exception 'T3.3 UTS is included'; end if;
  if (r->>'ready')::boolean then raise exception 'T3.4 ready without a confirmed build'; end if;
  if not exists (select 1 from jsonb_array_elements_text(r->'blockers') b where b like '%no intended build confirmed') then raise exception 'T3.5 missing blocker: no intended build'; end if;
  if not exists (select 1 from jsonb_array_elements_text(r->'blockers') b where b like '%not bound to a build') then raise exception 'T3.6 missing blocker: not bound'; end if;
end $t3$;

do $t4$
declare v_cycle uuid; v_job uuid; e jsonb; g jsonb; p jsonb; v_sha text;
begin
  -- (3) C23 evidence and the separate cycle guard on a test cycle row (no cycle is started)
  select j.id into v_job from pipeline.reader_jobs j where j.state = 'done' and j.route = 'fields_v1' and j.reader_build ~ '^[0-9a-f]{12}$' order by j.created_at desc limit 1;
  insert into pipeline.mdg_cycles (country_id, provider_ids, reader_version, state, bursts, sources, jobs, requested_by, reason)
  values ((select c.id from ref.countries c where c.iso_alpha2 = 'AU'), array['982fb12f-41ed-4358-9d1b-d7422b3089dd'::uuid], 'fields-v1@000000000000', 'admitted',
          '{}'::jsonb, '{}'::jsonb, jsonb_build_array(v_job::text), 'fixture', 'fixture')
  returning id into v_cycle;
  e := security.mdg_cycle_c23_evidence_v1(v_cycle);
  if (e #>> '{c23,receipts,jobs}')::int <> 1 then raise exception 'T4.1 receipts: %', e->'c23'->'receipts'; end if;
  if (e #>> '{c23,sources,pass}')::boolean then raise exception 'T4.2 sources pass with no cohort keys'; end if;
  if (e->>'all_pass')::boolean then raise exception 'T4.3 all_pass on an empty cycle'; end if;
  if not (e->'c23' ? 'refresh' and e->'c23' ? 'readback') then raise exception 'T4.4 criteria missing: %', e; end if;
  g := security.mdg_cycle_guard_evidence_v1(v_cycle, 'cycle-a');
  if (g->>'pass')::boolean or (g->>'pinned_to_intended')::boolean or (g->>'providers_match_proposal')::boolean then raise exception 'T4.5 guard passed: %', g; end if;
  if (g->'jobs'->>'pass')::boolean then raise exception 'T4.6 a job on another build passed the guard'; end if;
  if e ? 'guard' or g ? 'c23' then raise exception 'T4.7 guard and C23 evidence are mixed'; end if;
  -- the pack: readiness, guard and C23 kept apart; saved with its sha256
  p := security.mdg_cycle_a_evidence_pack_v1(v_cycle, 'cycle-a', true);
  if p->>'saved_as' is null or p->>'pack_sha256' !~ '^[0-9a-f]{64}$' then raise exception 'T4.8 pack not saved: %', p; end if;
  select pack_sha256 into v_sha from pipeline.mdg_evidence_packs where id = (p->>'saved_as')::bigint;
  if v_sha <> p->>'pack_sha256' or encode(extensions.digest(convert_to((select pack::text from pipeline.mdg_evidence_packs where id = (p->>'saved_as')::bigint), 'UTF8'), 'sha256'), 'hex') <> v_sha then
    raise exception 'T4.9 the saved pack does not match its sha256'; end if;
  if not (p ? 'readiness' and p ? 'guard' and p ? 'c23' and p->'recommendation' ? 'bounded_regression') then raise exception 'T4.10 pack sections missing'; end if;
  if p->'c23'->'c23' ? 'bounded_regression' then raise exception 'T4.11 bounded regression counted as a C23 criterion'; end if;
end $t4$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1623 (T1 pin, T2 binding, T3 readiness, T4 C23, guard and pack)'; end $done$;
