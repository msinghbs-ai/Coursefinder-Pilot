-- CF-247 s1648 (S2-Build, 5 Dec 2026; D56, COORD-20261205-171): Coordination activates mapping modules that pass, through a logged service path.
--   D56 (Platform Admin 5 Dec 22:30): mapping modules that pass are activated by Coordination through a logged service path, never under a person's
--   identity. security.mapping_module_activate_v1 needs a signed-in Platform Admin and stays as it is.
--   (a) New security.mapping_module_activate_service_v1(p_provider, p_module, p_version, p_reason): service role and postgres only. It activates one
--       module (fees or intakes), so they can go separately, and refuses (logged, with the figures) unless all hold:
--       - the version is qualified (or active for its other module);
--       - its qualification is bound to the confirmed intended build (cycle.intended_reader_build, a live row in pipeline.reader_build_confirmations)
--         and is not older than that confirmation;
--       - the module's agreement is at least mapping.activate_min_agree (0.95) and its coverage at least mapping.activate_min_coverage (0.9), from the
--         version's own qualification figures (against_admitted or against_pilot):
--         fees: agreement = fee_agree / (fee_agree + fee_disagree + fee_period_disagree); coverage = fee_agree / fee_pilot_read;
--         intakes: agreement = intake_agree / intake_compared; coverage = (intake_compared - intake_pilot_only) / intake_compared;
--       - the reason is not empty.
--       It switches the legacy adapter off for that field in the same step (D18), as security.mapping_module_activate_v1 does, logs to
--       pipeline.mapping_module_activations with actor_label 'coordination' and the reason, and writes an admin_control_events row with the
--       qualification job, baseline, build, confirmation and figures. Rollback stays with security.mapping_module_rollback_v1.
--   (b) pipeline.mapping_module_activations gains actor_label (text): who acted when no person did ('coordination').
-- Replaces: nothing (security.mapping_module_activate_v1 and mapping_module_rollback_v1 are unchanged).
-- Retires: nothing.
-- New settings mapping.activate_min_agree and mapping.activate_min_coverage; one added column. No table, cron or edge function. Nothing dropped.

alter table pipeline.mapping_module_activations add column if not exists actor_label text;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'mapping.activate_min_agree', 'Mapping activation (service): least agreement of the module', 'Coordination''s service activation refuses a module whose qualification agreement is below this share.',
   'number', to_jsonb(0.95), 0.8, 1, 'share', 3481, 'Job sizes', 'security.mapping_module_activate_service_v1 (s1648)', 'CF-247 s1648 (D56)'),
  ('pipeline', 'mapping.activate_min_coverage', 'Mapping activation (service): least coverage of the module', 'Coordination''s service activation refuses a module whose qualification coverage is below this share.',
   'number', to_jsonb(0.9), 0.5, 1, 'share', 3482, 'Job sizes', 'security.mapping_module_activate_service_v1 (s1648)', 'CF-247 s1648 (D56)')
on conflict do nothing;

create or replace function security.mapping_module_activate_service_v1(p_provider uuid, p_module text, p_version integer, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v record; a record; q jsonb; r jsonb; v_build text; v_conf record; v_agree numeric; v_cov numeric; v_why text; v_field text; v_prev integer;
        v_off text[] := '{}'; v_figs jsonb; v_out jsonb;
        v_min_agree numeric := security.pipeline_num_v1('mapping.activate_min_agree', 0.95);
        v_min_cov numeric := security.pipeline_num_v1('mapping.activate_min_coverage', 0.9);
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if p_module is null or p_module not in ('fees', 'intakes') then raise exception 'INVALID_INPUT: the module is fees or intakes' using errcode = '22023'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select * into v from pipeline.uni_adapter_mapping_versions where provider_id = p_provider and version = p_version for update;
  if not found then raise exception 'INVALID_INPUT: no such mapping version' using errcode = '22023'; end if;
  v_build := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
  select * into v_conf from pipeline.reader_build_confirmations c where c.build = v_build and c.superseded_at is null order by c.confirmed_at desc limit 1;
  q := coalesce(v.qualification, '{}'::jsonb);
  r := coalesce(q->'against_admitted', q->'against_pilot');
  if p_module = 'fees' then
    v_agree := (r->>'fee_agree')::numeric / nullif((r->>'fee_agree')::numeric + coalesce((r->>'fee_disagree')::numeric, 0) + coalesce((r->>'fee_period_disagree')::numeric, 0), 0);
    v_cov := (r->>'fee_agree')::numeric / nullif((r->>'fee_pilot_read')::numeric, 0);
  else
    v_agree := (r->>'intake_agree')::numeric / nullif((r->>'intake_compared')::numeric, 0);
    v_cov := ((r->>'intake_compared')::numeric - coalesce((r->>'intake_pilot_only')::numeric, 0)) / nullif((r->>'intake_compared')::numeric, 0);
  end if;
  v_figs := jsonb_build_object('module', p_module, 'agreement', round(v_agree, 4), 'coverage', round(v_cov, 4), 'min_agree', v_min_agree, 'min_coverage', v_min_cov,
                               'baseline', case when q ? 'against_admitted' then 'admitted' when q ? 'against_pilot' then 'pilot' end, 'job', r->>'job',
                               'version_tested', r->'version_tested', 'qualified_at', v.qualified_at, 'bound_build', q->>'reader_build', 'bound_at', q->>'bound_at',
                               'intended_build', v_build, 'confirmation', v_conf.id, 'confirmed_at', v_conf.confirmed_at);
  v_why := case
    when v.state not in ('qualified', 'active') then 'NOT_QUALIFIED: the version is ' || v.state
    when coalesce(v_build, '') !~ '^[0-9a-f]{12}$' then 'NO_INTENDED_BUILD'
    when v_conf.id is null then 'BUILD_NOT_CONFIRMED: ' || v_build
    when coalesce(q->>'reader_build', '') <> v_build then 'BOUND_TO_OTHER_BUILD: ' || coalesce(q->>'reader_build', 'none')
    when nullif(q->>'bound_at', '')::timestamptz < v_conf.confirmed_at then 'QUALIFIED_BEFORE_BUILD_CONFIRMATION'
    when r is null then 'NO_QUALIFICATION_FIGURES'
    when v_agree is null or v_agree < v_min_agree then 'AGREEMENT_BELOW: ' || coalesce(round(v_agree, 4)::text, 'none') || ' < ' || v_min_agree
    when v_cov is null or v_cov < v_min_cov then 'COVERAGE_BELOW: ' || coalesce(round(v_cov, 4)::text, 'none') || ' < ' || v_min_cov
    when exists (select 1 from pipeline.mapping_module_state m where m.provider_id = p_provider and m.module = p_module and m.active_version = p_version) then 'ALREADY_ACTIVE'
  end;
  if v_why is not null then
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('mapping', 'mapping_module_activate_service_v1', p_provider::text || ':' || p_module || ':v' || p_version,
            jsonb_build_object('actor', 'coordination', 'activated', false, 'refused', v_why, 'reason', btrim(p_reason)) || v_figs, null);
    return jsonb_build_object('activated', false, 'refused', v_why) || v_figs;
  end if;
  -- activate, as security.mapping_module_activate_v1 does, with the legacy adapter switched off for the field in the same step (D18)
  v_field := security.mapping_module_field_v1(p_module);
  perform 1 from catalogue.providers where id = p_provider for update;  -- one activation of a university at a time
  select * into a from pipeline.uni_adapters where provider_id = p_provider for update;
  if v_field is not null and coalesce(a.admit, false) and v_field = any (coalesce(a.admit_fields, '{}')) then
    update pipeline.uni_adapters set admit_fields = array_remove(admit_fields, v_field), admit_reason = 'D56 ' || p_module || ' mapping v' || p_version || ' (coordination): ' || btrim(p_reason),
                                     admit_changed_at = now(), updated_at = now() where provider_id = p_provider;
    v_off := array[v_field];
  end if;
  select active_version into v_prev from pipeline.mapping_module_state where provider_id = p_provider and module = p_module for update;
  insert into pipeline.mapping_module_state (provider_id, module, active_version) values (p_provider, p_module, p_version)
  on conflict (provider_id, module) do update set active_version = excluded.active_version, updated_at = now();
  insert into pipeline.mapping_module_activations (provider_id, module, action, version, previous_version, legacy_switched_off, actor, actor_label, reason)
  values (p_provider, p_module, 'activate', p_version, v_prev, v_off, null, 'coordination', btrim(p_reason));
  v_out := jsonb_build_object('activated', true, 'module', p_module, 'version', p_version, 'previous_version', v_prev, 'legacy_switched_off', to_jsonb(v_off),
                              'mapping_version', security.mapping_module_sync_v1(p_provider)) || v_figs;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('mapping', 'mapping_module_activate_service_v1', p_provider::text || ':' || p_module || ':v' || p_version,
          jsonb_build_object('actor', 'coordination', 'reason', btrim(p_reason)) || v_out, null);
  return v_out;
end $function$;
comment on function security.mapping_module_activate_service_v1(uuid, text, integer, text) is
  'CF-247 s1648 (D56): Coordination''s logged service activation of one mapping module (fees or intakes) that passed on the confirmed build (settings mapping.activate_min_agree, mapping.activate_min_coverage)';
revoke all on function security.mapping_module_activate_service_v1(uuid, text, integer, text) from public, anon, authenticated;
grant execute on function security.mapping_module_activate_service_v1(uuid, text, integer, text) to service_role;
