-- CF-247 s1943: Engine-AdmitWhatIsMissing (missing-field-first selection, rest for unchanged no-write work, time-bounded writers and data delivery,
--   C23 accuracy: link refresh scope, superseded rows with proven lineage, one bounded re-evaluation of every failed check).
-- Approval (RULE 0.1): Platform Admin, 13 Dec 2026, "I approve ONE consolidated Pilot PR named: Engine-AdmitWhatIsMissing. Incorporate
--   Engine-C23-Accuracy into this same PR." (PC-OD3-20261213-01, relayed by SS-Programme-Control and pasted in the S1-Build chat at 16:06 AEDT).
--   Design: admin repo docs/platform/globaled-pim/v7.2/coord-s1/mailbox/S1-BUILD-TO-COORD-S1.md, 13 Dec 16:12.
-- Measured before (live, read-only, 13 Dec):
--   * In 6 hours the D74 writers made 516 batches over 8,668 rows and wrote 7: 4,441 rows were FIELD_ALREADY_FILLED; the same jobs were batched
--     again and again (median 12 to 13 batches a job for fees and English). Job order took no account of which courses still lack the field.
--   * Lane A timed out inside d74-verified-fees-english (14:42) and data-delivery (15:00, 15:39): both ran past their estimate after starting.
--   * C23: 294 failed receipts, all check-side: 253 link batches failed only because the check looked for refresh scope official_link while link
--     writers record scope links (all courses had an acknowledged links revision); 41 fee and intake batches held rows replaced after the batch.
--     53 failures were outside the 48-hour retry window, so a normal retry would never revisit them.
-- What changes (generic engine; no university, course, URL, code, word list or amount in this file):
--   1. D74 selection, missing-field first: new security.admit_field_candidates_v1 and security.admit_intake_candidates_v1 are copies of the D74
--      candidate functions (made from their live bodies, which stay unchanged) with every gate kept and the order changed: within each university,
--      the job whose bound, read pages show the most courses lacking the field (active, open to international students, by course, never by
--      sibling) comes first (one grouped read per university; ordering universities the same way measured about 1 s each, too slow for a tick).
--      A job whose last judgement wrote nothing and whose inputs, write refusals and bound courses' fill state are unchanged rests for
--      admit.unchanged_skip_hours; a due official-link recheck never rests, and a changed page is a new reader job, so refreshes, corrections
--      and due reviews still come through. New ticks security.admit_fees_english_tick_v2 and security.admit_intakes_tick_v2 (copies of the D74
--      ticks) use these candidates; they take the same locks as the D74 ticks, so the two never overlap. (A separate refresh share through the old
--      candidate functions was rehearsed and dropped: it doubled the candidate time, about 24 s for intakes, inside a 15-second tick.)
--      The job phase of each tick gets its own d74.*_tick_seconds after the pick (the pick alone measured 24 to 41 s for intakes, longer than the
--      15-second tick, so many ticks timed out before judging any job).
--   2. Time-bounded writers: a job starts only when its measured time (pipeline.admit_job_timings, the larger of its last two runs; an unmeasured
--      job counts admit.job_default_seconds) fits what the statement limit leaves, less rollup.timeout_margin_seconds. A deferred job goes first
--      next tick. A statement already running cannot be cut (PostgreSQL), so the bound is by measured work size.
--   3. Data delivery: every part (scheduler history, each helper, the consumer sample, the operations read, the five PIM parts one by one, each
--      measure) runs only when its last measured time fits what the statement limit leaves, less the margin; a part not run stays due and goes first
--      next run. The PIM snapshot the screen reads is replaced only when all five parts are fresh, so a partial count never replaces a complete one.
--   4. Bulk admission re-offers rows of courses lacking the field first. The course page cycle captures due courses lacking the most fields first
--      (cadence, daily credit gate and shares unchanged; no new spend).
--   5. C23: link batches are checked against scope links (same course, scope, timing after the batch, acknowledgement and consumer read-back).
--      A not-showing row is classed superseded only when a recorded supersede (pilot_write_v1 write supersede, before[] naming the row) leads to
--      an active row; inactive, withdrawn, unverified or ambiguous rows stay not_admitted. A batch whose only gap is superseded rows gets outcome
--      superseded (all_pass stays false: never a pass). pipeline.c23_recheck_queue holds every failed receipt at release; the C23 run takes each once,
--      whatever its age, and keeps the before and after outcome. No data is re-admitted. On any re-evaluation a row not showing is checked again
--      in that run: before, its earlier check was written after the receipt's own time, so it counted as current and was never checked again
--      (rehearsal: 4 of 181 rows re-checked). A failed batch inside the recheck window then rests d74.c23_recheck_minutes between evaluations.
--   6. Claims: security.admit_claims_health_v1() reports proof claims (waiting, interrupted, parked, oldest). Measured 13 Dec 16:45: the 28 claims
--      left by the 15:02 cut-off are being taken one a run, first in each run (s1915), and finish normally; no abandoned lease was found, so this
--      release takes over none. C23 uses a transaction lock (released with its holder), so it has no lease to recover.
--   7. Intake proofs from the container (PC-OD3-20261213-02): the order key above counts container intake facts (pipeline.d74_proved_rows) on
--      bound pages of courses lacking an intake, so jobs carrying them are judged first; they are judged by the existing picker and validator
--      (security.d74_intake_proofs_pick_v1 takes the container's rows for the pages it proved), with no second writer and no new proof format.
--   No function named security.d74_% is created or changed, so the D74 build key does not move (checked at the end of this file) and no job is
--   judged again because of this release. No consumer API object, cron job or protected setting is changed. Nothing is dropped or deleted.
-- Replaces: security.bulk_admit_tick_v1 (prosrc md5 c114d20f58e43fd470c6569965ada3cd), security.course_page_cycle_tick_v1 (9d5da9ba232c7244b6239e35537fd8f5),
--   security.c23_batch_check_v2(uuid) (861f26e3d8dc78e06d49829eed16a9ea), security.c23_record_v2(integer,numeric) (b93d4667bc6d62af1419136fd324a1d4),
--   security.c23_progress_v1() (96bb0cacf173a933a3382108aef5ff59), security.data_delivery_refresh_v1(boolean) (2db24d8f726afc453dd4ca72ab62d433);
--   rollup targets d74-verified-fees-english and d74-verified-intakes call the s1943 ticks.
-- Retires: nothing. security.d74_fields_tick_v1 and security.d74_intakes_tick_v1 are no longer scheduled but stay in use by Engine control's kick
--   (security.engine_kick_tick_v1), so they are kept, unchanged.

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.bulk_admit_tick_v1()'::regprocedure;
  if v is distinct from 'c114d20f58e43fd470c6569965ada3cd' then raise exception 's1943: security.bulk_admit_tick_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure;
  if v is distinct from '9d5da9ba232c7244b6239e35537fd8f5' then raise exception 's1943: security.course_page_cycle_tick_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.c23_batch_check_v2(uuid)'::regprocedure;
  if v is distinct from '861f26e3d8dc78e06d49829eed16a9ea' then raise exception 's1943: security.c23_batch_check_v2 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.c23_record_v2(integer,numeric)'::regprocedure;
  if v is distinct from 'b93d4667bc6d62af1419136fd324a1d4' then raise exception 's1943: security.c23_record_v2 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.c23_progress_v1()'::regprocedure;
  if v is distinct from '96bb0cacf173a933a3382108aef5ff59' then raise exception 's1943: security.c23_progress_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.data_delivery_refresh_v1(boolean)'::regprocedure;
  if v is distinct from '2db24d8f726afc453dd4ca72ab62d433' then raise exception 's1943: security.data_delivery_refresh_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.d74_field_candidates_v1(integer,integer)'::regprocedure;
  if v is distinct from 'ed788ac83d68186658b6189655e0f570' then raise exception 's1943: security.d74_field_candidates_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.d74_intake_candidates_v1(integer,integer)'::regprocedure;
  if v is distinct from 'b8c78ad8b4f2893dd9c20cf790bc1a89' then raise exception 's1943: security.d74_intake_candidates_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.d74_fields_tick_v1()'::regprocedure;
  if v is distinct from 'b1e81d8969af8dd2922f89e6a57fccdc' then raise exception 's1943: security.d74_fields_tick_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.d74_intakes_tick_v1()'::regprocedure;
  if v is distinct from '03bdf3baee88e85affed34d10953218b' then raise exception 's1943: security.d74_intakes_tick_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.run_remaining_seconds_v1()'::regprocedure;
  if v is distinct from '7dc7c17caf31e04b389bc1f981b72381' then raise exception 's1943: security.run_remaining_seconds_v1 is not the reviewed body (%)', v; end if;
  perform set_config('s1943.build_key', security.d74_build_key_v1(), true);
end $guard$;

-- 1. settings (G2)
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'admit.unchanged_skip_hours', 'D74 writers: rest for unchanged work that wrote nothing',
  'A job whose last judgement wrote nothing is not picked first again for this many hours unless its inputs, write refusals or its bound courses'' fill state change. The refresh share still reaches it.',
  'number', to_jsonb(72), 1, 720, 'hours', 'D74 checks', 'security.admit_job_resting_v1', 4012, 'CF-247 s1943 Engine-AdmitWhatIsMissing (Platform Admin named approval, PC-OD3-20261213-01, 13 Dec 2026)'),
 ('pipeline', 'admit.job_default_seconds', 'D74 writers: time assumed for an unmeasured job',
  'A job never measured starts only when this many seconds (plus the margin) are left under the statement limit; after its first run its own measured time is used.',
  'number', to_jsonb(20), 1, 110, 'seconds', 'D74 checks', 'security.admit_job_expected_seconds_v1', 4013, 'CF-247 s1943 Engine-AdmitWhatIsMissing (Platform Admin named approval, PC-OD3-20261213-01, 13 Dec 2026)'),
 ('pipeline', 'd74.c23_recheck_minutes', 'C23 checks: rest between re-evaluations of a failed batch',
  'A failed C23 batch inside the recheck window is evaluated again only when its last evaluation is at least this old (measured before s1943: each failed batch was evaluated about 20 times an hour).',
  'number', to_jsonb(60), 2, 1440, 'minutes', 'D74 checks', 'security.c23_record_v2', 4015, 'CF-247 s1943 Engine-AdmitWhatIsMissing (Platform Admin named approval, PC-OD3-20261213-01, 13 Dec 2026)'),
 ('pipeline', 'data_delivery.unit_default_seconds', 'Data delivery: time assumed for an unmeasured part',
  'A data delivery part never measured starts only when this many seconds (plus the margin) are left under the statement limit.',
  'number', to_jsonb(10), 1, 110, 'seconds', 'Data delivery', 'security.data_delivery_fits_v1', 4014, 'CF-247 s1943 Engine-AdmitWhatIsMissing (Platform Admin named approval, PC-OD3-20261213-01, 13 Dec 2026)')
on conflict do nothing;

-- 2. tables
create table if not exists pipeline.admit_job_timings (
  job_id uuid not null,
  field text not null,
  reporting_year integer not null,
  provider_id uuid,
  last_ms integer not null,
  max_ms integer not null,
  runs integer not null default 1,
  last_at timestamptz not null default now(),
  primary key (job_id, field, reporting_year));
comment on table pipeline.admit_job_timings is 'CF-247 s1943: the measured time of each D74 writer job (last run and the larger of its last two), so the s1943 ticks start a job only when it fits what the statement limit leaves. Written by security.admit_job_record_v1. Never read by the consumer API.';

create table if not exists pipeline.admit_job_skips (
  job_id uuid not null,
  field text not null,
  reporting_year integer not null,
  provider_id uuid,
  fingerprint text not null,
  written integer not null,
  recorded_at timestamptz not null default now(),
  primary key (job_id, field, reporting_year));
comment on table pipeline.admit_job_skips is 'CF-247 s1943: what a D74 writer job wrote at its last judgement and the fingerprint of what could change its outcome (inputs key, write refusals, its bound courses'' fill state). A job that wrote nothing rests while the fingerprint is unchanged (security.admit_job_resting_v1). Never read by the consumer API.';

create table if not exists pipeline.admit_tick_runs (
  id bigserial primary key,
  tick text not null,
  started_at timestamptz not null default now(),
  ms integer,
  jobs_taken integer,
  deferred_time integer,
  candidates integer);
comment on table pipeline.admit_tick_runs is 'CF-247 s1943: one row per s1943 D74 writer tick: jobs taken, jobs deferred for time, candidates seen. Never read by the consumer API.';

create table if not exists pipeline.c23_recheck_queue (
  batch_id uuid primary key,
  queued_at timestamptz not null default now(),
  before_all_pass boolean,
  before_outcome text,
  before_refresh_pass boolean,
  before_readback_pass boolean,
  done_at timestamptz,
  after_outcome text);
comment on table pipeline.c23_recheck_queue is 'CF-247 s1943 (item 9): failed C23 receipts to evaluate once more after the accuracy fix, whatever their age (security.c23_record_v2 takes them before ordinary rechecks), with the outcome before and after. Never read by the consumer API.';

alter table pipeline.d74_c23_receipts add column if not exists outcome text;
comment on column pipeline.d74_c23_receipts.outcome is 'CF-247 s1943: passed, superseded (every part passes and every row not showing is superseded with proven lineage; all_pass stays false) or failed. Null for receipts recorded before s1943.';

create table if not exists pipeline.data_delivery_pim_parts (
  part text primary key,
  value jsonb,
  measured_at timestamptz,
  took_ms integer,
  error text,
  failed_at timestamptz);
comment on table pipeline.data_delivery_pim_parts is 'CF-247 s1943: the five parts of the PIM snapshot (and the consumer sample''s timing), each counted on its own run when it fits; security.data_delivery_pim_parts_v1 assembles the snapshot only when all five are fresh. Never read by the consumer API.';

create table if not exists pipeline.data_delivery_unit_deferrals (
  unit text primary key,
  last_deferred_at timestamptz not null default now(),
  deferrals bigint not null default 1,
  needed_ms integer,
  left_ms integer);
comment on table pipeline.data_delivery_unit_deferrals is 'CF-247 s1943: data delivery parts deferred because their measured time did not fit what the statement limit left (count, last time, needed and left). Never read by the consumer API.';

do $rls$
declare t text;
begin
  foreach t in array array['admit_job_timings', 'admit_job_skips', 'admit_tick_runs', 'c23_recheck_queue', 'data_delivery_pim_parts', 'data_delivery_unit_deferrals'] loop
    execute format('alter table pipeline.%I enable row level security', t);
    execute format('revoke all on table pipeline.%I from public, anon, authenticated', t);
  end loop;
end $rls$;

-- 3. helpers
create or replace function security.admit_course_lacks_v1(p_course uuid, p_field text, p_year integer)
returns boolean language sql stable security definer set search_path = '' as $f$
  -- CF-247 s1943: true when an active course open to international students lacks the OD3 field for the year (English is not an OD3 field: false)
  select case when p_field not in ('fees', 'intakes', 'official_link') then false
              when not exists (select from catalogue.courses c where c.id = p_course and c.lifecycle_status = 'active' and c.open_to_international is true) then false
              when p_field = 'fees' then not exists (select from catalogue.course_fees x where x.course_id = p_course and x.status = 'active'
                     and x.fee_type = 'provider_current_tuition' and x.audience = 'international' and x.fee_year = p_year and x.amount > 0
                     and x.currency_code = 'AUD' and x.basis is not null and x.evidence_id is not null)
              when p_field = 'intakes' then not exists (select from catalogue.course_intakes x where x.course_id = p_course and x.status = 'active'
                     and x.intake_year = p_year and x.start_date >= make_date(p_year, 1, 1) and x.start_date < make_date(p_year + 1, 1, 1)
                     and x.evidence_id is not null)
              else not exists (select from catalogue.course_links x where x.course_id = p_course and x.link_type = 'official_course' and x.status = 'active'
                     and (x.audience = 'international' or x.audience is null) and x.url ~* '^https?://'
                     and (x.valid_from is null or x.valid_from <= current_date) and (x.valid_to is null or x.valid_to >= current_date)) end
$f$;

create or replace function security.admit_course_missing_v1(p_course uuid, p_year integer)
returns integer language sql stable security definer set search_path = '' as $f$
  select security.admit_course_lacks_v1(p_course, 'fees', p_year)::integer + security.admit_course_lacks_v1(p_course, 'intakes', p_year)::integer
       + security.admit_course_lacks_v1(p_course, 'official_link', p_year)::integer
$f$;

create or replace function security.admit_job_courses_v1(p_provider uuid, p_job uuid, p_okey text)
returns table(course_id uuid) language sql stable security definer set search_path = '' as $f$
  -- CF-247 s1943: the courses whose bound own page (status bound) the job read with fields_v1 (the read output is not opened: measured cheaper)
  select distinct b.course_id
    from pipeline.reader_job_items i
    join pipeline.coverage_course_pages b on b.evidence_id = i.evidence_id and b.status = 'bound' and b.provider_id = p_provider
   where i.job_id = p_job and i.route = 'fields_v1' and p_okey is not null
$f$;

create or replace function security.admit_jobs_missing_v1(p_provider uuid, p_jobs uuid[], p_field text, p_year integer, p_okey text)
returns table(job_id uuid, w integer) language sql stable security definer set search_path = '' as $f$
  -- CF-247 s1943: for each of the university's jobs, the courses lacking the field (active, open to international students) whose bound own page
  -- (coverage_course_pages status bound, never a sibling's or the cycle's stored page) carries a container proof the job stored for that field:
  -- intake facts in pipeline.d74_proved_rows (PC-OD3-20261213-02), fee candidates in pipeline.d74_proved_candidates. An order key only: the
  -- existing D74 picker (d74_intake_proofs_pick_v1, container rows first) and validator still judge every row.
  select x.job_id, count(distinct b.course_id)::integer
    from (select r.stored_by_job job_id, r.evidence_id from pipeline.d74_proved_rows r
           where p_field = 'intakes' and r.stored_by_job = any (p_jobs) and r.field = 'intakes' and r.portable and r.why is null and r.reporting_year = p_year
          union
          select c.stored_by_job, c.evidence_id from pipeline.d74_proved_candidates c
           where p_field = 'fees' and c.stored_by_job = any (p_jobs) and c.field = 'fees' and c.why is null and c.reporting_year = p_year) x
    join pipeline.coverage_course_pages b on b.evidence_id = x.evidence_id and b.status = 'bound' and b.provider_id = p_provider
   where p_okey is not null and security.admit_course_lacks_v1(b.course_id, p_field, p_year)
   group by x.job_id
$f$;

create or replace function security.admit_job_fingerprint_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_key text)
returns text language sql stable security definer set search_path = '' as $f$
  -- CF-247 s1943: what could change a job's outcome: its inputs key, its write refusals and its bound courses' fill state
  select md5(coalesce(p_key, '') || '|' || coalesce(security.d74_write_refusals_fp_v1(p_provider, p_job, p_field, p_year), '') || '|'
             || coalesce((select string_agg(k.course_id::text || ':' || security.admit_course_lacks_v1(k.course_id, p_field, p_year)::text, ',' order by k.course_id)
                            from security.admit_job_courses_v1(p_provider, p_job, case p_field when 'fees' then 'fee' when 'english' then 'ielts' else p_field end) k), ''))
$f$;

create or replace function security.admit_job_resting_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_key text)
returns boolean language sql stable security definer set search_path = '' as $f$
  select exists (select from pipeline.admit_job_skips s
                  where (s.job_id, s.field, s.reporting_year) = (p_job, p_field, p_year) and s.written = 0
                    and s.recorded_at > now() - make_interval(hours => security.pipeline_num_v1('admit.unchanged_skip_hours', 72)::integer)
                    and s.fingerprint = security.admit_job_fingerprint_v1(p_provider, p_job, p_field, p_year, p_key))
$f$;

create or replace function security.admit_job_expected_seconds_v1(p_job uuid, p_field text, p_year integer)
returns numeric language sql stable security definer set search_path = '' as $f$
  select coalesce((select t.max_ms from pipeline.admit_job_timings t where (t.job_id, t.field, t.reporting_year) = (p_job, p_field, p_year)),
                  security.pipeline_num_v1('admit.job_default_seconds', 20) * 1000) / 1000.0
$f$;

create or replace function security.admit_job_record_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_result jsonb, p_ms integer, p_key text)
returns integer language plpgsql security definer set search_path = '' as $f$
declare v_written integer;
begin
  -- CF-247 s1943: the job's time (the larger of its last two runs) and, unless it was busy, what it wrote with the fingerprint it was judged on
  insert into pipeline.admit_job_timings as t (job_id, field, reporting_year, provider_id, last_ms, max_ms)
  values (p_job, p_field, p_year, p_provider, p_ms, p_ms)
  on conflict (job_id, field, reporting_year) do update set max_ms = greatest(excluded.last_ms, t.last_ms), last_ms = excluded.last_ms,
         runs = t.runs + 1, last_at = now();
  if coalesce(p_result->>'state', '') = 'busy' then return null; end if;
  select count(*) into v_written from pipeline.d74_row_dispositions d
   where d.receipt_id is not null
     and d.batch_id in (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(p_result->'batch_ids', '[]'::jsonb)) x where pg_input_is_valid(x #>> '{}', 'uuid'));
  insert into pipeline.admit_job_skips as s (job_id, field, reporting_year, provider_id, fingerprint, written)
  values (p_job, p_field, p_year, p_provider, security.admit_job_fingerprint_v1(p_provider, p_job, p_field, p_year, p_key), v_written)
  on conflict (job_id, field, reporting_year) do update set fingerprint = excluded.fingerprint, written = excluded.written, recorded_at = now();
  return v_written;
end $f$;

create or replace function security.c23_replacement_v1(p_field text, p_row uuid)
returns uuid language plpgsql stable security definer set search_path = '' as $f$
declare v_row uuid := p_row; v_next text; v_active boolean; i integer := 0;
begin
  -- CF-247 s1943 (item 8): follow recorded supersedes (pilot_write_v1, write supersede, before[] naming the row) to an active row; else null
  if p_field not in ('fees', 'intakes') then return null; end if;
  loop
    i := i + 1;
    exit when i > 10;  -- fixed: a lineage longer than ten steps is treated as unproven
    select e.detail->>'row_id' into v_next from pipeline.admin_control_events e
     where e.area = p_field and e.action = 'pilot_write_v1' and e.detail->>'write' = 'supersede'
       and e.detail->'before' @> jsonb_build_array(jsonb_build_object('id', v_row::text))
     order by e.id limit 1;
    if v_next is null or not pg_input_is_valid(v_next, 'uuid') then return null; end if;
    v_row := v_next::uuid;
    if p_field = 'fees' then select x.status = 'active' into v_active from catalogue.course_fees x where x.id = v_row;
    else select x.status = 'active' into v_active from catalogue.course_intakes x where x.id = v_row; end if;
    if v_active is null then return null; end if;
    if v_active then return v_row; end if;
  end loop;
  return null;
end $f$;

create or replace function security.data_delivery_fits_v1(p_unit text, p_ms integer)
returns boolean language plpgsql security definer set search_path = '' as $f$
declare v_left numeric := security.run_remaining_seconds_v1();
        v_need numeric := coalesce(p_ms, security.pipeline_num_v1('data_delivery.unit_default_seconds', 10) * 1000) / 1000.0;
begin
  -- CF-247 s1943 (item 10): a part starts only when its measured time fits what the statement limit leaves, less the margin
  if v_left is null or v_left - security.pipeline_num_v1('rollup.timeout_margin_seconds', 10) >= v_need then return true; end if;
  insert into pipeline.data_delivery_unit_deferrals as d (unit, needed_ms, left_ms) values (p_unit, round(v_need * 1000), round(v_left * 1000))
  on conflict (unit) do update set last_deferred_at = now(), deferrals = d.deferrals + 1, needed_ms = excluded.needed_ms, left_ms = excluded.left_ms;
  return false;
end $f$;

create or replace function security.data_delivery_timed_v1(p_part text)
returns void language plpgsql security definer set search_path = '' as $f$
declare v_t0 timestamptz := clock_timestamp();
begin
  if p_part <> 'consumer_sample' then raise exception 'INVALID_INPUT: part %', p_part using errcode = '22023'; end if;
  perform security.pim_consumer_sample_v1(null);
  insert into pipeline.data_delivery_pim_parts as x (part, measured_at, took_ms) values (p_part, clock_timestamp(), round(extract(epoch from clock_timestamp() - v_t0) * 1000))
  on conflict (part) do update set measured_at = excluded.measured_at, took_ms = excluded.took_ms, error = null, failed_at = null;
end $f$;

create or replace function security.data_delivery_pim_parts_v1(p_force boolean, p_every integer)
returns jsonb language plpgsql security definer set search_path = '' as $f$
declare p record; v jsonb; v_t0 timestamptz; v_done integer := 0; v_deferred integer := 0; v_ok boolean;
begin
  -- CF-247 s1943 (item 10): the PIM snapshot's five parts, each counted when due and when it fits; assembled only when all five are fresh
  for p in
    select k.part, k.fn, x.measured_at, x.took_ms, x.failed_at
      from (values ('progress', 'pim_progress_v1'), ('excluded', 'pim_excluded_gaps_v1'), ('lifecycle', 'pim_lifecycle_v1'),
                   ('refresh', 'pim_refresh_v1'), ('operations', 'pim_operations_v1')) k(part, fn)
      left join pipeline.data_delivery_pim_parts x on x.part = k.part
     where p_force or x.measured_at is null or coalesce(x.failed_at, x.measured_at) < now() - make_interval(mins => p_every)
     order by coalesce(x.failed_at, x.measured_at) nulls first, k.part
  loop
    if not security.data_delivery_fits_v1('pim:' || p.part, p.took_ms) then v_deferred := v_deferred + 1; continue; end if;
    v_t0 := clock_timestamp();
    begin
      execute format('select security.%I()', p.fn) into v;
      insert into pipeline.data_delivery_pim_parts as x (part, value, measured_at, took_ms) values (p.part, v, clock_timestamp(), round(extract(epoch from clock_timestamp() - v_t0) * 1000))
      on conflict (part) do update set value = excluded.value, measured_at = excluded.measured_at, took_ms = excluded.took_ms, error = null, failed_at = null;
      v_done := v_done + 1;
    exception when others then
      insert into pipeline.data_delivery_pim_parts as x (part, took_ms, error, failed_at) values (p.part, round(extract(epoch from clock_timestamp() - v_t0) * 1000), left(sqlerrm, 300), clock_timestamp())
      on conflict (part) do update set took_ms = excluded.took_ms, error = excluded.error, failed_at = excluded.failed_at;
      update pipeline.data_delivery_job_runs set pim_error = left(sqlerrm, 300), pim_failed_at = clock_timestamp() where singleton;
    end;
  end loop;
  select count(*) = 5 into v_ok from pipeline.data_delivery_pim_parts x
   where x.part in ('progress', 'excluded', 'lifecycle', 'refresh', 'operations') and x.value is not null
     and x.measured_at >= now() - make_interval(mins => p_every) and (x.failed_at is null or x.failed_at < x.measured_at);
  if v_ok then
    update pipeline.data_delivery_job_runs j
       set pim = (select (select value from pipeline.data_delivery_pim_parts where part = 'progress')
                         || jsonb_build_object('excluded', (select value from pipeline.data_delivery_pim_parts where part = 'excluded'),
                                               'lifecycle', (select value from pipeline.data_delivery_pim_parts where part = 'lifecycle'),
                                               'refresh', (select value from pipeline.data_delivery_pim_parts where part = 'refresh'),
                                               'operations', (select value from pipeline.data_delivery_pim_parts where part = 'operations'))),
           pim_measured_at = (select min(measured_at) from pipeline.data_delivery_pim_parts where part in ('progress', 'excluded', 'lifecycle', 'refresh', 'operations')),
           pim_took_ms = (select sum(took_ms) from pipeline.data_delivery_pim_parts where part in ('progress', 'excluded', 'lifecycle', 'refresh', 'operations')),
           pim_error = null, pim_failed_at = null
     where j.singleton;
  end if;
  return jsonb_build_object('counted', v_done, 'deferred', v_deferred, 'assembled', v_ok);
end $f$;

create or replace function security.admit_claims_health_v1()
returns jsonb language sql stable security definer set search_path = '' as $f$
  -- CF-247 s1943 (item 11): proof claims waiting, interrupted (attempted, not finished), parked; the oldest of each
  select jsonb_build_object(
    'claims_waiting', (select count(*) from pipeline.d74_proof_claims c where c.state = 'claimed'),
    'claims_interrupted', (select count(*) from pipeline.d74_proof_claims c where c.state = 'claimed' and c.attempts > 0),
    'oldest_waiting', (select min(c.claimed_at) from pipeline.d74_proof_claims c where c.state = 'claimed'),
    'oldest_interrupted', (select min(c.last_attempt_at) from pipeline.d74_proof_claims c where c.state = 'claimed' and c.attempts > 0),
    'parked', (select count(*) from pipeline.d74_proof_parks),
    'measured_at', now())
$f$;

do $own$
declare f text;
begin
  foreach f in array array['security.admit_course_lacks_v1(uuid,text,integer)', 'security.admit_course_missing_v1(uuid,integer)',
                           'security.admit_job_courses_v1(uuid,uuid,text)', 'security.admit_jobs_missing_v1(uuid,uuid[],text,integer,text)',
                           'security.admit_job_fingerprint_v1(uuid,uuid,text,integer,text)',
                           'security.admit_job_resting_v1(uuid,uuid,text,integer,text)', 'security.admit_job_expected_seconds_v1(uuid,text,integer)',
                           'security.admit_job_record_v1(uuid,uuid,text,integer,jsonb,integer,text)', 'security.c23_replacement_v1(text,uuid)',
                           'security.data_delivery_fits_v1(text,integer)', 'security.data_delivery_timed_v1(text)',
                           'security.data_delivery_pim_parts_v1(boolean,integer)', 'security.admit_claims_health_v1()'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
end $own$;

-- 3a. fees and English candidates: a copy of security.d74_field_candidates_v1 (unchanged), missing-field first
do $edit$
declare v_def text := pg_get_functiondef('security.d74_field_candidates_v1(integer,integer)'::regprocedure); v_old text; v_new text;
begin
  if (length(v_def) - length(replace(v_def, $e$security.d74_field_candidates_v1($e$, ''))) / length($e$security.d74_field_candidates_v1($e$) <> 1 then raise exception 's1943: name of % not found once', 'security.d74_field_candidates_v1(integer,integer)'; end if;
  v_def := replace(v_def, $e$security.d74_field_candidates_v1($e$, $e$security.admit_field_candidates_v1($e$);
  v_old := $e$        from unnest(v_pids, v_jobs, v_fins) u(pid, jid, fin)
       where u.pid = pair.pid
$e$; v_new := $e$        from unnest(v_pids, v_jobs, v_fins) u(pid, jid, fin)
        left join security.admit_jobs_missing_v1(pair.pid, array(select z.jid from unnest(v_pids, v_jobs) z(pid, jid) where z.pid = pair.pid),
                                                  pair.fld, p_year, pair.okey) mw on mw.job_id = u.jid  -- CF-247 s1943
       where u.pid = pair.pid
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 1 of security.d74_field_candidates_v1(integer,integer) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$       order by ready desc, ready_rows desc, u.fin desc, u.jid
$e$; v_new := $e$       order by ready desc, coalesce(mw.w, 0) desc, ready_rows desc, u.fin desc, u.jid  -- CF-247 s1943: a due recheck, then the job binding most courses lacking the field
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 2 of security.d74_field_candidates_v1(integer,integer) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$       and (cand.ready or not security.d74_job_settled_v1(pair.pid, cand.jid, pair.fld, p_year, v_key))  -- gold1-fix item 2
$e$; v_new := $e$       and (cand.ready or not security.d74_job_settled_v1(pair.pid, cand.jid, pair.fld, p_year, v_key))  -- gold1-fix item 2
       and (cand.ready or not security.admit_job_resting_v1(pair.pid, cand.jid, pair.fld, p_year, v_key))  -- CF-247 s1943: unchanged no-write work rests
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 3 of security.d74_field_candidates_v1(integer,integer) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- 3b. intake candidates: a copy of security.d74_intake_candidates_v1 (unchanged), missing-field first
do $edit$
declare v_def text := pg_get_functiondef('security.d74_intake_candidates_v1(integer,integer)'::regprocedure); v_old text; v_new text;
begin
  if (length(v_def) - length(replace(v_def, $e$security.d74_intake_candidates_v1($e$, ''))) / length($e$security.d74_intake_candidates_v1($e$) <> 1 then raise exception 's1943: name of % not found once', 'security.d74_intake_candidates_v1(integer,integer)'; end if;
  v_def := replace(v_def, $e$security.d74_intake_candidates_v1($e$, $e$security.admit_intake_candidates_v1($e$);
  v_old := $e$        from unnest(v_pids, v_jobs, v_fins) u(pid, jid, fin)
       where u.pid = uni.pid
$e$; v_new := $e$        from unnest(v_pids, v_jobs, v_fins) u(pid, jid, fin)
        left join security.admit_jobs_missing_v1(uni.pid, array(select z.jid from unnest(v_pids, v_jobs) z(pid, jid) where z.pid = uni.pid),
                                                  'intakes', p_year, 'intakes') mw on mw.job_id = u.jid  -- CF-247 s1943
       where u.pid = uni.pid
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 1 of security.d74_intake_candidates_v1(integer,integer) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$       order by ready desc, ready_rows desc, last_job_batch_at nulls first, u.fin desc, u.jid
$e$; v_new := $e$       order by ready desc, coalesce(mw.w, 0) desc, ready_rows desc, last_job_batch_at nulls first, u.fin desc, u.jid  -- CF-247 s1943
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 2 of security.d74_intake_candidates_v1(integer,integer) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$       and (cand.ready or not security.d74_job_settled_v1(uni.pid, cand.jid, 'intakes', p_year, v_key))  -- gold1-fix item 2
$e$; v_new := $e$       and (cand.ready or not security.d74_job_settled_v1(uni.pid, cand.jid, 'intakes', p_year, v_key))  -- gold1-fix item 2
       and (cand.ready or not security.admit_job_resting_v1(uni.pid, cand.jid, 'intakes', p_year, v_key))  -- CF-247 s1943: unchanged no-write work rests
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 3 of security.d74_intake_candidates_v1(integer,integer) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- 4a. fees and English writer tick (rollup target d74-verified-fees-english): a copy of security.d74_fields_tick_v1 with the s1943 pick and time gate
do $edit$
declare v_def text := pg_get_functiondef('security.d74_fields_tick_v1()'::regprocedure); v_old text; v_new text;
begin
  if (length(v_def) - length(replace(v_def, $e$security.d74_fields_tick_v1($e$, ''))) / length($e$security.d74_fields_tick_v1($e$) <> 1 then raise exception 's1943: name of % not found once', 'security.d74_fields_tick_v1()'; end if;
  v_def := replace(v_def, $e$security.d74_fields_tick_v1($e$, $e$security.admit_fees_english_tick_v2($e$);
  v_old := $e$  timed_out boolean:=false;
$e$; v_new := $e$  timed_out boolean:=false;
  v_margin numeric:=security.pipeline_num_v1('rollup.timeout_margin_seconds',10);  -- CF-247 s1943
  v_left numeric; v_exp numeric; v_deferred integer:=0; v_t0 timestamptz; v_ms integer; v_written integer;
  v_jobs integer:=0;
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 1 of security.d74_fields_tick_v1() not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$  if not pg_try_advisory_xact_lock(hashtext('d74-fields-tick')) then return jsonb_build_object('busy',true); end if;
$e$; v_new := $e$  if not pg_try_advisory_xact_lock(hashtext('d74-fields-tick')) then return jsonb_build_object('busy',true); end if;  -- the v1 lock: never two at once
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 2 of security.d74_fields_tick_v1() not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$  for work in select * from security.d74_field_candidates_v1(reporting_year,
        2*security.pipeline_num_v1('d74.field_jobs_per_tick',2)::integer)  -- v7.2 close: up to the setting for each of the two fields (fixed: fees and English)
  loop
    candidates:=candidates+1;
    if clock_timestamp()>=cutoff then timed_out:=true; exit; end if;
$e$; v_new := $e$  -- CF-247 s1943: missing-field-first candidates; unchanged work that wrote nothing rests until it changes or admit.unchanged_skip_hours pass
  for work in select * from security.admit_field_candidates_v1(reporting_year,
        2*security.pipeline_num_v1('d74.field_jobs_per_tick',2)::integer)
  loop
    candidates:=candidates+1;
    if candidates=1 then cutoff:=greatest(cutoff,clock_timestamp()+make_interval(secs=>security.pipeline_num_v1('d74.fields_tick_seconds',15))); end if;  -- CF-247 s1943: the jobs get their time after the pick
    if clock_timestamp()>=cutoff then timed_out:=true; exit; end if;
    -- CF-247 s1943 (item 10): a job starts only when its measured time fits what the statement limit leaves, less the margin
    v_left:=security.run_remaining_seconds_v1();
    v_exp:=security.admit_job_expected_seconds_v1(work.job_id,work.field,reporting_year);
    if v_left is not null and v_left - v_margin < v_exp then v_deferred:=v_deferred+1; continue; end if;
    v_jobs:=v_jobs+1;
    v_t0:=clock_timestamp();
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 3 of security.d74_fields_tick_v1() not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$    perform security.d74_job_judged_v1(work.provider_id,work.job_id,work.field,reporting_year,result,
      security.d74_job_inputs_key_v1(work.provider_id,work.field,reporting_year,build));
$e$; v_new := $e$    perform security.d74_job_judged_v1(work.provider_id,work.job_id,work.field,reporting_year,result,
      security.d74_job_inputs_key_v1(work.provider_id,work.field,reporting_year,build));
    v_ms:=round(extract(epoch from clock_timestamp()-v_t0)*1000)::integer;
    v_written:=security.admit_job_record_v1(work.provider_id,work.job_id,work.field,reporting_year,result,v_ms,
      security.d74_job_inputs_key_v1(work.provider_id,work.field,reporting_year,build));  -- CF-247 s1943: timing and the rest fingerprint
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 4 of security.d74_fields_tick_v1() not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$  perform security.d74_write_run_record_v1('d74-verified-fees-english',started,admissions);  -- CF-247 PR N: telemetry
  return jsonb_build_object('admissions',admissions,'checked',checked);
$e$; v_new := $e$  perform security.d74_write_run_record_v1('d74-verified-fees-english',started,admissions);  -- CF-247 PR N: telemetry
  insert into pipeline.admit_tick_runs(tick,ms,jobs_taken,deferred_time,candidates)
    values('fees-english',round(extract(epoch from clock_timestamp()-started)*1000)::integer,v_jobs,v_deferred,candidates);
  return jsonb_build_object('admissions',admissions,'checked',checked,'jobs',v_jobs,'deferred_time',v_deferred);
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 5 of security.d74_fields_tick_v1() not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- 4b. intake writer tick (rollup target d74-verified-intakes): a copy of security.d74_intakes_tick_v1 with the s1943 pick and time gate
do $edit$
declare v_def text := pg_get_functiondef('security.d74_intakes_tick_v1()'::regprocedure); v_old text; v_new text;
begin
  if (length(v_def) - length(replace(v_def, $e$security.d74_intakes_tick_v1($e$, ''))) / length($e$security.d74_intakes_tick_v1($e$) <> 1 then raise exception 's1943: name of % not found once', 'security.d74_intakes_tick_v1()'; end if;
  v_def := replace(v_def, $e$security.d74_intakes_tick_v1($e$, $e$security.admit_intakes_tick_v2($e$);
  v_old := $e$  timed_out boolean:=false;
$e$; v_new := $e$  timed_out boolean:=false;
  v_margin numeric:=security.pipeline_num_v1('rollup.timeout_margin_seconds',10);  -- CF-247 s1943
  v_left numeric; v_exp numeric; v_deferred integer:=0; v_t0 timestamptz; v_ms integer; v_written integer;
  v_jobs integer:=0;
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 1 of security.d74_intakes_tick_v1() not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$  for candidate in select * from security.d74_intake_candidates_v1(reporting_year,
    security.pipeline_num_v1('d74.intake_jobs_per_tick',2)::integer) loop
    candidates:=candidates+1;
    if clock_timestamp()>=cutoff then timed_out:=true; exit; end if;
$e$; v_new := $e$  -- CF-247 s1943: missing-field-first candidates; unchanged work that wrote nothing rests until it changes or admit.unchanged_skip_hours pass
  for candidate in select * from security.admit_intake_candidates_v1(reporting_year,
    security.pipeline_num_v1('d74.intake_jobs_per_tick',2)::integer) loop
    candidates:=candidates+1;
    if candidates=1 then cutoff:=greatest(cutoff,clock_timestamp()+make_interval(secs=>security.pipeline_num_v1('d74.intakes_tick_seconds',15))); end if;  -- CF-247 s1943: the jobs get their time after the pick
    if clock_timestamp()>=cutoff then timed_out:=true; exit; end if;
    v_left:=security.run_remaining_seconds_v1();  -- CF-247 s1943 (item 10)
    v_exp:=security.admit_job_expected_seconds_v1(candidate.job_id,'intakes',reporting_year);
    if v_left is not null and v_left - v_margin < v_exp then v_deferred:=v_deferred+1; continue; end if;
    v_jobs:=v_jobs+1;
    v_t0:=clock_timestamp();
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 2 of security.d74_intakes_tick_v1() not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$    perform security.d74_job_judged_v1(candidate.provider_id,candidate.job_id,'intakes',reporting_year,result,
      security.d74_job_inputs_key_v1(candidate.provider_id,'intakes',reporting_year,build));
$e$; v_new := $e$    perform security.d74_job_judged_v1(candidate.provider_id,candidate.job_id,'intakes',reporting_year,result,
      security.d74_job_inputs_key_v1(candidate.provider_id,'intakes',reporting_year,build));
    v_ms:=round(extract(epoch from clock_timestamp()-v_t0)*1000)::integer;
    v_written:=security.admit_job_record_v1(candidate.provider_id,candidate.job_id,'intakes',reporting_year,result,v_ms,
      security.d74_job_inputs_key_v1(candidate.provider_id,'intakes',reporting_year,build));  -- CF-247 s1943
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 3 of security.d74_intakes_tick_v1() not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$  perform security.d74_write_run_record_v1('d74-verified-intakes',started,admissions);  -- CF-247 PR N: telemetry
  return jsonb_build_object('admissions',admissions,'checked',checked);
$e$; v_new := $e$  perform security.d74_write_run_record_v1('d74-verified-intakes',started,admissions);  -- CF-247 PR N: telemetry
  insert into pipeline.admit_tick_runs(tick,ms,jobs_taken,deferred_time,candidates)
    values('intakes',round(extract(epoch from clock_timestamp()-started)*1000)::integer,v_jobs,v_deferred,candidates);
  return jsonb_build_object('admissions',admissions,'checked',checked,'jobs',v_jobs,'deferred_time',v_deferred);
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 4 of security.d74_intakes_tick_v1() not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- 5. bulk admission: rows of courses lacking the field are offered again first
do $edit$
declare v_def text := pg_get_functiondef('security.bulk_admit_tick_v1()'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$     order by s.skipped_at, s.candidate_id
$e$; v_new := $e$     order by coalesce((select security.admit_course_lacks_v1((c0.identity->'course_ids'->>0)::uuid, c0.field, v_year)
                          from pipeline.d74_proved_candidates c0 where c0.id = s.candidate_id
                           and pg_input_is_valid(c0.identity->'course_ids'->>0, 'uuid')), false) desc,  -- CF-247 s1943: missing-field first
              s.skipped_at, s.candidate_id
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 1 of security.bulk_admit_tick_v1() not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- 6. course page cycle: due captures of courses lacking the most fields first (cadence and the daily credit gate unchanged)
do $edit$
declare v_def text := pg_get_functiondef('security.course_page_cycle_tick_v1()'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$       order by o.rk, t.capture_at nulls first, t.course_id
       limit v_batch * 3$e$; v_new := $e$       order by security.admit_course_missing_v1(t.course_id, security.d74_reporting_year_v1()) desc,  -- CF-247 s1943: courses lacking the most fields first
                o.rk, t.capture_at nulls first, t.course_id
       limit v_batch * 3$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 1 of security.course_page_cycle_tick_v1() not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- 7. C23 batch check: links under scope links; superseded rows counted apart; an outcome beside all_pass
do $edit$
declare v_def text := pg_get_functiondef('security.c23_batch_check_v2(uuid)'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$  v_scope := case b.field when 'deadline' then 'intakes' when 'duration' then 'course_facts' else b.field end;
$e$; v_new := $e$  v_scope := case b.field when 'deadline' then 'intakes' when 'duration' then 'course_facts' when 'official_link' then 'links' else b.field end;  -- CF-247 s1943: link writers record scope links
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 1 of security.c23_batch_check_v2(uuid) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$           'pass', case when count(*) = 0 then null else bool_and(y->>'read_back' = 'showing') end,
$e$; v_new := $e$           'pass', case when count(*) = 0 then null else bool_and(y->>'read_back' = 'showing') end,
           'superseded', count(*) filter (where y->>'read_back' = 'superseded'),  -- CF-247 s1943
           'accounted', case when count(*) = 0 then null else bool_and(y->>'read_back' in ('showing', 'superseded')) end,
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 2 of security.c23_batch_check_v2(uuid) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$    'all_pass', coalesce((a->>'pass')::boolean, false) and coalesce((s->>'pass')::boolean, false) and coalesce((c->>'pass')::boolean, false)
$e$; v_new := $e$    'outcome', case  -- CF-247 s1943: superseded is its own outcome, never a pass
                 when coalesce((a->>'pass')::boolean, false) and coalesce((s->>'pass')::boolean, false) and coalesce((c->>'pass')::boolean, false)
                      and coalesce((d->>'pass')::boolean, false) and b.state in ('done', 'stopped') then 'passed'
                 when coalesce((a->>'pass')::boolean, false) and coalesce((s->>'pass')::boolean, false) and coalesce((c->>'pass')::boolean, false)
                      and coalesce((d->>'accounted')::boolean, false) and b.state in ('done', 'stopped') then 'superseded'
                 else 'failed' end,
    'all_pass', coalesce((a->>'pass')::boolean, false) and coalesce((s->>'pass')::boolean, false) and coalesce((c->>'pass')::boolean, false)
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 3 of security.c23_batch_check_v2(uuid) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- 8. C23 recorder: superseded rows with proven lineage; the one-off re-evaluation queue; the outcome recorded
do $edit$
declare v_def text := pg_get_functiondef('security.c23_record_v2(integer,numeric)'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$  v_stop text := 'queue_empty'; v_total integer; v_done integer; v_capped boolean := false; v_halt boolean := false;
$e$; v_new := $e$  v_stop text := 'queue_empty'; v_total integer; v_done integer; v_capped boolean := false; v_halt boolean := false;
  v_rep uuid; v_sup integer := 0; v_requeued integer := 0;  -- CF-247 s1943
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 1 of security.c23_record_v2(integer,numeric) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$       and (c.batch_id is null
            or (not c.all_pass and coalesce(x.completed_at, x.created_at)
                  > now() - make_interval(hours => security.pipeline_num_v1('d74.c23_recheck_hours', 48)::integer)))
     order by (c.batch_id is null) desc, (p.last_progress_at is null) desc, p.last_progress_at, c.recorded_at nulls first, x.created_at
$e$; v_new := $e$       and (c.batch_id is null
            or (not c.all_pass and coalesce(x.completed_at, x.created_at)
                  > now() - make_interval(hours => security.pipeline_num_v1('d74.c23_recheck_hours', 48)::integer)
                and c.recorded_at < now() - make_interval(mins => security.pipeline_num_v1('d74.c23_recheck_minutes', 60)::integer))  -- CF-247 s1943: a failed batch rests between re-evaluations
            or exists (select from pipeline.c23_recheck_queue rq where rq.batch_id = x.id and rq.done_at is null))  -- CF-247 s1943 (item 9): once, whatever its age
     order by (c.batch_id is null) desc, exists (select from pipeline.c23_recheck_queue rq where rq.batch_id = x.id and rq.done_at is null) desc,
              (p.last_progress_at is null) desc, p.last_progress_at, c.recorded_at nulls first, x.created_at
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 2 of security.c23_record_v2(integer,numeric) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$          v_rb := security.c23_row_readback_v1(case when b.field = 'fees' then 'fees' else 'intakes' end, r.row_id, v_payload -> 'w', v_payload -> 'z');
$e$; v_new := $e$          v_rb := security.c23_row_readback_v1(case when b.field = 'fees' then 'fees' else 'intakes' end, r.row_id, v_payload -> 'w', v_payload -> 'z');
          -- CF-247 s1943 (item 8): a row no longer active is 'superseded' only when a recorded supersede names it and its replacement line ends in an active row
          if v_rb->>'class' = 'not_admitted' then
            v_rep := security.c23_replacement_v1(case when b.field = 'fees' then 'fees' else 'intakes' end, r.row_id);
            if v_rep is not null then v_rb := jsonb_build_object('class', 'superseded', 'reason', 'replaced_by:' || v_rep); v_sup := v_sup + 1; end if;
          end if;
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 3 of security.c23_record_v2(integer,numeric) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$      insert into pipeline.d74_c23_receipts as x (batch_id, provider_id, field, reporting_year, job_id, batch_state, receipts, sources, refresh, readback, all_pass)
      values (b.id, (v->>'provider_id')::uuid, v->>'field', (v->>'reporting_year')::integer, (v->>'job_id')::uuid, v->>'state',
              v->'receipts', v->'sources', coalesce(v->'refresh', '{}'::jsonb), coalesce(v->'readback', '{}'::jsonb), (v->>'all_pass')::boolean)
      on conflict (batch_id) do update set batch_state = excluded.batch_state, receipts = excluded.receipts, sources = excluded.sources,
             refresh = excluded.refresh, readback = excluded.readback, all_pass = excluded.all_pass, evaluations = x.evaluations + 1, recorded_at = now();
$e$; v_new := $e$      insert into pipeline.d74_c23_receipts as x (batch_id, provider_id, field, reporting_year, job_id, batch_state, receipts, sources, refresh, readback, all_pass, outcome)
      values (b.id, (v->>'provider_id')::uuid, v->>'field', (v->>'reporting_year')::integer, (v->>'job_id')::uuid, v->>'state',
              v->'receipts', v->'sources', coalesce(v->'refresh', '{}'::jsonb), coalesce(v->'readback', '{}'::jsonb), (v->>'all_pass')::boolean, v->>'outcome')
      on conflict (batch_id) do update set batch_state = excluded.batch_state, receipts = excluded.receipts, sources = excluded.sources,
             refresh = excluded.refresh, readback = excluded.readback, all_pass = excluded.all_pass, outcome = excluded.outcome,
             evaluations = x.evaluations + 1, recorded_at = now();
      update pipeline.c23_recheck_queue set done_at = now(), after_outcome = v->>'outcome' where batch_id = b.id and done_at is null;  -- CF-247 s1943
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 4 of security.c23_record_v2(integer,numeric) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$                           and (k.read_back = 'showing' or b.last_eval is null or k.checked_at >= b.last_eval))
$e$; v_new := $e$                           and (k.read_back = 'showing' or b.last_eval is null or k.run_id = v_run))  -- CF-247 s1943: on a re-evaluation a row not showing is checked again in this run (its earlier check was written after the receipt's time)
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 5 of security.c23_record_v2(integer,numeric) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$                                                     and (k.read_back = 'showing' or b.last_eval is null or k.checked_at >= b.last_eval)))
$e$; v_new := $e$                                                     and (k.read_back = 'showing' or b.last_eval is null or k.run_id = v_run)))  -- CF-247 s1943
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 6 of security.c23_record_v2(integer,numeric) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$    'deferred', v_def, 'stop', v_stop, 'ms', round(extract(epoch from clock_timestamp() - t0) * 1000));
$e$; v_new := $e$    'deferred', v_def, 'stop', v_stop, 'superseded_rows', v_sup, 'ms', round(extract(epoch from clock_timestamp() - t0) * 1000));
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 7 of security.c23_record_v2(integer,numeric) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- 9. data delivery: every part runs only when its measured time fits what the statement limit leaves
do $edit$
declare v_def text := pg_get_functiondef('security.data_delivery_refresh_v1(boolean)'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$  if v_hist_due and to_regnamespace('cron') is not null then
$e$; v_new := $e$  if v_hist_due and to_regnamespace('cron') is not null
     and security.data_delivery_fits_v1('jobs', (select r.took_ms from pipeline.data_delivery_job_runs r where r.singleton)) then  -- CF-247 s1943
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 1 of security.data_delivery_refresh_v1(boolean) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$      continue when not p_force and exists (select 1 from pipeline.data_delivery_helper_snapshots x where x.helper = v_h and coalesce(x.failed_at, x.measured_at) >= now() - make_interval(mins => v_every));
$e$; v_new := $e$      continue when not p_force and exists (select 1 from pipeline.data_delivery_helper_snapshots x where x.helper = v_h and coalesce(x.failed_at, x.measured_at) >= now() - make_interval(mins => v_every));
      continue when not security.data_delivery_fits_v1('helper:' || v_h, (select x.took_ms from pipeline.data_delivery_helper_snapshots x where x.helper = v_h));  -- CF-247 s1943
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 2 of security.data_delivery_refresh_v1(boolean) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$    begin
      perform security.pim_consumer_sample_v1(null);
$e$; v_new := $e$    begin
      if security.data_delivery_fits_v1('consumer_sample', null) then perform security.data_delivery_timed_v1('consumer_sample'); end if;  -- CF-247 s1943
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 3 of security.data_delivery_refresh_v1(boolean) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$    declare v_ops jsonb; v_o0 timestamptz := clock_timestamp();
    begin
      v_ops := security.data_delivery_jobs_v1();
$e$; v_new := $e$    declare v_ops jsonb; v_o0 timestamptz := clock_timestamp();
    begin
      if not security.data_delivery_fits_v1('operations_jobs', (select x.took_ms from pipeline.pim_jobs_snapshot x where x.singleton)) then raise exception using errcode = 'P0S43', message = 'DEFERRED'; end if;  -- CF-247 s1943
      v_ops := security.data_delivery_jobs_v1();
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 4 of security.data_delivery_refresh_v1(boolean) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$    exception when others then
      insert into pipeline.pim_jobs_snapshot as x(singleton, took_ms, error, failed_at)
$e$; v_new := $e$    exception when sqlstate 'P0S43' then null;  -- CF-247 s1943: deferred to the next run, the last snapshot stays
    when others then
      insert into pipeline.pim_jobs_snapshot as x(singleton, took_ms, error, failed_at)
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 5 of security.data_delivery_refresh_v1(boolean) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$    declare v_pim jsonb; v_p0 timestamptz := clock_timestamp();
    begin
      v_pim := security.pim_progress_v1() || jsonb_build_object('excluded', security.pim_excluded_gaps_v1(), 'lifecycle', security.pim_lifecycle_v1(), 'refresh', security.pim_refresh_v1(), 'operations', security.pim_operations_v1());
      update pipeline.data_delivery_job_runs set pim = v_pim, pim_measured_at = clock_timestamp(), pim_took_ms = (extract(epoch from clock_timestamp() - v_p0) * 1000)::int,
             pim_error = null, pim_failed_at = null where singleton;
    exception when others then
      update pipeline.data_delivery_job_runs set pim_took_ms = (extract(epoch from clock_timestamp() - v_p0) * 1000)::int, pim_error = left(sqlerrm, 300), pim_failed_at = clock_timestamp() where singleton;
    end;
$e$; v_new := $e$    -- CF-247 s1943 (item 10): the PIM snapshot is made of five parts, each counted on its own when its measured time fits what the statement limit
    -- leaves; the snapshot the screen reads is replaced only when all five parts are fresh, so a partial count never overwrites the last complete one
    perform security.data_delivery_pim_parts_v1(p_force, v_every);
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 6 of security.data_delivery_refresh_v1(boolean) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$    select d.stream, d.measure, d.sql, d.hours from (
$e$; v_new := $e$    select d.stream, d.measure, d.sql, d.hours, r.took_ms from (
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 7 of security.data_delivery_refresh_v1(boolean) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$  loop
    v_t0 := clock_timestamp();
    begin
      v_rows := security.lane_funnel_eval_v1(m.sql, m.hours);
$e$; v_new := $e$  loop
    exit when not security.data_delivery_fits_v1('measure', m.took_ms);  -- CF-247 s1943: the rest stay due for the next run
    v_t0 := clock_timestamp();
    begin
      v_rows := security.lane_funnel_eval_v1(m.sql, m.hours);
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1943: edit 8 of security.data_delivery_refresh_v1(boolean) not found exactly once'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

do $own2$
declare f text;
begin
  foreach f in array array['security.admit_field_candidates_v1(integer,integer)', 'security.admit_intake_candidates_v1(integer,integer)',
                           'security.admit_fees_english_tick_v2()', 'security.admit_intakes_tick_v2()'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
end $own2$;

-- 10. C23 progress: outcome counts and the re-evaluation queue (keys of v1 kept)
create or replace function security.c23_progress_v1()
returns jsonb language sql stable security definer set search_path = '' as $f$
  with eligible as (
    select x.id, x.created_at, (c.batch_id is null) is_new
      from pipeline.d74_field_batches x left join pipeline.d74_c23_receipts c on c.batch_id = x.id
     where x.state in ('done', 'stopped')
       and exists (select from pipeline.d74_row_dispositions d where d.batch_id = x.id and d.receipt_id is not null)
       and (c.batch_id is null or (not c.all_pass and coalesce(x.completed_at, x.created_at)
              > now() - make_interval(hours => security.pipeline_num_v1('d74.c23_recheck_hours', 48)::integer))
            or exists (select from pipeline.c23_recheck_queue q where q.batch_id = x.id and q.done_at is null))),
  rows_left as (
    select count(*) n from eligible g join pipeline.d74_row_dispositions d on d.batch_id = g.id and d.receipt_id is not null
     where not exists (select from pipeline.c23_row_checks k where k.batch_id = g.id and k.receipt_id = d.receipt_id)),
  hour as (select coalesce(sum(rows_checked), 0) rows_h, coalesce(sum(batches_recorded), 0) batches_h, count(*) runs_h
             from pipeline.c23_runs where started_at > now() - interval '1 hour')
  select jsonb_build_object(
    'batches_remaining', (select count(*) from eligible), 'batches_never_checked', (select count(*) from eligible where is_new),
    'rows_remaining_unchecked', (select n from rows_left),
    'batches_committed', (select count(*) from pipeline.d74_c23_receipts), 'batches_passed', (select count(*) from pipeline.d74_c23_receipts where all_pass),
    'batches_superseded', (select count(*) from pipeline.d74_c23_receipts where not all_pass and outcome = 'superseded'),  -- CF-247 s1943
    'batches_failed', (select count(*) from pipeline.d74_c23_receipts where not all_pass and coalesce(outcome, 'failed') = 'failed'),
    'recheck_queued', (select count(*) from pipeline.c23_recheck_queue where done_at is null),
    'recheck_done', (select count(*) from pipeline.c23_recheck_queue where done_at is not null),
    'recheck_outcomes', (select coalesce(jsonb_object_agg(o, n), '{}'::jsonb) from (select coalesce(after_outcome, 'pending') o, count(*) n from pipeline.c23_recheck_queue group by 1) z),
    'rows_checked_total', (select count(*) from pipeline.c23_row_checks),
    'rows_last_hour', (select rows_h from hour), 'batches_last_hour', (select batches_h from hour), 'runs_last_hour', (select runs_h from hour),
    'oldest_backlog_hours', (select round(extract(epoch from now() - min(created_at)) / 3600.0, 1) from eligible where is_new),
    'estimated_clearance_hours', (select case when h.rows_h > 0 then round((select n from rows_left)::numeric / h.rows_h, 1) end from hour h))
$f$;
revoke all on function security.c23_progress_v1() from public, anon, authenticated;

-- 11. every failed C23 receipt is evaluated once more after the accuracy fix (item 9)
insert into pipeline.c23_recheck_queue (batch_id, before_all_pass, before_outcome, before_refresh_pass, before_readback_pass)
select r.batch_id, r.all_pass, coalesce(r.outcome, 'failed'), (r.refresh->>'pass')::boolean, (r.readback->>'pass')::boolean
  from pipeline.d74_c23_receipts r where not r.all_pass
on conflict (batch_id) do nothing;

-- 12. the writer targets call the s1943 ticks
update pipeline.rollup_targets set call_sql = 'select security.admit_fees_english_tick_v2()', call_md5 = md5('select security.admit_fees_english_tick_v2()'),
       note = coalesce(note || ' | ', '') || 'CF-247 s1943 (Platform Admin, PC-OD3-20261213-01): missing-field first, time-bounded jobs (security.admit_fees_english_tick_v2).', updated_at = now()
 where target_code = 'd74-verified-fees-english' and call_sql = 'select security.d74_fields_tick_v1()';
update pipeline.rollup_targets set call_sql = 'select security.admit_intakes_tick_v2()', call_md5 = md5('select security.admit_intakes_tick_v2()'),
       note = coalesce(note || ' | ', '') || 'CF-247 s1943 (Platform Admin, PC-OD3-20261213-01): missing-field first, time-bounded jobs (security.admit_intakes_tick_v2).', updated_at = now()
 where target_code = 'd74-verified-intakes' and call_sql = 'select security.d74_intakes_tick_v1()';
do $t$ begin
  if not exists (select from pipeline.rollup_targets where target_code = 'd74-verified-fees-english' and call_sql = 'select security.admit_fees_english_tick_v2()')
     or not exists (select from pipeline.rollup_targets where target_code = 'd74-verified-intakes' and call_sql = 'select security.admit_intakes_tick_v2()') then
    raise exception 's1943: the writer targets were not repointed'; end if;
end $t$;

-- 13. housekeeping (Decision 260)
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, usage, note, registered_at, updated_at)
values
 ('function', 'security.d74_fields_tick_v1', 'Platform', 'D74 checks', 'The fees and English writer tick (newest job first)', 'active', '{}', null, null, null, '{}'::jsonb,
  'CF-247 s1943: no longer scheduled (security.admit_fees_english_tick_v2 is); kept, unchanged, for Engine control''s kick (security.engine_kick_tick_v1)', now(), now()),
 ('function', 'security.d74_intakes_tick_v1', 'Platform', 'D74 checks', 'The intake writer tick (newest job first)', 'active', '{}', null, null, null, '{}'::jsonb,
  'CF-247 s1943: no longer scheduled (security.admit_intakes_tick_v2 is); kept, unchanged, for Engine control''s kick (security.engine_kick_tick_v1)', now(), now())
on conflict (kind, name) do update set note = coalesce(pipeline.component_register.note || ' | ', '') || excluded.note, updated_at = now();

-- 14. the D74 build key did not move
do $bk$ begin
  if security.d74_build_key_v1() is distinct from current_setting('s1943.build_key', true) then
    raise exception 's1943: the D74 build key moved (% to %)', current_setting('s1943.build_key', true), security.d74_build_key_v1(); end if;
end $bk$;
