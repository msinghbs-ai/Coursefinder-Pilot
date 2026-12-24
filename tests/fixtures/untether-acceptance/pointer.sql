-- The active mapping-version pointer of each field (pipeline.mapping_module_state) with its live switch and roll-back routes, on top of writer.sql.
-- Stand-ins: the signed-in user (auth.uid, auth.role); and the case-results switch, which answers "not a cases qualification" so the live
-- agreement-figures path judges the version.
create schema auth;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('fx.user', true), '')::uuid $$;
create function auth.role() returns text language sql stable as $$ select 'service_role' $$;
create function security.mapping_case_switch_v1(uuid, text, integer, text, timestamptz) returns jsonb language sql as $$ select '{"applies": false}'::jsonb $$;
create trigger mapping_module_activations_immutable before delete or update on pipeline.mapping_module_activations for each row execute function security.mdg_immutable_trg_v1();
insert into security.roles (code, name, rank, status) values ('fixture_admin', 'Fixture admin', 6, 'active');
insert into security.user_roles (user_id, role_code) values (fx.id('admin'), 'fixture_admin');
select set_config('fx.user', fx.id('admin')::text, false);
insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value) values ('pipeline', 'cycle.intended_reader_build', 'fixture', 'text', '"aaaaaaaaaaaa"');
insert into pipeline.reader_build_confirmations (build, reason, confirmed_by, confirmed_at) values ('aaaaaaaaaaaa', 'fixture', 'fixture', now() - interval '1 hour');

-- a mapping version: its state, its start date block and the start date rules it carries; "agree" of 10 compared rows in its qualification
create function fx.version(p text, v int, state text, block jsonb, rules jsonb, agree int default 10) returns void language sql as $$
  insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, reason, qualified_at, qualification)
  values (fx.id(p), v, jsonb_build_object('intakes', block, 'fee', '{"same": true}'::jsonb, 'rules', jsonb_build_object('intakes', rules)), state, 'fixture',
    case when state <> 'draft' then now() end, case when state <> 'draft' then jsonb_build_object('reader_build', 'aaaaaaaaaaaa', 'bound_at', now(),
      'against_admitted', jsonb_build_object('baseline', 'admitted', 'intake_agree', agree, 'intake_compared', 10, 'intake_pilot_only', 0)) else '{}' end) $$;
create function fx.job_version(j text, p text, v int) returns void language sql as $$
  update pipeline.reader_job_manifests set mappings = jsonb_build_array(jsonb_build_object('provider_id', fx.id(p), 'mapping_version', v)) where job_id = fx.id(j) $$;
create function fx.pointer(p text, m text) returns text language sql stable as $$
  select coalesce(max(active_version)::text, 'none') from pipeline.mapping_module_state where provider_id = fx.id(p) and module = m $$;
create function fx.switch(p text, m text, v int) returns jsonb language sql as $$ select security.mapping_module_activate_service_v1(fx.id(p), m, v, 'fixture') $$;
create function fx.err(q text) returns text language plpgsql as $$
declare r text; begin execute q into r; return r; exception when others then return split_part(sqlerrm, ':', 1); end $$;
