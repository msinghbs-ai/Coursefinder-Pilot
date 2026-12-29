-- CF-247 s2277 fixture: only what security.course_identity_outcome_v2 reads, on a scratch database. Invented university, courses and codes.
create schema security; create schema pipeline; create schema catalogue; create schema ref;
create table ref.countries(id uuid, iso_alpha2 text); create table ref.registration_schemes(scheme text, kind text, status text, country_code text); create table ref.course_code_schemes(scheme text, printed boolean);
create table catalogue.providers(id uuid, country_id uuid);
create table catalogue.courses(id uuid, provider_id uuid, lifecycle_status text default 'active', canonical_title text);
create table catalogue.course_registrations(course_id uuid, scheme text, status text default 'active', registration_code text);
create table catalogue.course_identifiers(course_id uuid, provider_id uuid, scheme text, identifier text);
create table pipeline.evidence_artifacts(id uuid, content_hash text, entity_id uuid, metadata jsonb, source_url text, storage_path text);
create table pipeline.reader_job_results(evidence_id uuid, route text, status text, evidence_sha256 text, reader_version text, output jsonb, recorded_at timestamptz default clock_timestamp());
create table pipeline.reader_job_items(evidence_id uuid, route text, result_reader_version text, fenced boolean);
create table pipeline.reader_rule_keys(field text, rule_key text, label text, help text, value_kind text, allowed jsonb, min_items int, unit text, used_by text, shown boolean, sort int, change_ref text, primary key (field, rule_key));
create table pipeline.reader_rules(field text, rule_key text, value jsonb);
create function pipeline.evidence_provider_v1(uuid, jsonb, uuid) returns uuid language sql as 'select $1';
create function security.reader_rule_v1(uuid, text, text, jsonb) returns jsonb language sql stable as 'select coalesce((select value from pipeline.reader_rules where field = $2 and rule_key = $3), $4)';
create function security.course_identity_title_key_v1(text) returns text language sql immutable as $$ select regexp_replace(lower($1), '[^a-z0-9]+', '', 'g') $$;
create function security.identity_title_strip_v1(text, jsonb) returns text language sql immutable as 'select $1';
