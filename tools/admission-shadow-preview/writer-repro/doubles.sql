-- TEST DOUBLES ONLY (local, ephemeral database). Minimal tables holding only the columns the verbatim production bodies in real.sql read or
-- write, and stand-ins for the helpers they call. Nothing here is production code. The code under test is real.sql.
create schema if not exists security; create schema if not exists pipeline; create schema if not exists catalogue; create schema if not exists ref;

create table pipeline.admit_ready_items (id bigserial primary key, provider_id uuid, job_id uuid, field text, reporting_year int, evidence_id uuid,
  source text, source_row_id bigint, ordinal bigint, course_id uuid, course_checked boolean default true, state text default 'ready', reason text,
  settled_by text, next_at timestamptz, run_id bigint, checked_at timestamptz, updated_at timestamptz default now(), offers int default 0, attempts int default 0,
  row_number bigint, quote text, backfilled boolean default false, proof_at timestamptz default now(), selected_at timestamptz,
  receipt_ids uuid[], receipt_id uuid, receipt_at timestamptz, batch_id uuid);
create table pipeline.admit_ready_runs (id bigserial primary key, started_at timestamptz, ms int, validated int, woken int, resolved int, parked int,
  jobs int, deferred_time int, claimed int, written int, waiting_passed int, fields jsonb);
create table pipeline.admit_ready_job_timings (job_id uuid, field text, reporting_year int, last_ms int, max_ms int, runs int default 1, last_at timestamptz,
  primary key (job_id, field, reporting_year));
create table pipeline.d74_field_batches (id uuid primary key, provider_id uuid, field text, reporting_year int, state text, created_at timestamptz default clock_timestamp(), last_readback_at timestamptz);
create table pipeline.d74_row_dispositions (batch_id uuid, evidence_id uuid, course_id uuid, row_number bigint, reason text, receipt_id uuid, quote text);
create table pipeline.d74_row_judgements (provider_id uuid, field text, reporting_year int, evidence_id uuid, row_number bigint, reason text, judged_at timestamptz, judgement_key text);
create table pipeline.d74_proof_claims (job_id uuid, field text, reporting_year int, state text);
create table pipeline.pilot_write_validator_qualifications (id bigserial primary key, validator_md5 text, verdict text);
create table pipeline.coverage_course_pages (evidence_id uuid, course_id uuid, status text);
create table pipeline.reader_job_item_results (job_id uuid, evidence_id uuid, status text, output jsonb);
create table pipeline.admit_stage_trace (id bigserial primary key, at timestamptz not null default clock_timestamp(), run_id bigint, kind text not null,
  provider_id uuid, job_id uuid, field text, reporting_year int, detail jsonb not null default '{}'::jsonb);
create table catalogue.courses (id uuid primary key, provider_id uuid, lifecycle_status text);
create table catalogue.course_registrations (course_id uuid, scheme text, registration_code text);
create table ref.countries (id uuid primary key, iso_alpha2 text);
create table ref.provider_types (id uuid primary key, code text);
create table catalogue.providers (id uuid primary key, lifecycle_status text, country_id uuid, provider_type_id uuid);

-- helper doubles
create table pipeline.t_settings (key text primary key, value numeric);
create function security.pipeline_num_v1(p_key text, p_default numeric) returns numeric language sql stable as
  $$ select coalesce((select value from pipeline.t_settings where key = p_key), p_default) $$;
create function security.toolset_setting(p_toolset text, p_key text) returns jsonb language sql stable as $$ select '["XX"]'::jsonb $$;
create function security.d74_reporting_year_v1() returns int language sql stable as $$ select 2027 $$;
create function security.pilot_write_validator_md5_v1() returns text language sql stable as $$ select 'validator-double' $$;
create function security.d74_validate_pending_v1(p_batch uuid, p_limit int) returns jsonb language sql as $$ select '{}'::jsonb $$;
create function security.d74_judgement_key_v1(p_provider uuid, p_job uuid, p_field text, p_year int, p_evidence uuid, p_row bigint, p_course uuid, p_quote text)
  returns text language sql stable as $$ select md5(concat_ws('|', p_provider, p_job, p_field, p_year, p_evidence, p_row, p_course, p_quote)) $$;
create function security.d74_official_link_recheck_ready_v1(p_provider uuid, p_job uuid, p_year int, p_field text, p_evidence uuid, p_row bigint)
  returns boolean language sql stable as $$ select false $$;
create function security.admit_field_missing_v1(p_course uuid, p_field text, p_year int) returns boolean language sql stable as $$ select true $$;
create function security.d74_write_stop_v1(p_provider uuid, p_field text, p_year int) returns text language sql stable as $$ select null::text $$;
create function security.engine_pick_ok_v1(p_provider uuid) returns boolean language sql stable as $$ select true $$;
create function security.run_remaining_seconds_v1() returns numeric language sql stable as $$ select null::numeric $$;
create function security.admit_job_expected_seconds_v1(p_job uuid, p_field text, p_year int) returns numeric language sql stable as $$ select 1::numeric $$;

-- WRITER DOUBLE for security.d74_job_batches_v1: the rows the writer holds for the job (t_page_rows) are offered through the REAL
-- security.admit_row_take_v1 (as d74_fee/english/intake_batch_v1 do since s1944); each taken row gets the scripted disposition. t_writer_mode
-- scripts the writer's return: 'complete' (a full pass), 'partial' (stopped at its limit, rows left), 'error' (raises after writing).
create table pipeline.t_page_rows (job_id uuid, field text, evidence_id uuid, row_number bigint, course_id uuid, quote text, reason text, with_receipt boolean default false);
create table pipeline.t_writer_mode (job_id uuid primary key, mode text);
create function security.d74_job_batches_v1(p_provider uuid, p_job uuid, p_field text, p_year int, p_rows int, p_cutoff timestamptz)
returns jsonb language plpgsql as $w$
declare v_batch uuid := gen_random_uuid(); v_mode text; v_n int := 0; r record;
begin
  select mode into v_mode from pipeline.t_writer_mode where job_id = p_job;
  if v_mode = 'partial' then return jsonb_build_object('state', 'done', 'batch', 1, 'batches', 0, 'batch_ids', '[]'::jsonb); end if;
  insert into pipeline.d74_field_batches (id, provider_id, field, reporting_year, state) values (v_batch, p_provider, p_field, p_year, 'done');
  for r in select * from pipeline.t_page_rows x where x.job_id = p_job and x.field = p_field order by x.evidence_id, x.row_number loop
    continue when not security.admit_row_take_v1(p_provider, p_job, p_field, p_year, r.evidence_id, r.row_number, r.course_id, r.quote);
    insert into pipeline.d74_row_dispositions (batch_id, evidence_id, course_id, row_number, reason, receipt_id, quote)
    values (v_batch, r.evidence_id, r.course_id, r.row_number, r.reason, case when r.with_receipt then gen_random_uuid() end, r.quote);
    v_n := v_n + 1;
  end loop;
  if v_mode = 'error' then raise exception 'writer double: failure after % dispositions', v_n; end if;
  if v_n = 0 then delete from pipeline.d74_field_batches where id = v_batch; return jsonb_build_object('state', 'done', 'batches', 0, 'batch_ids', '[]'::jsonb); end if;
  return jsonb_build_object('state', 'done', 'batches', 1, 'batch_ids', jsonb_build_array(v_batch));
end $w$;

-- fixture world: one active university provider in the configured country
insert into ref.countries values ('00000000-0000-0000-0000-0000000000c1', 'XX');
insert into ref.provider_types values ('00000000-0000-0000-0000-0000000000f1', 'university');
insert into catalogue.providers values ('00000000-0000-0000-0000-0000000000a1', 'active', '00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000f1');
insert into pipeline.pilot_write_validator_qualifications (validator_md5, verdict) values ('validator-double', 'pass');
