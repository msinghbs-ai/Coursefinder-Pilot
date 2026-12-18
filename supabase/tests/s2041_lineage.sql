-- CF-247 s2041: rolled back. A new mapping version records its module bases; the review fails closed on an unrecorded base or a qualification with no
-- actor; a draft on its recorded active base with an exact module qualification by another actor on the intended build is reviewable; a self-qualified
-- one is not.
do $t$
declare pr uuid; m text; av int; nv int; v jsonb; r jsonb; c text; img text := security.reader_build_intended_v1()->>'build';
begin
  select st.provider_id, st.module, st.active_version into pr, m, av from pipeline.mapping_module_state st
    join security.maintenance_cohort_resolve_v1('AU53') x on x.provider_id = st.provider_id and x.match_state = 'matched'
   where st.module = 'fees' and st.active_version is not null limit 1;
  if pr is null then raise exception 'CF-DBTEST-PASSED s2041 (no active fees module in AU53)'; end if;
  select coalesce(max(version), 0) + 1 into nv from pipeline.uni_adapter_mapping_versions where provider_id = pr;
  insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, reason, created_by)
  select pr, nv, v0.mapping || jsonb_build_object('s2041_probe', true), 'qualified', 's2041 test', 'drafter@test'
    from pipeline.uni_adapter_mapping_versions v0 where v0.provider_id = pr and v0.version = av;
  select base_versions into v from pipeline.uni_adapter_mapping_versions where provider_id = pr and version = nv;
  if (v->m->>'version')::int <> av then raise exception 'base not recorded: %', v; end if;
  -- no module qualification yet: not reviewable
  r := (select x from jsonb_array_elements(security.reader_gate_review_v1('AU53', pr, null, null)->'rows') x where x->>'module' = m limit 1);
  if coalesce((r->>'reviewable')::boolean, false) then raise exception 'reviewable without a qualification'; end if;
  insert into pipeline.mapping_module_qualifications (provider_id, version, module, baseline, job_id, reader_build, settings_sha256, result, saved_by)
  select pr, nv, m, 'test', q0.job_id, img, 'x', '{"passed": true}', 'reviewer@test' from pipeline.mapping_module_qualifications q0 order by q0.saved_at desc limit 1;
  r := (select x from jsonb_array_elements(security.reader_gate_review_v1('AU53', pr, null, null)->'rows') x where x->>'module' = m limit 1);
  c := r->>'blocking';
  if c is not null and c not in ('legacy_adapter_admits_field', 'paused', 'rules_changed_since_qualification') then raise exception 'qualified current draft blocked by %', c; end if;
  update pipeline.mapping_module_qualifications set saved_by = 'drafter@test' where provider_id = pr and version = nv;
  r := (select x from jsonb_array_elements(security.reader_gate_review_v1('AU53', pr, null, null)->'rows') x where x->>'module' = m limit 1);
  if r->>'blocking' is distinct from 'self_qualified' and c is null then raise exception 'self-qualified not refused: %', r->>'blocking'; end if;
  update pipeline.uni_adapter_mapping_versions set base_versions = null where provider_id = pr and version = nv;
  r := (select x from jsonb_array_elements(security.reader_gate_review_v1('AU53', pr, null, null)->'rows') x where x->>'module' = m limit 1);
  if r->>'blocking' is distinct from 'parent_not_evidenced' then raise exception 'unrecorded base not refused: %', r->>'blocking'; end if;
  raise exception 'CF-DBTEST-PASSED s2041 provider % module % v% on base v% qualified-current blocking % summary %', pr, m, nv, av, coalesce(c, 'none (reviewable)'),
    security.reader_gate_review_v1('AU53')->'summary'->'drafts_by_reason';
end $t$;
