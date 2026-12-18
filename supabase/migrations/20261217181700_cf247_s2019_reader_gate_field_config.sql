-- CF-247 s2019: Engine-ReaderGateMaintenance and UI-ReaderGateMaintenance (Platform Admin approval by name, admin PR 3498); Platform Admin P0
-- PC-V743-CONFIG-FIRST item 8: "Pilot Admin exposes effective reader and gate configurations, inherited defaults, draft versions, qualification,
-- failed comparisons, activation and rollback". One read for one university and one course field:
--   * effective: security.field_effective_config_v1 (the module's active mapping content and the field's D74 rules fingerprint, s2015);
--   * versions: every mapping version of the university with its state, whether its content equals the active one, and its module qualifications;
--   * rules: every registered rule key the field reads, its effective value and the layer it comes from (university, active mapping, country, platform
--     default, none), so inherited defaults are visible;
--   * failed comparisons: the latest D74 refusal reasons of the field and the gap controller's open keys by first failed stage;
--   * recovery: the field's read contracts by state and reason (seeded from a verified equivalent receipt, isolated, read);
--   * activations and rollbacks of the module (pipeline.mapping_module_activations).
-- Read only. No job, schedule, spend or catalogue value.
-- Replaces: nothing
-- Retires: nothing

create or replace function security.reader_gate_field_config_v1(p_provider uuid, p_field text, p_year integer default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2019: the effective reader and gate configuration of one university's course field, its inheritance, versions and recovery
declare v_year int := coalesce(p_year, extract(year from (now() at time zone 'Australia/Melbourne'))::int
                                       + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int);
  v_cfg jsonb; v_mod text; v_rf text[]; v_active int; v_country text;
begin
  if p_provider is null or p_field is null then return null; end if;
  select l.module, l.rule_fields into v_mod, v_rf from security.maintenance_field_lineage_v1(p_field) l;
  v_cfg := security.field_effective_config_v1(p_provider, p_field, v_year);
  v_active := (v_cfg->>'version')::int;
  select c.iso_alpha2 into v_country from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = p_provider;
  return jsonb_build_object(
    'provider_id', p_provider, 'field', p_field, 'year', v_year, 'module', coalesce(v_cfg->>'module', v_mod), 'rule_fields', to_jsonb(v_rf),
    'effective', v_cfg,
    'versions', coalesce((
      select jsonb_agg(jsonb_build_object('version', v.version, 'state', v.state, 'created_at', v.created_at, 'qualified_at', v.qualified_at,
               'content_sha', encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex'),
               'same_content_as_active', encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') = v_cfg->>'content_sha',
               'active_for', (select jsonb_agg(s.module order by s.module) from pipeline.mapping_module_state s where s.provider_id = v.provider_id and s.active_version = v.version),
               'qualifications', (select jsonb_agg(jsonb_build_object('module', q.module, 'baseline', q.baseline, 'reader_build', q.reader_build, 'saved_at', q.saved_at,
                                                                      'saved_by', q.saved_by, 'verdict', coalesce(q.result->>'verdict', q.result->>'outcome')) order by q.saved_at desc)
                                    from pipeline.mapping_module_qualifications q where q.provider_id = v.provider_id and q.version = v.version))
             order by v.version desc)
        from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and (v.version >= coalesce(v_active, 0) or v.state in ('active', 'qualified'))), '[]'::jsonb),
    'rules', coalesce((
      select jsonb_agg(jsonb_build_object('field', k.field, 'key', k.rule_key, 'label', k.label, 'value', z.val, 'source', z.src) order by k.field, k.sort, k.rule_key)
        from pipeline.reader_rule_keys k
        cross join lateral (
          select case when pr.value is not null then pr.value when mr.v is not null then mr.v when cr.v is not null then cr.v when gr.value is not null then gr.value end val,
                 case when pr.value is not null then 'university' when mr.v is not null then 'active mapping' when cr.v is not null then 'country'
                      when gr.value is not null then 'platform default' else 'none' end src
            from (select 1) one
            left join pipeline.reader_rules pr on pr.scope = 'provider' and pr.provider_id = p_provider and pr.field = k.field and pr.rule_key = k.rule_key and pr.state = 'active'
            left join lateral (select security.d74_active_mapping_v1(p_provider, x.module) -> 'rules' -> k.field -> k.rule_key v
                                 from unnest(case k.field when 'all' then array['fees', 'intakes', 'english'] else array[k.field] end) with ordinality x(module, o)
                                where k.field in ('fees', 'intakes', 'english', 'all')
                                  and security.d74_active_mapping_v1(p_provider, x.module) -> 'rules' -> k.field ? k.rule_key order by x.o limit 1) mr on true
            left join lateral (select security.reader_rule_country_v1(p_provider, k.field, k.rule_key) v) cr on true
            left join pipeline.reader_rules gr on gr.scope = 'global' and gr.field = k.field and gr.rule_key = k.rule_key and gr.state = 'active') z
       where k.field = any (v_rf)), '[]'::jsonb),
    'failed_comparisons', jsonb_build_object(
      'd74', coalesce((select jsonb_agg(jsonb_build_object('reason', x.reason, 'rows', x.n, 'last', x.last) order by x.n desc)
                         from (select j.reason, count(*) n, max(j.judged_at) last from pipeline.d74_row_judgements j
                                where j.provider_id = p_provider and j.field = coalesce(v_cfg->>'d74_field', p_field)
                                  and j.reason <> 'ROW_VERIFIED' group by 1 order by 2 desc limit 12) x), '[]'::jsonb),
      'gap_controller', coalesce((select jsonb_object_agg(x.k, x.n) from (select coalesce(s.outcome_class, s.action) k, count(*) n from pipeline.gap_controller_state s
                                   where s.provider_id = p_provider and s.attribute = p_field and s.reporting_year = v_year and s.resolved_at is null group by 1) x), '{}'::jsonb)),
    'recovery', coalesce((select jsonb_object_agg(x.k, x.n) from (
                  select g.state || coalesce(':' || g.reason, '') k, count(*) n from pipeline.gap_read_receipts g
                   where g.provider_id = p_provider and g.reporting_year = v_year and g.detail->'effective'->>'schema' = 'field-v2'
                     and (g.detail->'effective'->>'field' = p_field or g.mapping_sha256 = v_cfg->>'digest') group by 1) x), '{}'::jsonb),
    'activations', coalesce((select jsonb_agg(jsonb_build_object('action', a.action, 'version', a.version, 'previous_version', a.previous_version, 'at', a.at,
                                                               'by', a.actor_label, 'reason', a.reason) order by a.at desc)
                               from (select * from pipeline.mapping_module_activations a where a.provider_id = p_provider and a.module = coalesce(v_cfg->>'module', v_mod)
                                      order by a.at desc limit 10) a), '[]'::jsonb),
    'computed_at', now());
end $f$;
revoke all on function security.reader_gate_field_config_v1(uuid, text, integer) from public, anon, authenticated;
comment on function security.reader_gate_field_config_v1(uuid, text, integer) is
  'CF-247 s2019: one university field''s effective reader and gate configuration, inherited rule layers, versions, qualification, failed comparisons, recovery and activations.';

create or replace function public.admin_reader_gate_field_config_v1(p_provider uuid, p_field text, p_year integer default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2019: the Admin read; the caller's role is checked (Pipeline Operator or above), not the function owner's
begin
  if not security.maintenance_caller_ok_v1(4) then
    raise exception 'INVALID_INPUT: reader and gate maintenance needs the Pipeline Operator role or above' using errcode = '42501'; end if;
  return security.reader_gate_field_config_v1(p_provider, p_field, p_year);
end $f$;
revoke all on function public.admin_reader_gate_field_config_v1(uuid, text, integer) from public, anon;
grant execute on function public.admin_reader_gate_field_config_v1(uuid, text, integer) to authenticated;
