CREATE OR REPLACE FUNCTION security.mapping_module_activate_service_v1(p_provider uuid, p_module text, p_version integer, p_reason text, p_actor_label text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v record; a record; q jsonb; r jsonb; r_mq record; v_build text; v_conf record; v_agree numeric; v_cov numeric; v_why text; v_field text; v_prev integer;
        v_off text[] := '{}'; v_figs jsonb; v_out jsonb; r_case jsonb;  -- CF-247 s2106
        v_min_agree numeric := security.pipeline_num_v1('mapping.activate_min_agree', 0.95);
        v_min_cov numeric := security.pipeline_num_v1('mapping.activate_min_coverage', 0.9);
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if coalesce(p_actor_label,'') not in ('coordination','autoswitch') then
    raise exception 'INVALID_INPUT: unknown activation actor' using errcode='22023'; end if;
  if p_module is null or p_module not in ('fees','intakes','english','entry','scholarships') then raise exception 'INVALID_INPUT: the module is fees or intakes' using errcode = '22023'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select * into v from pipeline.uni_adapter_mapping_versions where provider_id = p_provider and version = p_version for update;
  if not found then raise exception 'INVALID_INPUT: no such mapping version' using errcode = '22023'; end if;
  v_build := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
  select * into v_conf from pipeline.reader_build_confirmations c where c.build = v_build and c.superseded_at is null order by c.confirmed_at desc limit 1;

  -- CF-247 s2106 (release 94 §1): a cases qualification of fees or intakes is switched on by its case results, never by agreement figures
  r_case := case when p_module in ('fees', 'intakes', 'english', 'entry') then security.mapping_case_switch_v1(p_provider, p_module, p_version, v_build, v_conf.confirmed_at) end;
  -- CF-247 s2110 (release 94 §4(a)): english and entry with a cases qualification take the case branch, like fees and intakes
  if p_module in ('english','entry','scholarships') and not coalesce((r_case ->> 'applies')::boolean, false) then
    select x.result,x.reader_build,x.saved_at into r_mq from pipeline.module_comparison_results x where (x.provider_id,x.module,x.version)=(p_provider,p_module,p_version)
      and x.mapping_sha256=encode(sha256(convert_to(v.mapping::text,'UTF8')),'hex') order by x.saved_at desc,x.id desc limit 1;
    r:=r_mq.result; v_agree:=(r->>'agreement')::numeric; v_cov:=(r->>'coverage')::numeric;
    v_figs:=jsonb_build_object('module',p_module,'agreement',v_agree,'coverage',v_cov,'intended_build',v_build,'bound_build',r_mq.reader_build,'job',r->'job','version_tested',r->'version_tested');
    v_why:=case when v.state not in ('qualified','active') then 'NOT_QUALIFIED' when v_conf.id is null then 'BUILD_NOT_CONFIRMED'
      when r_mq.reader_build is distinct from v_build then 'WRONG_BUILD' when r_mq.saved_at<v_conf.confirmed_at then 'REQUALIFY_ON_CONFIRMED_BUILD'
      when r->'passed' is distinct from 'true'::jsonb then 'COMPARISON_DID_NOT_PASS'
      when r->>'cohort' is distinct from security.reviewed_module_cohort_v1(p_provider,p_module) then 'ADMITTED_COHORT_CHANGED'
      when (r->>'cases')::int<ceil(security.pipeline_num_v1('mapping.compare_min_cases',2)) then 'INSUFFICIENT_EVIDENCE'
      when v_agree is null or v_cov is null or v_agree<v_min_agree or v_cov<v_min_cov then 'BELOW_D56_MINIMUM'
      when exists(select from pipeline.mapping_module_state x where x.provider_id=p_provider and x.module=p_module and x.active_version=p_version) then 'ALREADY_ACTIVE' end;
  elsif coalesce((r_case ->> 'applies')::boolean, false) then
    v_figs := r_case -> 'figures' || jsonb_build_object('confirmation', v_conf.id);
    v_why := case
      when v.state not in ('qualified', 'active') then 'NOT_QUALIFIED: the version is ' || v.state
      when coalesce(v_build, '') !~ '^[0-9a-f]{12}$' then 'NO_INTENDED_BUILD'
      when v_conf.id is null then 'BUILD_NOT_CONFIRMED: ' || v_build
      when r_case ->> 'why' is not null then r_case ->> 'why'
      when exists (select 1 from pipeline.mapping_module_state m where m.provider_id = p_provider and m.module = p_module and m.active_version = p_version) then 'ALREADY_ACTIVE'
    end;
  else
  q := coalesce(v.qualification, '{}'::jsonb);
  r := coalesce(q->'against_admitted', q->'against_pilot');
  -- s1672 (COORD-205): the newest saved result of this module (a requalification of the version), when newer than its own qualification
  select x.result, x.reader_build, x.saved_at into r_mq from pipeline.mapping_module_qualifications x
   where x.provider_id = p_provider and x.version = p_version and x.module = p_module order by x.saved_at desc limit 1;
  if r_mq.result is not null and (v.qualified_at is null or r_mq.saved_at > v.qualified_at) then
    q := jsonb_build_object('reader_build', r_mq.reader_build, 'bound_at', r_mq.saved_at,
                            case when r_mq.result->>'baseline' = 'pilot' then 'against_pilot' else 'against_admitted' end, r_mq.result);
    r := r_mq.result;
  end if;
  if r->>'baseline' = 'sample_only' and jsonb_typeof(r->'row_rule'->p_module) = 'object' then  -- s1763 (COORD-339): the module's proven rows
    v_agree := (r->'row_rule'->p_module->>'ok')::numeric
               / nullif((r->'row_rule'->p_module->>'ok')::numeric + (r->'row_rule'->p_module->>'contradicting')::numeric, 0);
    v_cov := least(1, (r->'row_rule'->p_module->>'ok')::numeric / nullif((r->'row_rule'->p_module->>'min_ok_rows')::numeric, 0));
  elsif p_module = 'fees' then
    v_agree := (r->>'fee_agree')::numeric / nullif((r->>'fee_agree')::numeric + coalesce((r->>'fee_disagree')::numeric, 0) + coalesce((r->>'fee_period_disagree')::numeric, 0), 0);
    v_cov := least(1, (r->>'fee_agree')::numeric / nullif((r->>'fee_pilot_read')::numeric, 0));  -- s1658: never above 1
  elsif r->>'baseline' = 'sample_only' then  -- s1658 (C81): first-write intakes on a checked sample
    v_agree := (r->>'sample_ok')::numeric / nullif((r->>'sample_rows')::numeric, 0);
    v_cov := least(1, (r->>'intake_pages_with_rows')::numeric / nullif((r->>'intake_pages_read')::numeric, 0));
  elsif r->>'baseline' = 'admitted_subset' then  -- s1653 (C75): admitted ⊆ mapping
    v_agree := (r->'subset'->>'matched_rows')::numeric / nullif((r->'subset'->>'admitted_rows')::numeric, 0);
    v_cov := least(1, ((r->'subset'->>'pages_admitted')::numeric - coalesce((r->'subset'->>'pages_admitted_mapping_none')::numeric, 0)) / nullif((r->'subset'->>'pages_admitted')::numeric, 0));
  else
    v_agree := (r->>'intake_agree')::numeric / nullif((r->>'intake_compared')::numeric, 0);
    v_cov := least(1, ((r->>'intake_compared')::numeric - coalesce((r->>'intake_pilot_only')::numeric, 0)) / nullif((r->>'intake_compared')::numeric, 0));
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
    when r ? 'modules_passed' and not (r->'modules_passed' ? p_module) then 'MODULE_NOT_PASSED'  -- s1656: the qualification passed the other module only
    when p_module = 'intakes' and r->>'baseline' in ('admitted_subset', 'sample_only') and jsonb_typeof(r->'row_rule'->'intakes') is distinct from 'object' and exists (select 1 from jsonb_array_elements(coalesce(r->'sample', '[]'::jsonb)) s where s->>'verdict' = 'no_page_text') then 'SAMPLE_PENDING'
    when p_module = 'intakes' and r->>'baseline' in ('admitted_subset', 'sample_only') and jsonb_typeof(r->'row_rule'->'intakes') is distinct from 'object' and exists (select 1 from jsonb_array_elements(coalesce(r->'sample', '[]'::jsonb)) s where s->>'verdict' not in ('ok', 'ok_calendar')) then 'SAMPLE_CHECK_FAILED'
    when v_agree is null or v_agree < v_min_agree then 'AGREEMENT_BELOW: ' || coalesce(round(v_agree, 4)::text, 'none') || ' < ' || v_min_agree
    when v_cov is null or v_cov < v_min_cov then 'COVERAGE_BELOW: ' || coalesce(round(v_cov, 4)::text, 'none') || ' < ' || v_min_cov
    when exists (select 1 from pipeline.mapping_module_state m where m.provider_id = p_provider and m.module = p_module and m.active_version = p_version) then 'ALREADY_ACTIVE'
  end;
  end if;
  if v_why is not null then
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('mapping', 'mapping_module_activate_service_v1', p_provider::text || ':' || p_module || ':v' || p_version,
            jsonb_build_object('actor', p_actor_label, 'activated', false, 'refused', v_why, 'reason', btrim(p_reason)) || v_figs, null);
    return jsonb_build_object('activated', false, 'refused', v_why) || v_figs;
  end if;
  -- activate, as security.mapping_module_activate_v1 does, with the legacy adapter switched off for the field in the same step (D18)
  v_field := security.mapping_module_field_v1(p_module);
  perform 1 from catalogue.providers where id = p_provider for update;  -- one activation of a university at a time
  select * into a from pipeline.uni_adapters where provider_id = p_provider for update;
  if v_field is not null and coalesce(a.admit, false) and v_field = any (coalesce(a.admit_fields, '{}')) then
    update pipeline.uni_adapters set admit_fields = array_remove(admit_fields, v_field), admit_reason = 'D56 ' || p_module || ' mapping v' || p_version || ' (' || p_actor_label || '): ' || btrim(p_reason),
                                     admit_changed_at = now(), updated_at = now() where provider_id = p_provider;
    v_off := array[v_field];
  end if;
  select active_version into v_prev from pipeline.mapping_module_state where provider_id = p_provider and module = p_module for update;
  insert into pipeline.mapping_module_state (provider_id, module, active_version) values (p_provider, p_module, p_version)
  on conflict (provider_id, module) do update set active_version = excluded.active_version, updated_at = now();
  insert into pipeline.mapping_module_activations (provider_id, module, action, version, previous_version, legacy_switched_off, actor, actor_label, reason)
  values (p_provider, p_module, 'activate', p_version, v_prev, v_off, null, p_actor_label, btrim(p_reason));
  v_out := jsonb_build_object('activated', true, 'module', p_module, 'version', p_version, 'previous_version', v_prev, 'legacy_switched_off', to_jsonb(v_off),
                              'mapping_version', security.mapping_module_sync_v1(p_provider)) || v_figs;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('mapping', 'mapping_module_activate_service_v1', p_provider::text || ':' || p_module || ':v' || p_version,
          jsonb_build_object('actor', p_actor_label, 'reason', btrim(p_reason)) || v_out, null);
  return v_out;
end $function$
