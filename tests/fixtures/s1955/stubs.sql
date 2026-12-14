-- Guards: Engine-AdmissionDecisionConsolidation and Engine-NoDecisionRequeue (Platform Admin, 14 Dec 2026, PC-V73-20261214-25 and -26).
-- CF-247 s1955 fixture: the smallest schema the fast-path admission tick (security.admit_ready_tick_v1), its settlement and the diagnosis read,
-- with stubs for everything they call outside this release. Isolated PostgreSQL only; no Supabase project, network or AI.
do $r$ begin
  if not exists (select from pg_roles where rolname = 'anon') then create role anon; end if;
  if not exists (select from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
  if not exists (select from pg_roles where rolname = 'service_role') then create role service_role; end if;
end $r$;
create schema security; create schema pipeline; create schema catalogue; create schema ref; create schema auth; create schema fixture;

-- reference rows
create table ref.countries (id integer primary key, iso_alpha2 text);
create table ref.provider_types (id integer primary key, code text);
create table catalogue.providers (id uuid primary key, lifecycle_status text, country_id integer, provider_type_id integer);
create table catalogue.courses (id uuid primary key, provider_id uuid, lifecycle_status text, course_code text, open_to_international boolean default true);
create table catalogue.course_registrations (course_id uuid, scheme text, registration_code text);

-- settings
create table pipeline.platform_toolset_settings (toolset_key text, key text, label text, help text, kind text, value jsonb, min_value numeric, max_value numeric,
  unit text, sort integer, section text, used_by text, reason text, updated_at timestamptz default now(), primary key (toolset_key, key));
create function security.pipeline_num_v1(p_key text, p_default numeric) returns numeric language sql stable set search_path = '' as $f$
  select coalesce((select (s.value #>> '{}')::numeric from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = p_key), p_default) $f$;
create function security.toolset_setting(p_toolset text, p_key text) returns jsonb language sql stable set search_path = '' as $f$
  select case when p_key = 'd74.countries' then '["AU"]'::jsonb end $f$;
create function security.d74_reporting_year_v1() returns integer language sql stable as $f$ select 2027 $f$;

-- validator qualification (unchanged by this release)
create table pipeline.pilot_write_validator_qualifications (id bigserial primary key, validator_md5 text, verdict text);
insert into pipeline.pilot_write_validator_qualifications (validator_md5, verdict) values ('fixture-validator', 'pass');
create function security.pilot_write_validator_md5_v1() returns text language sql stable as $f$ select 'fixture-validator' $f$;

-- the queue and the writer's records
create table pipeline.admit_ready_runs (id bigserial primary key, started_at timestamptz, ms integer, validated integer, woken integer, resolved integer,
  parked integer, jobs integer, deferred_time integer, claimed integer, written integer, waiting_passed integer, fields jsonb);
create table pipeline.admit_ready_items (
  id bigserial primary key, provider_id uuid not null, job_id uuid not null, field text not null check (field in ('fees', 'english', 'intakes')),
  reporting_year integer not null, evidence_id uuid not null, source text not null check (source in ('candidate', 'proved_row')), source_row_id bigint not null,
  ordinal integer, course_id uuid, course_checked boolean not null default false, backfilled boolean not null default false, proof_at timestamptz not null default now(),
  queued_at timestamptz not null default clock_timestamp(),
  state text not null default 'ready' check (state in ('ready', 'claimed', 'waiting_proof', 'written', 'held', 'judged', 'already_filled', 'not_lacking')),
  reason text, attempts integer not null default 0, next_at timestamptz, run_id bigint, selected_at timestamptz, batch_id uuid, row_number bigint, quote text,
  receipt_id bigint, receipt_at timestamptz, checked_at timestamptz, updated_at timestamptz not null default now(),
  receipt_ids bigint[], settled_by text, offers integer not null default 0, unique (source, source_row_id));
create table pipeline.d74_field_batches (id uuid primary key default gen_random_uuid(), provider_id uuid not null, job_id uuid not null, field text not null,
  reporting_year integer not null, state text not null default 'done', created_at timestamptz not null default now(), last_readback_at timestamptz);
create table pipeline.d74_row_dispositions (batch_id uuid not null references pipeline.d74_field_batches(id), evidence_id uuid not null, row_number bigint not null,
  course_id uuid, quote text, sha256 text, reason text not null, receipt_id bigint unique, proof_ok boolean not null default true, primary key (batch_id, evidence_id, row_number));
create table pipeline.d74_row_judgements (provider_id uuid, field text, reporting_year integer, evidence_id uuid, row_number bigint, judgement_key text, reason text, judged_at timestamptz);
create table pipeline.d74_proof_claims (job_id uuid, field text, reporting_year integer, state text);
create table pipeline.reader_job_item_results (job_id uuid, evidence_id uuid, status text, output jsonb, route text, evidence_sha256 text, recorded_at timestamptz default now());
create table pipeline.coverage_course_pages (evidence_id uuid, status text, course_id uuid, provider_id uuid);
create table pipeline.admit_ready_job_timings (job_id uuid, field text, reporting_year integer, last_ms integer, max_ms integer, runs integer not null default 1,
  last_at timestamptz default now(), primary key (job_id, field, reporting_year));
create table pipeline.admission_reason_catalogue (reason text primary key, stage text not null, class text not null, owner text not null, explanation text not null,
  retry_condition text not null, updated_at timestamptz not null default now());
insert into pipeline.admission_reason_catalogue values ('NO_ROW_OFFERED', 'offer', 'no_offer', 'S1-Build', 'fixture', 'fixture', now());
create table pipeline.component_register (kind text, name text, layer text, area text, purpose text, status text, replaces text[], replaced_by text, introduced_in text,
  retire_after date, usage jsonb, note text, registered_at timestamptz, updated_at timestamptz, primary key (kind, name));

-- fixture controls: which course fields are held, the remaining run time, and what the writer does on each call
create table fixture.filled (course_id uuid, field text);
create table fixture.clock (left_s numeric);
insert into fixture.clock values (null);
create table fixture.writer_plan (job_id uuid, seq integer, result jsonb, decisions jsonb default '[]'::jsonb, used boolean default false, primary key (job_id, seq));
create table fixture.writer_rows (job_id uuid, evidence_id uuid, row_number bigint, course_id uuid, reason text);
create table fixture.writer_calls (at timestamptz default clock_timestamp(), job_id uuid, field text, result jsonb);
create table fixture.proofs_fail (on_ boolean);
create table fixture.whoami (uid uuid, rank integer);
insert into fixture.whoami values ('00000000-0000-0000-0000-0000000000aa', 6);

create function security.d74_validate_pending_v1(p_batch uuid, p_n integer) returns void language sql as $f$ select $f$;
create function security.d74_judgement_key_v1(uuid, uuid, text, integer, uuid, bigint, uuid, text) returns text language sql stable as $f$ select 'fixture-key' $f$;
create function security.admit_field_missing_v1(p_course uuid, p_field text, p_year integer) returns boolean language sql stable set search_path = '' as $f$
  select not exists (select from fixture.filled f where f.course_id = p_course and f.field = p_field) $f$;
create function security.d74_write_stop_v1(uuid, text, integer) returns text language sql stable as $f$ select null::text $f$;
create function security.engine_pick_ok_v1(uuid) returns boolean language sql stable as $f$ select true $f$;
create function security.run_remaining_seconds_v1() returns numeric language sql stable set search_path = '' as $f$ select left_s from fixture.clock $f$;
create function security.admit_job_expected_seconds_v1(uuid, text, integer) returns numeric language sql stable as $f$ select 1::numeric $f$;
create function auth.uid() returns uuid language sql stable set search_path = '' as $f$ select uid from fixture.whoami $f$;
create function security.current_role_rank() returns integer language sql stable set search_path = '' as $f$ select rank from fixture.whoami $f$;

-- the writer: each call takes the job's next planned result, writes its planned decisions (one batch) and returns as the D74 dispatcher does
create function security.d74_job_batches_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_limit integer, p_cutoff timestamptz)
returns jsonb language plpgsql set search_path = '' as $f$
declare p record; b uuid; r jsonb;
begin
  select * into p from fixture.writer_plan w where w.job_id = p_job and not w.used order by w.seq limit 1;
  if not found then r := jsonb_build_object('state', 'done', 'reason', 'NO_STRUCTURED_INTAKE_ROWS', 'batches', 0, 'batch_ids', '[]'::jsonb);
  else
    update fixture.writer_plan set used = true where (job_id, seq) = (p.job_id, p.seq);
    if p.result ? 'raise' then raise exception 'fixture writer failure'; end if;
    if p.result ? 'sleep' then perform pg_sleep((p.result->>'sleep')::numeric); p.result := p.result - 'sleep'; end if;
    if jsonb_array_length(p.decisions) > 0 then
      insert into pipeline.d74_field_batches (provider_id, job_id, field, reporting_year) values (p_provider, p_job, p_field, p_year) returning id into b;
      insert into pipeline.d74_row_dispositions (batch_id, evidence_id, row_number, course_id, reason, receipt_id)
      select b, (d->>'e')::uuid, (d->>'n')::bigint, (d->>'c')::uuid, d->>'r', (d->>'receipt')::bigint from jsonb_array_elements(p.decisions) d;
      r := p.result || jsonb_build_object('batches', 1, 'batch_ids', jsonb_build_array(b));
    else r := p.result || jsonb_build_object('batches', 0, 'batch_ids', '[]'::jsonb); end if;
  end if;
  insert into fixture.writer_calls (job_id, field, result) values (p_job, p_field, r);
  return r;
end $f$;

-- the writer's input for the diagnosis and the current-row check
create function security.d74_intake_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
language plpgsql stable set search_path = '' as $f$
begin
  if exists (select from fixture.proofs_fail where on_) then raise exception 'fixture: writer input unreadable'; end if;
  return query select w.evidence_id, w.row_number, w.course_id, null::uuid, null::date, null::text, 'fixture quote'::text, null::text, w.reason
                 from fixture.writer_rows w where w.job_id = p_job;
end $f$;
-- the page function's body holds the writer's exact match text (the s1955 guard requires it once); the stub returns the job's pages
create function security.d74_course_pages_v1(p_provider uuid, p_job uuid)
returns table(evidence_id uuid, output jsonb, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed text, course_id uuid, bound boolean)
language sql stable security definer set search_path = '' as $pages$
  /* the writer's copy of the exact match, as security.d74_course_pages_v1 holds it live (s1737):
      with printed_code as materialized (
        select distinct c.id course_id from catalogue.course_registrations cr
        join catalogue.courses c on c.id=cr.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
        where lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=upper(result.output->>'cricos')
      ), candidates as ( */
  select distinct w.evidence_id, null::jsonb, null::text, null::text, null::text, null::text, null::text, w.course_id, true from fixture.writer_rows w where w.job_id = p_job
$pages$;
