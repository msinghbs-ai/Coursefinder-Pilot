-- CF-247 s2269: stand-in tables and functions for the chain spec (a scratch database only, never a Supabase project). Invented; each answers only what the chain asks.
do $$ begin create role anon; exception when others then null; end $$; do $$ begin create role authenticated; exception when others then null; end $$; do $$ begin create role service_role; exception when others then null; end $$;
create schema security; create schema pipeline; create schema catalogue; create schema ref; create schema auth;
create function auth.role() returns text language sql as 'select ''service_role''::text'; create function auth.uid() returns uuid language sql as 'select null::uuid';
create table ref.countries(id uuid default gen_random_uuid(), iso_alpha2 text); insert into ref.countries(iso_alpha2) values('AA'),('BB'); create table ref.study_levels(id uuid, name text);
create table catalogue.courses(id uuid primary key, provider_id uuid, course_code text, canonical_title text, stable_key text, study_level_id uuid, lifecycle_status text default 'active');
create table pipeline.coverage_course_pages(course_id uuid, evidence_id uuid, status text default 'bound', bound_at timestamptz default now(), provider_id uuid);
create table pipeline.evidence_artifacts(id uuid primary key, entity_id uuid, source_url text, content_hash text, storage_path text default 'x', valid_to timestamptz, captured_at timestamptz default now(), created_at timestamptz default now());
create table pipeline.reader_job_results(evidence_id uuid, route text, job_id uuid default gen_random_uuid(), status text default 'ok', output jsonb, recorded_at timestamptz default now(), evidence_sha256 text);
create table pipeline.manual_locks(entity text, entity_id uuid, field text); create table pipeline.reader_rules(p uuid, v jsonb);
create table pipeline.admin_control_events(id bigserial, area text, action text, target text, detail jsonb, actor uuid);
create table pipeline.untether_op_answers(operation text, copy_digest text, registration text, rule_set_version text, reader_build text, evidence_id uuid, answer jsonb);
create table catalogue.provider_entry_matrix(id uuid default gen_random_uuid(), provider_id uuid, course_id uuid, course_label text, matrix_kind text, level_label text, study_level_id uuid, country_id uuid, country_code text, qualification_name text, min_grade text, min_value numeric, grade_scale text, conditions jsonb, audience text, edition text, intake_year int, quote text, source_url text, evidence_id uuid, content_hash text, confidence numeric, as_at date, status text, provenance jsonb, withdrawal_reason text);
create function security.reader_rule_v1(p uuid, f text, k text, d jsonb) returns jsonb language sql stable as 'select coalesce((select v from pipeline.reader_rules r where r.p=$1), $4)';
create function security.provider_page_host_v1(uuid,text) returns text language sql as 'select ''own''::text'; create function security.d74_domestic_course_url_v2(uuid,text) returns boolean language sql as 'select false';
create function security.course_identity_v2(p uuid, e uuid) returns table(course_id uuid) language sql stable as 'select c.id from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id=c.id where g.evidence_id=$2 and c.canonical_title<>''sibling''';
create function security.page_audience_outcome_v1(uuid,uuid) returns jsonb language sql as 'select null::jsonb'; create function security.page_text_complete_v1(uuid,text) returns boolean language sql as 'select true';
create function security.d74_reporting_year_v1() returns int language sql as 'select 2027'; create function security.reader_build_intended_v1() returns jsonb language sql as 'select ''{"build":"b1"}''::jsonb';
create function security.pipeline_num_v1(text,numeric) returns numeric language sql as 'select $2'; create function security.gdam_publish_v1(uuid[],text,text) returns jsonb language sql as 'select ''{}''::jsonb';
create function security.entry_resolve_v1(uuid,text) returns jsonb language sql as 'select ''{"step":"3"}''::jsonb';
create function security.entry_resolve_v3(c uuid, cc text) returns jsonb language sql stable as 'select jsonb_build_object(''rows'', coalesce(jsonb_agg(jsonb_build_object(''qualification'',qualification_name,''min_grade'',min_grade,''scale'',grade_scale)),''[]'')) from catalogue.provider_entry_matrix where course_id=$1 and country_code=$2 and status=''active''';
create function public.website_v3_course(k text, cc text) returns jsonb language sql stable as 'select security.entry_resolve_v3((select id from catalogue.courses where stable_key=$1),$2)'; create function public.zoho_v3_course(k text, cc text) returns jsonb language sql stable as 'select public.website_v3_course($1,$2)';
create function security.untether_op_version_v1(p_operation text) returns int language sql as $f$select case p_operation when 'x' then 1 end$f$; create function security.untether_op_field_v1(p_operation text) returns text language sql as $f$select case p_operation when 'x' then 'y' end$f$;
create function security.untether_op_cases_v1(p_operation text, p_provider uuid) returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb) language plpgsql as $f$
begin
  case p_operation
    when 'x' then return;
  end case;
end $f$;
create function security.untether_op_shape_v1(p_operation text, p_answer jsonb) returns jsonb language sql as $f$select case p_operation when 'x' then null::jsonb end$f$; create function security.untether_op_reads_rows_v1(p_operation text, p_reading jsonb) returns boolean language sql as $f$select coalesce(case p_operation when 'x' then true end, false)$f$;
