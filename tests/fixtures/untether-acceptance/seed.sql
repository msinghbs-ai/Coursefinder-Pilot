-- Invented rows for the acceptance cases. No name, address, code or date here belongs to a real university: every id is an md5 of a short key,
-- registration codes are built from a counter, and the reporting year is two years ahead of the clock so no case expires.
create schema fx;
create sequence fx.code start 900001;
create function fx.id(k text) returns uuid language sql immutable as $$ select md5('fx:' || k)::uuid $$;
create function fx.sha(k text) returns text language sql immutable as $$ select md5(k) || md5('2' || k) $$;
create function fx.yr() returns int language sql stable as $$ select extract(year from now())::int + 2 $$;
create function fx.d(m int, d int) returns date language sql stable as $$ select make_date(fx.yr(), m, d) $$;
create function fx.say(d date) returns text language sql immutable as $$ select to_char(d, 'FMDD FMMonth YYYY') $$;

create function fx.provider(k text) returns uuid language plpgsql as $$
begin
  insert into ref.countries (id, iso_alpha2, iso_alpha3, name) values (fx.id('country'), 'AU', 'AUS', 'Fixture country') on conflict do nothing;
  insert into pipeline.coverage_admission_countries (country_id, currency_code, identities, approved_ref) values (fx.id('country'), 'AUD',
    '{"tuition": ["cricos_code", "adapter_code", "manual"], "intakes": ["adapter_code", "cricos_code", "exact_title", "manual"]}', 'fixture') on conflict do nothing;
  insert into ref.provider_types (id, code, name) values (fx.id('type'), 'university', 'University') on conflict do nothing;
  -- s2224 (Identity-EveryCountry): the fixture country's course register, and the provider types the D74 page proofs read (the setting's value)
  insert into ref.registration_schemes (scheme, kind, country_code, authority, label) values ('cricos', 'course_registration', 'AU', 'Fixture authority', 'Fixture course code') on conflict do nothing;
  insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value) values ('pipeline', 'd74.proof_provider_types', 'Fixture', 'list', '["university", "university_college"]'::jsonb) on conflict do nothing;
  insert into catalogue.providers (id, stable_key, canonical_name, country_id, provider_type_id, website)
  values (fx.id(k), 'fx-' || k, 'Fixture provider ' || k, fx.id('country'), fx.id('type'), 'https://' || k || '.example.test');
  insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, reason) values (fx.id(k), 1, '{}', 'active', 'fixture');
  insert into pipeline.mapping_module_state (provider_id, module, active_version) values (fx.id(k), 'intakes', 1), (fx.id(k), 'fees', 1);
  return fx.id(k);
end $$;

-- a course with one registration and one official link; its own code is its key in capitals
create function fx.course(p text, k text, title text, level text default 'fixture_level', lifecycle text default 'active') returns uuid language plpgsql as $$
begin
  insert into ref.study_levels (id, code, name) values (fx.id('level' || level), level, level) on conflict do nothing;
  insert into catalogue.courses (id, stable_key, provider_id, canonical_title, course_code, study_level_id, lifecycle_status)
  values (fx.id(k), 'fx-' || k, fx.id(p), title, upper(k), fx.id('level' || level), lifecycle);
  insert into catalogue.course_registrations (course_id, scheme, registration_code) values (fx.id(k), 'cricos', nextval('fx.code') || 'X');
  insert into catalogue.course_links (course_id, link_type, url, is_primary) values (fx.id(k), 'official_course', 'https://' || p || '.example.test/courses/' || k, true);
  return fx.id(k);
end $$;

create function fx.reg(k text) returns text language sql stable as $$ select registration_code from catalogue.course_registrations where course_id = fx.id(k) $$;

-- a finished fields_v1 job of the provider
create function fx.job(p text, j text) returns uuid language plpgsql as $$
begin
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, items_done, state, requested_by, reason, finished_at)
  values (fx.id(j), 'fields_v1', 'fx-reader', 'fx', 1, 1, 'done', 'fixture', 'fixture', now());
  insert into pipeline.reader_job_manifests (job_id, route, domains, reader_version, mappings, items, items_count, settings_json_sha256)
  values (fx.id(j), 'fields_v1', '{}', 'fx-reader', jsonb_build_array(jsonb_build_object('provider_id', fx.id(p), 'mapping_version', 1)), '[]', 1, 'fx');
  return fx.id(j);
end $$;

-- a stored page with its text reading and, when p_out is given, its fields reading in job j
create function fx.page(k text, entity uuid, url text, body text, j text default null, p_out jsonb default null) returns uuid language plpgsql as $$
begin
  insert into pipeline.evidence_artifacts (id, entity_id, evidence_type, source_url, storage_path, content_hash) values (fx.id(k), entity, 'page', url, 'fx/' || k, fx.sha(k));
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256)
  values (fx.id(k), 'page_text_v1', 'fx-reader', fx.id('text-' || k), 'ok', jsonb_build_object('text', body), fx.sha(k));
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, fenced) values (fx.id('text-' || k), fx.id(k), 'page_text_v1', 'fx-reader', 'new', 'ok', true);
  if p_out is not null then
    insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256)
    values (fx.id(k), 'fields_v1', 'fx-reader', fx.id(j), 'ok', p_out, fx.sha(k));
    insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, fenced) values (fx.id(j), fx.id(k), 'fields_v1', 'fx-reader', 'new', 'ok', true);
  end if;
  return fx.id(k);
end $$;

-- one active reader rule (provider scope when p is given, else global), replacing the active one
create function fx.rule(p text, f text, key text, v jsonb) returns void language plpgsql as $$
begin
  update pipeline.reader_rules set state = 'retired', retired_at = now()
   where state = 'active' and field = f and rule_key = key and provider_id is not distinct from case when p is not null then fx.id(p) end;
  if v is not null then insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason)
    values (case when p is null then 'global' else 'provider' end, case when p is not null then fx.id(p) end, f, key, v, 'fixture'); end if;
end $$;

-- one checked step: prints "ok <step>" or fails the run with what was found
create function fx.is(step text, got text, want text) returns text language plpgsql as $$
begin
  if got is distinct from want then raise exception '%: got %, want %', step, coalesce(got, 'null'), coalesce(want, 'null'); end if;
  return 'ok ' || step;
end $$;

select fx.rule(null, 'intakes', 'date_formats', '["FMDD FMMonth YYYY"]'), fx.rule(null, 'intakes', 'year_sources', '["quote"]'),
  fx.rule(null, 'intakes', 'on_filled', '"supersede_if_differs"'), fx.rule(null, 'all', 'domestic_view_patterns', '["[?&]view=home(&|$)"]');

-- a second real session on this same scratch cluster, for contention
create extension dblink;
select dblink_connect('other', format('host=%s dbname=%s user=%s', current_setting('unix_socket_directories'), current_database(), current_user));
-- runs one statement in the second session and returns its first value
create function fx.other(q text) returns text language sql as $$ select x from dblink('other', q) t(x text) limit 1 $$;
create function fx.other_do(q text) returns text language sql as $$ select dblink_exec('other', q) $$;
