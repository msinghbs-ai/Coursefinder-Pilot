-- CF-247 s1944: Engine-ProofToAdmission (proof to admission within a cycle; post-commit validation apart from discovery; unchanged
--   already-filled rows rest; shut gates and refusals rechecked only on change; governed re-verification of native-key conflicts; measures).
-- Approval (RULE 0.1): Platform Admin, 13 Dec 2026 18:34 AEDT, "I approve ONE consolidated global engine PR named Engine-ProofToAdmission"
--   (PC-OD3-20261213-03, pasted in the S1-Build chat). Investigation: admin repo docs/platform/globaled-pim/v7.2/coord-s1/2026-12-13/
--   PROOF-ADMISSION-RECOVERY.md at deeab696; timing: coursefinder-admin PR 2023 comment 7668182984.
-- Measured before (live, read-only, 13 Dec):
--   * One university's 11 fees: proof stored 17:47:13, bulk held them at 17:47:18 (no bound, read coverage page at the evidence address), the D74
--     fee tick was deferred by the scheduler at 17:48, 17:50 and 17:52 and wrote the receipts at 17:53:55 (median 399 s); the receipts were
--     validated only at 18:02:28 (513 s later), because validation runs at the start of the same writer tick that the scheduler kept deferring.
--     The checks themselves took 173 ms on average.
--   * In two hours (17:00 to 19:00) the D74 writers judged 5,407 page rows; 3,331 (62%) were FIELD_ALREADY_FILLED and 2,773 of those
--     repeated an already-filled judgement of the same page row within 72 hours. The repeats are the same stored page judged again by each
--     new reader job once d74.rejudge_unchanged_after_hours (3) has passed; copies under other evidence IDs almost never share a key.
--   * Bulk re-offer: the first 400 skipped rows had been checked 1,830 to 1,899 times each (a shut source gate every minute); 4,294 others
--     once. platform-health-consolidated failed every run since 12 Dec 18:34 on platform_issues_area_check (areas 'boost' and 'Layer 4').
-- What changes (generic engine; no university, course, URL, code, word list, amount or date in this file):
--   1. Every container proof is queued as it is stored (statement triggers on pipeline.d74_proved_candidates and pipeline.d74_proved_rows into
--      pipeline.admit_ready_items: one row per proof or intake ordinal, nothing else in the reader's transaction; a failure there never stops
--      the proof being stored). The release queues the last admit.ready_backfill_days of proofs for courses lacking the field.
--   2. A fast path, security.admit_ready_tick_v1, runs after bulk admission in the existing bulk-admit target (lane B, every minute; no new
--      schedule or cron). First it validates new receipts of any D74 writer through the existing validator (post-commit, bounded, apart from
--      any candidate scan). Then it judges the job-fields with new proofs through the existing D74 writer (security.d74_job_batches_v1, so
--      every identity, source, year, audience, Rule B, lock, fence, supersession and receipt rule is the writer's own), courses lacking the
--      field first across all universities, then the oldest proof. The writer is limited to the claimed proofs' pages and courses (all rows
--      of a course in the job, so competing values stay together). A course that already holds the field is left to the sweeping writers.
--   3. The three D74 batch writers (fees, English, intakes) gain one test at the head of their proof selection, security.admit_row_take_v1:
--      the fast path's scope, and a rest for a row whose last judgement on the same page was FIELD_ALREADY_FILLED under the same D74 judgement
--      key (page content, quote, course field state, links, rules, mapping, settings and write block), up to admit.filled_recheck_hours. A due
--      official-link recheck is always judged. Refused and held rows are not affected: d74.rejudge_unchanged_after_hours still governs them.
--      Their other tests are unchanged. This changes three security.d74_% bodies, so the D74 build key moves once; the s1943 job pickers now
--      also need a due recheck, a course lacking the field or proved rows the job has not judged, so jobs are not judged again only because
--      the key moved.
--   4. Wake on change: a refused proof is rechecked after admit.held_recheck_minutes and offered again only when its D74 judgement key has
--      changed; a proof whose page proof was pending is offered again after admit.proof_wait_seconds. Bulk re-offer checks a shut gate at most
--      every bulk_admit.recheck_minutes, courses lacking the field first, then the longest unchecked.
--   5. Native-key conflicts: security.fee_native_conflicts_v1() lists each still-missing fee whose proven value meets an earlier row on the
--      same key, classified (SAME_TERMS, SAME_TERMS_EVIDENCE_CHANGED, VALUE_OR_BASIS_CONFLICT, LOCKED, GATE_REVIEW). It changes nothing.
--      security.fee_identity_reverify_v2 re-verifies an unverified row only when every guard passes at the call (international tuition, reporting
--      year, no lock, approved source, stored evidence, no other active fee, own-page identity, no competing proven value) and records the
--      caller, decision and reason (v1 recorded fixed labels); v1 is marked retiring. Never automatic. A disputed period stays held.
--   6. Measures: security.proof_admission_measures_v1(since): queue size and oldest wait, proof-to-selected, proof-to-receipt and
--      receipt-to-valid p50 and p95 from stored times, receipts and distinct course-fields per hour across every writer, courses now
--      complete, already-filled share; pipeline.admit_ready_runs has one row per run.
--   7. platform-health-consolidated files Boost issues under 'scheduled jobs' and Layer 4 backlog under 'admission' (both allowed areas).
--   No consumer API object, cron job, protected setting, spend or Firecrawl call is changed or added. Nothing is dropped or deleted.
-- Replaces: security.d74_fee_batch_v1 (prosrc md5 2a473037887d4b50cd5609125224cb83), security.d74_english_batch_v1 (50b873b76ffda21563e7dad5fb22eb4c),
--   security.d74_intake_batch_v1 (32bfbdab23c33c2e660218a953a2c8fb), security.admit_field_candidates_v1 (afb5379af572ec5a513d99d36c0e4296),
--   security.admit_intake_candidates_v1 (365284a97596c8ed59d815a40fe3d1e2), security.bulk_admit_tick_v1 (4385287e7597ef3381538afc6b79fc87),
--   security.platform_health_consolidated_v1 (cf0da5498a702170d46afe408284d130); rollup target bulk-admit also runs
--   security.admit_ready_tick_v1.
-- Retires: security.fee_identity_reverify_v1 (replaced by security.fee_identity_reverify_v2; kept unchanged until its retire date).


do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure;
  if v is distinct from '2a473037887d4b50cd5609125224cb83' then raise exception 's1944: security.d74_fee_batch_v1(uuid,uuid,integer,integer) is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure;
  if v is distinct from '50b873b76ffda21563e7dad5fb22eb4c' then raise exception 's1944: security.d74_english_batch_v1(uuid,uuid,integer,integer) is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure;
  if v is distinct from '32bfbdab23c33c2e660218a953a2c8fb' then raise exception 's1944: security.d74_intake_batch_v1(uuid,uuid,integer,integer) is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.admit_field_candidates_v1(integer,integer)'::regprocedure;
  if v is distinct from 'afb5379af572ec5a513d99d36c0e4296' then raise exception 's1944: security.admit_field_candidates_v1(integer,integer) is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.admit_intake_candidates_v1(integer,integer)'::regprocedure;
  if v is distinct from '365284a97596c8ed59d815a40fe3d1e2' then raise exception 's1944: security.admit_intake_candidates_v1(integer,integer) is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.bulk_admit_tick_v1()'::regprocedure;
  if v is distinct from '4385287e7597ef3381538afc6b79fc87' then raise exception 's1944: security.bulk_admit_tick_v1() is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.platform_health_consolidated_v1()'::regprocedure;
  if v is distinct from 'cf0da5498a702170d46afe408284d130' then raise exception 's1944: security.platform_health_consolidated_v1() is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.fee_identity_reverify_v1(uuid[],text)'::regprocedure;
  if v is distinct from 'b6c37ebae826e5f3a5508ba06b87ee7f' then raise exception 's1944: security.fee_identity_reverify_v1(uuid[],text) is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.d74_job_batches_v1(uuid,uuid,text,integer,integer,timestamp with time zone)'::regprocedure;
  if v is distinct from '13e4ff9613fa378617c121a72148e744' then raise exception 's1944: security.d74_job_batches_v1(uuid,uuid,text,integer,integer,timestamp with time zone) is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.d74_validate_pending_v1(uuid,integer)'::regprocedure;
  if v is distinct from '8d240c58fe3cbcc5864babb11a55594e' then raise exception 's1944: security.d74_validate_pending_v1(uuid,integer) is not the reviewed body (%)', v; end if;
  if exists (select from pg_proc where proname in ('admit_ready_tick_v1', 'admit_row_take_v1') and pronamespace = 'security'::regnamespace) then
    raise notice 's1944: re-run over an earlier copy'; end if;
  perform set_config('s1944.build_key_before', security.d74_build_key_v1(), true);
end $guard$;

-- 1. settings (G2)
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'admit.ready_enabled', 'Proof to admission: fast path on',
  '1 runs the fast path after bulk admission each minute (post-commit validation of new receipts, then the D74 writer on the newest proofs of courses lacking the field). 0 stops it; the sweeping writers carry on unchanged.',
  'number', to_jsonb(1), 0, 1, 'switch', 'D74 checks', 'security.admit_ready_tick_v1', 4020, 'CF-247 s1944 Engine-ProofToAdmission (Platform Admin named approval, PC-OD3-20261213-03, 13 Dec 2026)'),
 ('pipeline', 'admit.ready_seconds', 'Proof to admission: time for the fast path',
  'The fast path starts no new job after this many seconds in a run; each job also starts only when its measured time fits what the statement limit leaves, less the margin.',
  'number', to_jsonb(20), 2, 100, 'seconds', 'D74 checks', 'security.admit_ready_tick_v1', 4021, 'CF-247 s1944 Engine-ProofToAdmission (Platform Admin named approval, PC-OD3-20261213-03, 13 Dec 2026)'),
 ('pipeline', 'admit.ready_jobs_per_run', 'Proof to admission: jobs a run',
  'How many job-fields with new proofs the fast path judges in one run, courses lacking the field first across all universities, then the oldest proof.',
  'number', to_jsonb(4), 1, 20, 'jobs', 'D74 checks', 'security.admit_ready_tick_v1', 4022, 'CF-247 s1944 Engine-ProofToAdmission (Platform Admin named approval, PC-OD3-20261213-03, 13 Dec 2026)'),
 ('pipeline', 'admit.validate_batches_per_run', 'Proof to admission: batches validated a run',
  'Batches awaiting read-back that the fast path validates first in each run (newest receipts first), through the existing validator, before any new judgement.',
  'number', to_jsonb(6), 0, 50, 'batches', 'D74 checks', 'security.admit_ready_tick_v1', 4023, 'CF-247 s1944 Engine-ProofToAdmission (Platform Admin named approval, PC-OD3-20261213-03, 13 Dec 2026)'),
 ('pipeline', 'admit.proof_wait_seconds', 'Proof to admission: wait for a pending page proof',
  'A proof whose job still has page proofs pending is offered again after this many seconds (the D74 proof claim is made on the first offer).',
  'number', to_jsonb(60), 10, 3600, 'seconds', 'D74 checks', 'security.admit_ready_tick_v1', 4024, 'CF-247 s1944 Engine-ProofToAdmission (Platform Admin named approval, PC-OD3-20261213-03, 13 Dec 2026)'),
 ('pipeline', 'admit.held_recheck_minutes', 'Proof to admission: recheck of a refused proof',
  'A proof the writer refused is checked again after this many minutes; it is offered again only when its D74 judgement key has changed (evidence, field state, links, rules, mapping or write block).',
  'number', to_jsonb(30), 1, 1440, 'minutes', 'D74 checks', 'security.admit_ready_tick_v1', 4025, 'CF-247 s1944 Engine-ProofToAdmission (Platform Admin named approval, PC-OD3-20261213-03, 13 Dec 2026)'),
 ('pipeline', 'admit.held_checks_per_run', 'Proof to admission: refused proofs rechecked a run',
  'How many refused proofs the fast path rechecks in one run, the longest unchecked first.',
  'number', to_jsonb(50), 0, 1000, 'rows', 'D74 checks', 'security.admit_ready_tick_v1', 4026, 'CF-247 s1944 Engine-ProofToAdmission (Platform Admin named approval, PC-OD3-20261213-03, 13 Dec 2026)'),
 ('pipeline', 'admit.filled_recheck_hours', 'D74 writers: rest for unchanged already-filled rows',
  'A page row the writer last judged FIELD_ALREADY_FILLED is not judged again for this many hours while its D74 judgement key is unchanged (same page content, quote, course field state, links, rules, mapping and write block). Refused and held rows keep d74.rejudge_unchanged_after_hours.',
  'number', to_jsonb(72), 1, 720, 'hours', 'D74 checks', 'security.admit_row_take_v1', 4027, 'CF-247 s1944 Engine-ProofToAdmission (Platform Admin named approval, PC-OD3-20261213-03, 13 Dec 2026)'),
 ('pipeline', 'admit.ready_course_reads_per_run', 'Proof to admission: course look-ups a run',
  'New proofs without a course in their identity are matched to a course through the bound course page of their own stored page, at most this many a run.',
  'number', to_jsonb(500), 0, 5000, 'rows', 'D74 checks', 'security.admit_ready_tick_v1', 4028, 'CF-247 s1944 Engine-ProofToAdmission (Platform Admin named approval, PC-OD3-20261213-03, 13 Dec 2026)'),
 ('pipeline', 'admit.ready_park_per_run', 'Proof to admission: proofs of filled courses set aside a run',
  'New proofs of courses that already hold the field are left to the sweeping writers (refresh and correction), at most this many a run.',
  'number', to_jsonb(2000), 0, 20000, 'rows', 'D74 checks', 'security.admit_ready_tick_v1', 4029, 'CF-247 s1944 Engine-ProofToAdmission (Platform Admin named approval, PC-OD3-20261213-03, 13 Dec 2026)'),
 ('pipeline', 'admit.ready_backfill_days', 'Proof to admission: look-back of the release backfill',
  'At release (and when security.admit_ready_backfill_v1 is run) the proofs of this many days for courses lacking the field are queued for the fast path.',
  'number', to_jsonb(7), 0, 30, 'days', 'D74 checks', 'security.admit_ready_backfill_v1', 4030, 'CF-247 s1944 Engine-ProofToAdmission (Platform Admin named approval, PC-OD3-20261213-03, 13 Dec 2026)'),
 ('pipeline', 'bulk_admit.recheck_minutes', 'Bulk admission: recheck of a shut source gate',
  'A proof passed over because its job''s proof source was shut is checked again after this many minutes, courses lacking the field first, then the longest unchecked (before s1944 the same 400 rows were checked every minute).',
  'number', to_jsonb(30), 1, 1440, 'minutes', 'D74 checks', 'security.bulk_admit_tick_v1', 4031, 'CF-247 s1944 Engine-ProofToAdmission (Platform Admin named approval, PC-OD3-20261213-03, 13 Dec 2026)')
on conflict do nothing;

-- 2. tables
create table if not exists pipeline.admit_ready_items (
  id bigserial primary key,
  provider_id uuid not null,
  job_id uuid not null,
  field text not null check (field in ('fees', 'english', 'intakes')),
  reporting_year integer not null,
  evidence_id uuid not null,
  source text not null check (source in ('candidate', 'proved_row')),
  source_row_id bigint not null,
  ordinal integer,
  course_id uuid,
  course_checked boolean not null default false,
  backfilled boolean not null default false,
  proof_at timestamptz not null,
  queued_at timestamptz not null default clock_timestamp(),
  state text not null default 'ready' check (state in ('ready', 'claimed', 'waiting_proof', 'written', 'held', 'judged', 'already_filled', 'not_lacking')),
  reason text,
  attempts integer not null default 0,
  next_at timestamptz,
  run_id bigint,
  selected_at timestamptz,
  batch_id uuid,
  row_number bigint,
  quote text,
  receipt_id bigint,
  receipt_at timestamptz,
  checked_at timestamptz,
  updated_at timestamptz not null default now(),
  unique (source, source_row_id));
create index if not exists admit_ready_items_open_idx on pipeline.admit_ready_items (state, next_at) where state in ('ready', 'waiting_proof', 'held', 'claimed');
create index if not exists admit_ready_items_run_idx on pipeline.admit_ready_items (run_id, job_id, field) where run_id is not null;
create index if not exists admit_ready_items_receipt_idx on pipeline.admit_ready_items (receipt_at) where receipt_at is not null;
create index if not exists admit_ready_items_job_idx on pipeline.admit_ready_items (provider_id, job_id, field, reporting_year) where state = 'ready';
comment on table pipeline.admit_ready_items is 'CF-247 s1944 (Engine-ProofToAdmission): one row per container proof (pipeline.d74_proved_candidates for fees and English, pipeline.d74_proved_rows for intake ordinals) from the moment it is stored. The fast path (security.admit_ready_tick_v1) judges them through the existing D74 writer, courses lacking the field first, and records the outcome, receipt and times (proof, queued, selected, receipt). Never read by the consumer API.';

create table if not exists pipeline.admit_ready_job_timings (
  job_id uuid not null,
  field text not null,
  reporting_year integer not null,
  last_ms integer not null,
  max_ms integer not null,
  runs integer not null default 1,
  last_at timestamptz not null default now(),
  primary key (job_id, field, reporting_year));
comment on table pipeline.admit_ready_job_timings is 'CF-247 s1944: the measured time of each fast-path job (limited to its claimed proofs), kept apart from pipeline.admit_job_timings (whole jobs). The fast path starts a job only when the larger of its last two fast-path runs (or, before its first, its whole-job time) fits what the statement limit leaves. Never read by the consumer API.';

create table if not exists pipeline.admit_ready_runs (
  id bigserial primary key,
  started_at timestamptz not null default clock_timestamp(),
  ms integer,
  validated integer,
  woken integer,
  resolved integer,
  parked integer,
  jobs integer,
  deferred_time integer,
  claimed integer,
  written integer);
comment on table pipeline.admit_ready_runs is 'CF-247 s1944: one row per fast-path run: batches validated, refused proofs woken, courses resolved, proofs set aside, jobs judged and deferred for time, proofs claimed and receipts written. Never read by the consumer API.';

alter table pipeline.bulk_admit_skipped add column if not exists last_checked_at timestamptz;
comment on column pipeline.bulk_admit_skipped.last_checked_at is 'CF-247 s1944: when the row''s source gate was last checked; a shut gate is checked again after bulk_admit.recheck_minutes.';

-- 3. new functions
create or replace function security.admit_field_missing_v1(p_course uuid, p_field text, p_year integer)
 returns boolean language sql stable security definer set search_path to ''
as $f$
  -- CF-247 s1944: an active course open to international students with no active value for the field (fees, intakes and official_link as
  -- security.admit_course_lacks_v1; English: no active English requirement)
  select case when p_field = 'english'
              then exists (select from catalogue.courses c where c.id = p_course and c.lifecycle_status = 'active' and c.open_to_international is true)
               and not exists (select from catalogue.course_english_requirements e where e.course_id = p_course and e.status = 'active')
              else security.admit_course_lacks_v1(p_course, p_field, p_year) end
$f$;

create or replace function security.admit_row_take_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_evidence uuid, p_row bigint,
                                                     p_course uuid, p_quote text)
 returns boolean language plpgsql volatile security definer set search_path to '' cost 5
as $f$
-- CF-247 s1944: which proved page rows the D74 writers judge. Called from the proof selection of security.d74_fee_batch_v1, d74_english_batch_v1
-- and d74_intake_batch_v1, before their own tests (which are unchanged).
declare v_scope text := nullif(current_setting('admit.scope', true), ''); v_prev record;
begin
  -- 1. a fast-path run judges only the rows its claimed proofs name: the same stored page, or any row of the same course in the job (so every
  --    competing value of a course is judged together, as before)
  if v_scope is not null then
    if not exists (select from pipeline.admit_ready_items i
                    where i.run_id = v_scope::bigint and i.job_id = p_job and i.field = p_field
                      and (i.evidence_id = p_evidence or (p_course is not null and i.course_id = p_course))) then
      return false;
    end if;
  end if;
  -- 2. a row whose last judgement on this page was FIELD_ALREADY_FILLED rests while its D74 judgement key is unchanged, up to
  --    admit.filled_recheck_hours; a due official-link recheck is always judged. Refused and held rows are not affected.
  select j.reason, j.judged_at, j.judgement_key into v_prev from pipeline.d74_row_judgements j
   where (j.provider_id, j.field, j.reporting_year, j.evidence_id, j.row_number) = (p_provider, p_field, p_year, p_evidence, p_row);
  if found and v_prev.reason = 'FIELD_ALREADY_FILLED'
     and v_prev.judged_at > now() - make_interval(hours => security.pipeline_num_v1('admit.filled_recheck_hours', 72)::integer)
     and v_prev.judgement_key = security.d74_judgement_key_v1(p_provider, p_job, p_field, p_year, p_evidence, p_row, p_course, p_quote)
     and not security.d74_official_link_recheck_ready_v1(p_provider, p_job, p_year, p_field, p_evidence, p_row) then
    return false;
  end if;
  return true;
end $f$;

create or replace function security.admit_ready_capture_candidates_tg_v1()
 returns trigger language plpgsql security definer set search_path to ''
as $f$
begin
  -- CF-247 s1944: a stored fee or English proof is queued at once (one row per proof; nothing else runs in the reader's transaction)
  begin
    insert into pipeline.admit_ready_items (provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, course_id, proof_at)
    select n.provider_id, n.stored_by_job, n.field, n.reporting_year, n.evidence_id, 'candidate', n.id,
           case when jsonb_typeof(n.identity->'course_ids') = 'array' and jsonb_array_length(n.identity->'course_ids') = 1
                 and pg_input_is_valid(n.identity->'course_ids'->>0, 'uuid') then (n.identity->'course_ids'->>0)::uuid end,
           n.created_at
      from new_rows n
     where n.field in ('fees', 'english') and n.why is null and n.provider_id is not null and n.stored_by_job is not null
       and n.evidence_id is not null and n.reporting_year is not null
    on conflict (source, source_row_id) do nothing;
  exception when others then
    raise warning 'CF-247 s1944: proof queue capture skipped (%)', sqlerrm;  -- the proof itself is stored; the sweeping writers still reach it
  end;
  return null;
end $f$;

create or replace function security.admit_ready_capture_rows_tg_v1()
 returns trigger language plpgsql security definer set search_path to ''
as $f$
begin
  -- CF-247 s1944: a stored intake proof ordinal is queued at once (one row per ordinal)
  begin
    insert into pipeline.admit_ready_items (provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, ordinal, proof_at)
    select n.provider_id, n.stored_by_job, n.field, n.reporting_year, n.evidence_id, 'proved_row', n.id, n.ordinal, n.created_at
      from new_rows n
     where n.field = 'intakes' and n.why is null and n.provider_id is not null and n.stored_by_job is not null
       and n.evidence_id is not null and n.reporting_year is not null
    on conflict (source, source_row_id) do nothing;
  exception when others then
    raise warning 'CF-247 s1944: proof queue capture skipped (%)', sqlerrm;
  end;
  return null;
end $f$;

do $tg$ begin
  if not exists (select from pg_trigger where tgname = 'admit_ready_capture' and tgrelid = 'pipeline.d74_proved_candidates'::regclass) then
    create trigger admit_ready_capture after insert on pipeline.d74_proved_candidates
      referencing new table as new_rows for each statement execute function security.admit_ready_capture_candidates_tg_v1();
  end if;
  if not exists (select from pg_trigger where tgname = 'admit_ready_capture' and tgrelid = 'pipeline.d74_proved_rows'::regclass) then
    create trigger admit_ready_capture after insert on pipeline.d74_proved_rows
      referencing new table as new_rows for each statement execute function security.admit_ready_capture_rows_tg_v1();
  end if;
end $tg$;

create or replace function security.admit_ready_backfill_v1(p_days integer)
 returns jsonb language plpgsql security definer set search_path to ''
as $f$
-- CF-247 s1944: queue the stored proofs of the look-back for courses lacking the field now (newest proof per page and course); idempotent.
-- The lacking courses are read once per field (as security.admit_field_missing_v1), then joined.
declare v_year integer := security.d74_reporting_year_v1(); v_since timestamptz := now() - make_interval(days => greatest(0, coalesce(p_days, 0)));
        v_c integer; v_r integer;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  insert into pipeline.admit_ready_items (provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, course_id, proof_at, backfilled)
  with o as (select c.id course_id from catalogue.courses c where c.lifecycle_status = 'active' and c.open_to_international is true),
  l as (
  select o.course_id, 'fees'::text field from o
   where not exists (select from catalogue.course_fees x where x.course_id = o.course_id and x.status = 'active' and x.fee_type = 'provider_current_tuition'
                       and x.audience = 'international' and x.fee_year = v_year and x.amount > 0 and x.currency_code = 'AUD'
                       and x.basis is not null and x.evidence_id is not null)
  union all
  select o.course_id, 'intakes' from o
   where not exists (select from catalogue.course_intakes x where x.course_id = o.course_id and x.status = 'active' and x.intake_year = v_year
                       and x.start_date >= make_date(v_year, 1, 1) and x.start_date < make_date(v_year + 1, 1, 1) and x.evidence_id is not null)
  union all
  select o.course_id, 'english' from o
   where not exists (select from catalogue.course_english_requirements e where e.course_id = o.course_id and e.status = 'active'))
  select x.provider_id, x.stored_by_job, x.field, x.reporting_year, x.evidence_id, 'candidate', x.id, x.course_id, x.created_at, true
    from (select distinct on (c.field, c.evidence_id, (c.identity->'course_ids'->>0)) c.*, (c.identity->'course_ids'->>0)::uuid course_id
            from pipeline.d74_proved_candidates c
           where c.created_at >= v_since and c.reporting_year = v_year and c.field in ('fees', 'english') and c.why is null
             and c.provider_id is not null and c.stored_by_job is not null and c.evidence_id is not null
             and jsonb_typeof(c.identity->'course_ids') = 'array' and jsonb_array_length(c.identity->'course_ids') = 1
             and pg_input_is_valid(c.identity->'course_ids'->>0, 'uuid')
           order by c.field, c.evidence_id, (c.identity->'course_ids'->>0), c.created_at desc) x
    join l on l.course_id = x.course_id and l.field = x.field
  on conflict (source, source_row_id) do nothing;
  get diagnostics v_c = row_count;
  insert into pipeline.admit_ready_items (provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, ordinal, course_id, course_checked, proof_at, backfilled)
  with o as (select c.id course_id from catalogue.courses c where c.lifecycle_status = 'active' and c.open_to_international is true),
  l as (
  select o.course_id, 'fees'::text field from o
   where not exists (select from catalogue.course_fees x where x.course_id = o.course_id and x.status = 'active' and x.fee_type = 'provider_current_tuition'
                       and x.audience = 'international' and x.fee_year = v_year and x.amount > 0 and x.currency_code = 'AUD'
                       and x.basis is not null and x.evidence_id is not null)
  union all
  select o.course_id, 'intakes' from o
   where not exists (select from catalogue.course_intakes x where x.course_id = o.course_id and x.status = 'active' and x.intake_year = v_year
                       and x.start_date >= make_date(v_year, 1, 1) and x.start_date < make_date(v_year + 1, 1, 1) and x.evidence_id is not null)
  union all
  select o.course_id, 'english' from o
   where not exists (select from catalogue.course_english_requirements e where e.course_id = o.course_id and e.status = 'active'))
  select x.provider_id, x.stored_by_job, x.field, x.reporting_year, x.evidence_id, 'proved_row', x.id, x.ordinal, x.course_id, true, x.created_at, true
    from (select distinct on (r.evidence_id, r.ordinal, b.course_id) r.*, b.course_id
            from pipeline.d74_proved_rows r
            join pipeline.coverage_course_pages b on b.evidence_id = r.evidence_id and b.status = 'bound'
            join l on l.course_id = b.course_id and l.field = 'intakes'
           where r.created_at >= v_since and r.reporting_year = v_year and r.field = 'intakes' and r.why is null
             and r.provider_id is not null and r.stored_by_job is not null
           order by r.evidence_id, r.ordinal, b.course_id, r.created_at desc) x
  on conflict (source, source_row_id) do nothing;
  get diagnostics v_r = row_count;
  return jsonb_build_object('fees_english', v_c, 'intakes', v_r, 'since', v_since);
end $f$;

create or replace function security.admit_ready_tick_v1()
 returns jsonb language plpgsql security definer set search_path to ''
as $f$
-- CF-247 s1944 (Engine-ProofToAdmission): runs after bulk admission in the bulk-admit target (lane B, every minute; no new schedule).
--   1. validates new receipts first, through the existing validator (security.d74_validate_pending_v1), separately from any candidate scan;
--   2. wakes refused proofs whose D74 judgement key changed, and offers proofs whose page proof was pending again;
--   3. matches proofs without a course to the course bound to their own stored page; sets aside proofs of courses that already hold the field
--      (the sweeping writers keep refresh and correction);
--   4. judges the job-fields with new proofs through the existing D74 writer (security.d74_job_batches_v1), limited to the claimed proofs'
--      pages and courses: courses lacking the field first across all universities, then the oldest proof; each job starts only when its
--      measured time fits what the statement limit leaves.
declare
  v_year integer := security.d74_reporting_year_v1();
  v_started timestamptz := clock_timestamp();
  v_cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('admit.ready_seconds', 20));
  v_margin numeric := security.pipeline_num_v1('rollup.timeout_margin_seconds', 10);
  v_rows integer := security.pipeline_num_v1('d74.field_rows_per_batch', 40)::integer;
  v_wait integer := security.pipeline_num_v1('admit.proof_wait_seconds', 60)::integer;
  v_countries text[] := array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)));  -- Rule 0 item 7
  v_run bigint; v_qualified text; g record; b record; r jsonb; v_left numeric; v_exp numeric; v_ids uuid[];
  v_validated integer := 0; v_woken integer := 0; v_resolved integer := 0; v_parked integer := 0; v_jobs integer := 0; v_deferred integer := 0;
  v_claimed integer := 0; v_written integer := 0; v_n integer; v_out jsonb := '[]'::jsonb; v_t0 timestamptz; v_ms integer; v_cj integer;
begin
  if security.pipeline_num_v1('admit.ready_enabled', 1) < 1 then return jsonb_build_object('ready', jsonb_build_object('off', true)); end if;
  if not pg_try_advisory_xact_lock(hashtext('admit-ready-tick')) then return jsonb_build_object('ready', jsonb_build_object('busy', true)); end if;
  select q.validator_md5 into v_qualified from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1;
  if v_qualified is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('ready', jsonb_build_object('status', 'held', 'reason', 'VALIDATOR_QUALIFICATION_REQUIRED'));
  end if;
  insert into pipeline.admit_ready_runs (started_at) values (v_started) returning id into v_run;

  -- 1. post-commit validation of new receipts (batches written by earlier, committed runs of any D74 writer)
  for b in select x.id from pipeline.d74_field_batches x
            where x.state = 'awaiting_readback' and x.field in ('fees', 'english', 'intakes')
            order by (x.last_readback_at is null) desc, x.created_at
            limit security.pipeline_num_v1('admit.validate_batches_per_run', 6)::integer
            for update skip locked
  loop
    exit when clock_timestamp() >= v_cutoff;
    perform security.d74_validate_pending_v1(b.id, security.pipeline_num_v1('d74.field_readbacks_per_batch', 20)::integer);
    v_validated := v_validated + 1;
  end loop;

  -- 2. proofs whose page proof was pending are offered again; refused proofs wake only when their judgement key changed
  update pipeline.admit_ready_items i set state = 'ready', updated_at = now() where i.state = 'waiting_proof' and i.next_at <= now();
  with h as (
    select i.id from pipeline.admit_ready_items i
     where i.state = 'held' and i.row_number is not null and i.reporting_year = v_year
       and i.reason = any (security.d74_write_refusal_reasons_v1())
       and coalesce(i.checked_at, i.updated_at) < now() - make_interval(mins => security.pipeline_num_v1('admit.held_recheck_minutes', 30)::integer)
     order by coalesce(i.checked_at, i.updated_at), i.id
     limit security.pipeline_num_v1('admit.held_checks_per_run', 50)::integer
     for update skip locked
  ), k as (
    select i.id, j.judgement_key is distinct from security.d74_judgement_key_v1(i.provider_id, i.job_id, i.field, i.reporting_year, i.evidence_id,
                                                                                i.row_number, i.course_id, i.quote) changed
      from h join pipeline.admit_ready_items i on i.id = h.id
      left join pipeline.d74_row_judgements j
        on (j.provider_id, j.field, j.reporting_year, j.evidence_id, j.row_number) = (i.provider_id, i.field, i.reporting_year, i.evidence_id, i.row_number)
  ), u as (
    update pipeline.admit_ready_items i set state = case when k.changed then 'ready' else 'held' end, checked_at = now(), updated_at = now(),
           next_at = null, run_id = case when k.changed then null else i.run_id end
      from k where i.id = k.id
    returning k.changed
  )
  select count(*) filter (where changed) into v_woken from u;

  -- 3. the course of a proof without one: the course bound to its own stored page (one course only); proofs of courses holding the field rest
  with n as (
    select i.id, i.evidence_id from pipeline.admit_ready_items i
     where i.state = 'ready' and i.course_id is null and not i.course_checked
     order by i.id limit security.pipeline_num_v1('admit.ready_course_reads_per_run', 500)::integer
     for update skip locked
  ), c as (
    select n.id, (select case when count(distinct p.course_id) = 1 then min(p.course_id::text)::uuid end
                    from pipeline.coverage_course_pages p where p.evidence_id = n.evidence_id and p.status = 'bound') course_id
      from n
  )
  update pipeline.admit_ready_items i set course_id = c.course_id, course_checked = true, updated_at = now() from c where i.id = c.id;
  get diagnostics v_resolved = row_count;
  with p as (
    select i.id from pipeline.admit_ready_items i
     where i.state = 'ready' and i.course_id is not null and i.reporting_year = v_year
       and not security.admit_field_missing_v1(i.course_id, i.field, i.reporting_year)
     order by i.id limit security.pipeline_num_v1('admit.ready_park_per_run', 2000)::integer
     for update skip locked
  )
  update pipeline.admit_ready_items i set state = 'not_lacking', reason = 'FIELD_HELD_LEFT_TO_SWEEP', checked_at = now(), updated_at = now()
    from p where i.id = p.id;
  get diagnostics v_parked = row_count;

  -- 4. judge: courses lacking the field first (all universities), then proofs whose course is unknown; oldest proof first
  for g in
    select x.provider_id, x.job_id, x.field, x.lacking, x.oldest from (
      select i.provider_id, i.job_id, i.field, count(*) filter (where i.course_id is not null) lacking, min(i.proof_at) oldest
        from pipeline.admit_ready_items i
       where i.state = 'ready' and i.reporting_year = v_year and (i.next_at is null or i.next_at <= now())
       group by 1, 2, 3) x
      join catalogue.providers p on p.id = x.provider_id and p.lifecycle_status = 'active'
      join ref.countries country on country.id = p.country_id and country.iso_alpha2 = any (v_countries)
      join ref.provider_types typ on typ.id = p.provider_type_id and typ.code in ('university', 'university_college')
     where security.d74_write_stop_v1(x.provider_id, x.field, v_year) is null and security.engine_pick_ok_v1(x.provider_id)
     order by (x.lacking > 0) desc, x.lacking desc, x.oldest, x.job_id
     limit security.pipeline_num_v1('admit.ready_jobs_per_run', 4)::integer
  loop
    exit when clock_timestamp() >= v_cutoff;
    v_left := security.run_remaining_seconds_v1();
    v_exp := coalesce((select t.max_ms / 1000.0 from pipeline.admit_ready_job_timings t where (t.job_id, t.field, t.reporting_year) = (g.job_id, g.field, v_year)),
                      security.admit_job_expected_seconds_v1(g.job_id, g.field, v_year));  -- the fast path's own measure, else the whole job's
    if v_left is not null and v_left - v_margin < v_exp then v_deferred := v_deferred + 1; continue; end if;
    update pipeline.admit_ready_items i set state = 'claimed', run_id = v_run, selected_at = coalesce(i.selected_at, clock_timestamp()),
           attempts = i.attempts + 1, updated_at = now()
     where i.state = 'ready' and (i.provider_id, i.job_id, i.field, i.reporting_year) = (g.provider_id, g.job_id, g.field, v_year)
       and (i.next_at is null or i.next_at <= now());
    get diagnostics v_n = row_count;
    continue when v_n = 0;
    v_claimed := v_claimed + v_n;
    v_cj := v_n;
    v_jobs := v_jobs + 1;
    v_t0 := clock_timestamp();
    begin
      perform set_config('admit.scope', v_run::text, true);
      r := security.d74_job_batches_v1(g.provider_id, g.job_id, g.field, v_year, v_rows, v_cutoff);
      perform set_config('admit.scope', '', true);
    exception when others then
      perform set_config('admit.scope', '', true);
      r := jsonb_build_object('state', 'error', 'reason', 'WRITER_ERROR: ' || left(sqlerrm, 180));
    end;
    v_ms := round(extract(epoch from clock_timestamp() - v_t0) * 1000)::integer;
    insert into pipeline.admit_ready_job_timings as t (job_id, field, reporting_year, last_ms, max_ms)
    values (g.job_id, g.field, v_year, v_ms, v_ms)
    on conflict (job_id, field, reporting_year) do update set max_ms = greatest(excluded.last_ms, t.last_ms), last_ms = excluded.last_ms,
       runs = t.runs + 1, last_at = now();
    v_ids := array(select x::uuid from jsonb_array_elements_text(coalesce(r->'batch_ids', '[]'::jsonb)) x);
    with disp as (
      select distinct on (i.id) i.id item_id, d.batch_id, d.reason, d.receipt_id, d.row_number, d.quote, d.course_id
        from pipeline.admit_ready_items i
        join pipeline.d74_row_dispositions d on d.batch_id = any (v_ids) and d.evidence_id = i.evidence_id
                                            and (i.course_id is null or d.course_id = i.course_id)
       where i.run_id = v_run and i.state = 'claimed' and (i.provider_id, i.job_id, i.field) = (g.provider_id, g.job_id, g.field)
       order by i.id, (d.receipt_id is not null) desc, (d.row_number = i.ordinal) desc nulls last, d.row_number
    ), u as (
      update pipeline.admit_ready_items i set
             state = case when x.receipt_id is not null then 'written' when x.reason = 'FIELD_ALREADY_FILLED' then 'already_filled' else 'held' end,
             reason = x.reason, batch_id = x.batch_id, receipt_id = x.receipt_id,
             receipt_at = case when x.receipt_id is not null then clock_timestamp() end,
             row_number = x.row_number, quote = x.quote, course_id = coalesce(i.course_id, x.course_id), checked_at = now(), updated_at = now()
        from disp x where i.id = x.item_id
      returning x.receipt_id
    )
    select count(*) filter (where receipt_id is not null) into v_n from u;
    v_written := v_written + v_n;
    update pipeline.admit_ready_items i set
           state = case when r->>'reason' = 'PROOF_CHECKPOINT_PENDING' then 'waiting_proof'
                        when r->>'state' in ('busy', 'error') then 'ready'
                        when r->>'state' = 'held' then 'held'
                        else 'judged' end,
           reason = case when r->>'reason' = 'PROOF_CHECKPOINT_PENDING' or r->>'state' in ('busy', 'error', 'held') then r->>'reason'
                         else 'NO_ROW_TAKEN' end,
           next_at = case when r->>'reason' = 'PROOF_CHECKPOINT_PENDING' then now() + make_interval(secs => v_wait)
                          when r->>'state' in ('busy', 'error') then now() + make_interval(secs => least(600, 30 * i.attempts)) end,
           run_id = case when r->>'state' in ('busy', 'error') or r->>'reason' = 'PROOF_CHECKPOINT_PENDING' then null else i.run_id end,
           checked_at = now(), updated_at = now()
     where i.run_id = v_run and i.state = 'claimed' and (i.provider_id, i.job_id, i.field) = (g.provider_id, g.job_id, g.field);
    v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', g.provider_id, 'job_id', g.job_id, 'field', g.field, 'lacking', g.lacking,
                                                           'state', r->>'state', 'reason', r->>'reason', 'batches', r->'batches', 'ms', v_ms, 'claimed', v_cj, 'written', v_n));
  end loop;

  update pipeline.admit_ready_runs set ms = round(extract(epoch from clock_timestamp() - v_started) * 1000)::integer, validated = v_validated,
         woken = v_woken, resolved = v_resolved, parked = v_parked, jobs = v_jobs, deferred_time = v_deferred, claimed = v_claimed, written = v_written
   where id = v_run;
  return jsonb_build_object('ready', jsonb_build_object('run', v_run, 'validated', v_validated, 'woken', v_woken, 'resolved', v_resolved,
                                                        'parked', v_parked, 'jobs', v_jobs, 'deferred_time', v_deferred, 'claimed', v_claimed,
                                                        'written', v_written, 'work', v_out));
end $f$;

create or replace function security.proof_admission_measures_v1(p_since timestamptz default null)
 returns jsonb language sql stable security definer set search_path to ''
as $f$
-- CF-247 s1944: proof to admission, measured from the stored times (proof stored, queued, selected, receipt written, first valid outcome),
-- the queue, every writer's receipts and judgements, and the runs. Nothing is estimated.
with s as (select coalesce(p_since, now() - interval '1 hour') since, now() at_now),
it as (select i.* from pipeline.admit_ready_items i, s where i.receipt_at >= s.since),
lat as (select extract(epoch from i.receipt_at - i.proof_at) p2r, extract(epoch from i.receipt_at - i.queued_at) q2r,
               extract(epoch from i.selected_at - i.proof_at) p2s, extract(epoch from o.first_valid - i.receipt_at) r2v
          from it i left join lateral (select min(v.validated_at) filter (where v.state = 'valid') first_valid
                                         from pipeline.pilot_write_outcomes v where v.receipt_event_id = i.receipt_id) o on true),
q as (select count(*) filter (where state = 'ready') ready, count(*) filter (where state = 'claimed') claimed,
             count(*) filter (where state = 'waiting_proof') waiting_proof, count(*) filter (where state = 'held') held,
             round(extract(epoch from now() - min(proof_at) filter (where state in ('ready', 'waiting_proof')))) oldest_wait_s
        from pipeline.admit_ready_items),
ev as (select e.id, e.area, (e.detail->>'course_id')::uuid course_id, e.created_at from pipeline.admin_control_events e, s
        where e.action = 'pilot_write_v1' and e.created_at >= s.since and pg_input_is_valid(e.detail->>'course_id', 'uuid')),
jd as (select b.field, d.reason from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id, s
        where b.created_at >= s.since and b.field in ('fees', 'english', 'intakes')),
yr as (select security.d74_reporting_year_v1() y)
select jsonb_build_object(
  'since', (select since from s), 'measured_at', (select at_now from s),
  'queue', (select to_jsonb(q) from q),
  'fast_path', jsonb_build_object(
     'receipts', (select count(*) from lat),
     'proof_to_receipt_s', (select jsonb_build_object('p50', round(percentile_cont(0.5) within group (order by p2r)::numeric, 1),
                                                       'p95', round(percentile_cont(0.95) within group (order by p2r)::numeric, 1),
                                                       'max', round(max(p2r)::numeric, 1)) from lat),
     'proof_to_selected_s', (select jsonb_build_object('p50', round(percentile_cont(0.5) within group (order by p2s)::numeric, 1),
                                                        'p95', round(percentile_cont(0.95) within group (order by p2s)::numeric, 1)) from lat),
     'receipt_to_valid_s', (select jsonb_build_object('n', count(r2v), 'p50', round(percentile_cont(0.5) within group (order by r2v)::numeric, 1),
                                                       'p95', round(percentile_cont(0.95) within group (order by r2v)::numeric, 1)) from lat where r2v is not null),
     'outcomes', (select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) from (select i.state || ':' || coalesce(i.reason, '-') k, count(*) n
                    from pipeline.admit_ready_items i, s where i.updated_at >= s.since and i.state not in ('ready', 'claimed') group by 1) x),
     'runs', (select jsonb_build_object('runs', count(*), 'avg_ms', round(avg(ms)), 'max_ms', max(ms), 'jobs', sum(jobs), 'deferred_time', sum(deferred_time),
                                        'written', sum(written), 'validated', sum(validated))
                from pipeline.admit_ready_runs r, s where r.started_at >= s.since)),
  'all_writers', jsonb_build_object(
     'receipts', (select count(*) from ev),
     'course_fields', (select count(distinct (course_id, area)) from ev),
     'course_fields_per_hour', (select round(count(distinct (course_id, area)) / greatest(extract(epoch from s.at_now - s.since) / 3600.0, 0.01), 1) from ev, s group by s.at_now, s.since),
     'by_area', (select coalesce(jsonb_object_agg(area, n), '{}'::jsonb) from (select area, count(distinct course_id) n from ev group by 1) x),
     'courses_now_complete', (select count(distinct ev.course_id) from ev, yr
                               where not security.admit_course_lacks_v1(ev.course_id, 'official_link', yr.y)
                                 and not security.admit_course_lacks_v1(ev.course_id, 'fees', yr.y)
                                 and not security.admit_course_lacks_v1(ev.course_id, 'intakes', yr.y)),
     'judgements', (select count(*) from jd),
     'already_filled', (select count(*) from jd where reason = 'FIELD_ALREADY_FILLED'),
     'already_filled_share_pct', (select round(100.0 * count(*) filter (where reason = 'FIELD_ALREADY_FILLED') / nullif(count(*), 0), 1) from jd)))
$f$;

create or replace function security.fee_native_conflicts_v1()
 returns table(course_id uuid, course_code text, provider_id uuid, fee_id uuid, fee_status text, held_amount numeric, held_basis text,
               held_evidence_id uuid, proposed_amount numeric, proposed_basis text, proposed_evidence_id uuid, attempts bigint, last_attempt_at timestamptz,
               original_identity boolean, locked boolean, approved_source boolean, classification text)
 language sql stable security definer set search_path to ''
as $f$
-- CF-247 s1944: one line per still-missing 2027 international fee whose proven value meets an earlier row on the same native key (the write
-- prefilter refuses it as NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING). A review list only: it changes nothing. SAME_TERMS cases may go to the governed
-- re-verification (security.fee_identity_reverify_v2) with a reason; VALUE_OR_BASIS_CONFLICT stays held for an evidence-based decision.
with y as (select security.d74_reporting_year_v1() y),
a as (select b.provider_id, b.created_at, d.course_id, d.evidence_id, d.proposed_value
        from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id, y
       where b.created_at >= now() - interval '7 days' and b.field = 'fees' and b.reporting_year = y.y and d.proof_ok
         and d.reason = 'NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING'),  -- fixed: the D74 reason this list reviews, and its seven-day look-back
h as (select distinct on (a.course_id) a.*, count(*) over (partition by a.course_id) n from a order by a.course_id, a.created_at desc)
select c.id, c.course_code, c.provider_id, f.id, f.status, f.amount, f.basis, f.evidence_id,
       (h.proposed_value->>'amount')::numeric, h.proposed_value->>'basis', h.evidence_id, h.n, h.created_at,
       security.fee_own_page_identity_v1(c.id, f.evidence_id),
       exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('all', 'tuition', 'fees')),
       exists (select from search.enrichment_source_gates g where g.source_id = f.source_id and g.projection_code = 'courses'
                 and g.domain_code = 'provider_current_tuition' and g.gate_status = 'approved'),
       case when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('all', 'tuition', 'fees')) then 'LOCKED'
            when f.status <> 'unverified' then 'GATE_REVIEW'
            when f.basis is distinct from h.proposed_value->>'basis' or f.amount is distinct from (h.proposed_value->>'amount')::numeric then 'VALUE_OR_BASIS_CONFLICT'
            when f.evidence_id is distinct from h.evidence_id then 'SAME_TERMS_EVIDENCE_CHANGED'
            else 'SAME_TERMS' end
  from h cross join y
  join catalogue.courses c on c.id = h.course_id
  join catalogue.course_fees f on f.course_id = c.id and f.source_fee_key = upper(c.course_code) || ':d74:' || y.y
 where security.admit_course_lacks_v1(c.id, 'fees', y.y)
$f$;

create or replace function security.fee_identity_reverify_v2(p_fee_ids uuid[], p_reason text, p_decision text, p_by text)
 returns jsonb language plpgsql security definer set search_path to ''
as $f$
-- CF-247 s1944: the governed re-verification of an unverified 2027 international fee row. Every guard is checked again at the call; a row that
-- fails any guard is left as it is and listed with its reason. The caller, decision and reason are recorded on each audit event (security.
-- fee_identity_reverify_v1 recorded fixed labels). Never automatic: a person or lane calls it with a reason.
declare f record; v_year integer := security.d74_reporting_year_v1(); v_now text; v_why text; v_out jsonb := '[]'::jsonb; v_active integer := 0;
        v_courses uuid[] := '{}';
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_decision, ''))) < 3 or length(btrim(coalesce(p_by, ''))) < 3 then
    raise exception 'INVALID_INPUT: give the decision and who calls' using errcode = '22023'; end if;
  if cardinality(coalesce(p_fee_ids, '{}')) > security.pipeline_num_v1('fees.identity_reverify_max', 100) then
    raise exception 'INVALID_INPUT: too many rows a call (fees.identity_reverify_max)' using errcode = '22023'; end if;
  for f in select x.* from catalogue.course_fees x where x.id = any (p_fee_ids) order by x.id for update loop
    v_why := case
      when f.status <> 'unverified' then 'NOT_UNVERIFIED'
      when f.fee_type <> 'provider_current_tuition' or f.audience <> 'international' then 'NOT_INTERNATIONAL_TUITION'
      when f.fee_year is distinct from v_year then 'NOT_REPORTING_YEAR'
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = f.course_id and l.field in ('all', 'tuition', 'fees')) then 'MANUAL_LOCK'
      when not exists (select from search.enrichment_source_gates g where g.source_id = f.source_id and g.projection_code = 'courses'
                         and g.domain_code = 'provider_current_tuition' and g.gate_status = 'approved') then 'SOURCE_NOT_APPROVED'
      when not exists (select from pipeline.evidence_artifacts e where e.id = f.evidence_id and e.storage_path is not null and e.content_hash is not null) then 'EVIDENCE_NOT_STORED'
      when exists (select from catalogue.course_fees o where o.course_id = f.course_id and o.id <> f.id and o.status = 'active'
                     and o.audience = 'international' and o.fee_type = 'provider_current_tuition' and o.fee_year = f.fee_year) then 'ANOTHER_ACTIVE_FEE'
      when not security.fee_own_page_identity_v1(f.course_id, f.evidence_id) then 'IDENTITY_NOT_PROVED'
      when exists (select from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
                    where d.course_id = f.course_id and b.field = 'fees' and b.reporting_year = f.fee_year and d.proof_ok
                      and b.created_at >= now() - interval '7 days'  -- fixed: the same seven-day look-back as security.fee_native_conflicts_v1
                      and ((d.proposed_value->>'amount')::numeric is distinct from f.amount or d.proposed_value->>'basis' is distinct from f.basis)) then 'COMPETING_PROVEN_VALUE'
      end;
    if v_why is null then
      update catalogue.course_fees set status = 'active', updated_at = now() where id = f.id;  -- the identity and year gates on the table decide
      select x.status into v_now from catalogue.course_fees x where x.id = f.id;
      if v_now = 'active' then v_active := v_active + 1; v_courses := v_courses || f.course_id; else v_why := 'TABLE_GATE_REFUSED'; end if;
      insert into pipeline.admin_control_events(area, action, target, detail, actor)
      values ('fees', 'fee_identity_reverify', f.id::text,
              jsonb_build_object('table', 'catalogue.course_fees', 'row_id', f.id, 'course_id', f.course_id, 'field', 'status',
                                 'before', jsonb_build_object('status', f.status), 'after', jsonb_build_object('status', v_now),
                                 'own_page_identity', true, 'reason', p_reason, 'decision', p_decision, 'by', p_by, 'route', 'security.fee_identity_reverify_v2',
                                 'guards', 'unverified, international tuition, reporting year, no lock, approved source, stored evidence, no other active fee, own-page identity, no competing proven value',
                                 'reverse', jsonb_build_object('status', 'unverified')), null);
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('fee_id', f.id, 'key', f.source_fee_key,
                                                           'status', coalesce(v_now, f.status), 'refused', v_why));
    v_now := null;
  end loop;
  if cardinality(v_courses) > 0 then perform security.gdam_publish_v1(v_courses, 'courses', 'fees'); end if;
  return jsonb_build_object('active', v_active, 'rows', v_out);
end $f$;
revoke all on function security.fee_identity_reverify_v2(uuid[], text, text, text) from public;
grant execute on function security.fee_identity_reverify_v2(uuid[], text, text, text) to service_role;
revoke all on function security.admit_ready_backfill_v1(integer) from public;
grant execute on function security.admit_ready_backfill_v1(integer) to service_role;
revoke all on function security.admit_ready_tick_v1() from public;
revoke all on function security.admit_row_take_v1(uuid, uuid, text, integer, uuid, bigint, uuid, text) from public;
revoke all on function security.proof_admission_measures_v1(timestamptz) from public;
grant execute on function security.proof_admission_measures_v1(timestamptz) to service_role;
revoke all on function security.fee_native_conflicts_v1() from public;
grant execute on function security.fee_native_conflicts_v1() to service_role;


-- 4. the three D74 batch writers: one test at the head of the proof selection (scope; unchanged already-filled rows rest)

do $edit$
declare v_def text := pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$      where security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'fees',p.evidence_id,p.row_number) or security.d74_row_retry_due_v1($e$; v_new := $e$      where security.admit_row_take_v1(p_provider,p_job,'fees',p_year,p.evidence_id,p.row_number,p.course_id,p.quote)  -- CF-247 s1944: the fast path's scope; unchanged already-filled rows rest
        and (security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'fees',p.evidence_id,p.row_number) or security.d74_row_retry_due_v1($e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 1 of % not found exactly once', 'security.d74_fee_batch_v1(uuid,uuid,integer,integer)'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$          and (d.evidence_id,d.row_number)=(p.evidence_id,p.row_number))
  ), unique_fees as ($e$; v_new := $e$          and (d.evidence_id,d.row_number)=(p.evidence_id,p.row_number)))
  ), unique_fees as ($e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 2 of % not found exactly once', 'security.d74_fee_batch_v1(uuid,uuid,integer,integer)'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

do $edit$
declare v_def text := pg_get_functiondef('security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$    where security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'english',p.evidence_id,p.row_number) or security.d74_row_retry_due_v1($e$; v_new := $e$    where security.admit_row_take_v1(p_provider,p_job,'english',p_year,p.evidence_id,p.row_number,p.course_id,p.quote)  -- CF-247 s1944: the fast path's scope; unchanged already-filled rows rest
      and (security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'english',p.evidence_id,p.row_number) or security.d74_row_retry_due_v1($e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 1 of % not found exactly once', 'security.d74_english_batch_v1(uuid,uuid,integer,integer)'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$        and (d.evidence_id,d.row_number)=(p.evidence_id,p.row_number))
  ), resolved as ($e$; v_new := $e$        and (d.evidence_id,d.row_number)=(p.evidence_id,p.row_number)))
  ), resolved as ($e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 2 of % not found exactly once', 'security.d74_english_batch_v1(uuid,uuid,integer,integer)'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

do $edit$
declare v_def text := pg_get_functiondef('security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$      where security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'intakes',v.evidence_id,v.row_number) or security.d74_row_retry_due_v1($e$; v_new := $e$      where security.admit_row_take_v1(p_provider,p_job,'intakes',p_year,v.evidence_id,v.row_number,v.course_id,v.quote)  -- CF-247 s1944: the fast path's scope; unchanged already-filled rows rest
        and (security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'intakes',v.evidence_id,v.row_number) or security.d74_row_retry_due_v1($e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 1 of % not found exactly once', 'security.d74_intake_batch_v1(uuid,uuid,integer,integer)'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$        and (seen.evidence_id,seen.row_number)=(v.evidence_id,v.row_number))
      order by v.evidence_id,v.row_number$e$; v_new := $e$        and (seen.evidence_id,seen.row_number)=(v.evidence_id,v.row_number)))
      order by v.evidence_id,v.row_number$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 2 of % not found exactly once', 'security.d74_intake_batch_v1(uuid,uuid,integer,integer)'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- 5. the s1943 pickers: a job needs real work, so a moved build key alone does not re-judge it

do $edit$
declare v_def text := pg_get_functiondef('security.admit_field_candidates_v1(integer,integer)'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$      select u.jid, u.fin, security.d74_official_link_recheck_ready_v1(pair.pid, u.jid, p_year, pair.fld) ready,$e$; v_new := $e$      select u.jid, u.fin, coalesce(mw.w, 0) w, security.d74_official_link_recheck_ready_v1(pair.pid, u.jid, p_year, pair.fld) ready,$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 1 of % not found exactly once', 'security.admit_field_candidates_v1(integer,integer)'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$       and (cand.ready or not security.admit_job_resting_v1(pair.pid, cand.jid, pair.fld, p_year, v_key))  -- CF-247 s1943: unchanged no-write work rests
$e$; v_new := $e$       and (cand.ready or not security.admit_job_resting_v1(pair.pid, cand.jid, pair.fld, p_year, v_key))  -- CF-247 s1943: unchanged no-write work rests
       and (cand.ready or cand.w > 0 or cand.ready_rows > 0)  -- CF-247 s1944: a due recheck, a course lacking the field, or proved rows this job has not judged (s1944: a job is not judged again only because the D74 build key moved)
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 2 of % not found exactly once', 'security.admit_field_candidates_v1(integer,integer)'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

do $edit$
declare v_def text := pg_get_functiondef('security.admit_intake_candidates_v1(integer,integer)'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$      select u.jid, u.fin,
             security.d74_official_link_recheck_ready_v1(uni.pid, u.jid, p_year, 'intakes') ready,$e$; v_new := $e$      select u.jid, u.fin, coalesce(mw.w, 0) w,
             security.d74_official_link_recheck_ready_v1(uni.pid, u.jid, p_year, 'intakes') ready,$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 1 of % not found exactly once', 'security.admit_intake_candidates_v1(integer,integer)'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$       and (cand.ready or not security.admit_job_resting_v1(uni.pid, cand.jid, 'intakes', p_year, v_key))  -- CF-247 s1943: unchanged no-write work rests
$e$; v_new := $e$       and (cand.ready or not security.admit_job_resting_v1(uni.pid, cand.jid, 'intakes', p_year, v_key))  -- CF-247 s1943: unchanged no-write work rests
       and (cand.ready or cand.w > 0 or cand.ready_rows > 0)  -- CF-247 s1944: a due recheck, a course lacking the field, or proved rows this job has not judged (s1944: a job is not judged again only because the D74 build key moved)
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 2 of % not found exactly once', 'security.admit_intake_candidates_v1(integer,integer)'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- 6. bulk re-offer: a shut gate is rechecked after bulk_admit.recheck_minutes, longest unchecked first

do $edit$
declare v_def text := pg_get_functiondef('security.bulk_admit_tick_v1()'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$     where s.offered_at is null
$e$; v_new := $e$     where s.offered_at is null
       and (s.last_checked_at is null or s.last_checked_at < now() - make_interval(mins => security.pipeline_num_v1('bulk_admit.recheck_minutes', 30)::integer))  -- CF-247 s1944: a shut gate is not checked every minute
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 1 of % not found exactly once', 'security.bulk_admit_tick_v1()'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$              s.skipped_at, s.candidate_id
$e$; v_new := $e$              coalesce(s.last_checked_at, s.skipped_at), s.candidate_id  -- CF-247 s1944: then the longest unchecked (no row starves)
$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 2 of % not found exactly once', 'security.bulk_admit_tick_v1()'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$    update pipeline.bulk_admit_skipped k set checks = k.checks + 1, reason = coalesce(s.s, k.reason),$e$; v_new := $e$    update pipeline.bulk_admit_skipped k set checks = k.checks + 1, reason = coalesce(s.s, k.reason), last_checked_at = now(),$e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 3 of % not found exactly once', 'security.bulk_admit_tick_v1()'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- 7. platform health: allowed areas

do $edit$
declare v_def text := pg_get_functiondef('security.platform_health_consolidated_v1()'::regprocedure); v_old text; v_new text;
begin
  v_old := $e$'boost:' || r.jobname, 'warning', 'boost', $e$; v_new := $e$'boost:' || r.jobname, 'warning', 'scheduled jobs', $e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 1 of % not found exactly once', 'security.platform_health_consolidated_v1()'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$'layer4_backlog:pending', 'warning', 'Layer 4', $e$; v_new := $e$'layer4_backlog:pending', 'warning', 'admission', $e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 2 of % not found exactly once', 'security.platform_health_consolidated_v1()'; end if;
  v_def := replace(v_def, v_old, v_new);
  v_old := $e$'layer4_backlog:oldest', 'warning', 'Layer 4', $e$; v_new := $e$'layer4_backlog:oldest', 'warning', 'admission', $e$;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's1944: edit 3 of % not found exactly once', 'security.platform_health_consolidated_v1()'; end if;
  v_def := replace(v_def, v_old, v_new);
  execute v_def;
end $edit$;

-- 8. the bulk-admit target runs the fast path after bulk admission (same target, lane and schedule)
update pipeline.rollup_targets
   set call_sql = 'select security.bulk_admit_tick_v1() || security.admit_ready_tick_v1()',
       call_md5 = md5('select security.bulk_admit_tick_v1() || security.admit_ready_tick_v1()'),
       note = coalesce(note || ' | ', '') || 'CF-247 s1944 (Platform Admin, PC-OD3-20261213-03): then the proof-to-admission fast path (security.admit_ready_tick_v1).',
       updated_at = now()
 where target_code = 'bulk-admit' and call_sql = 'select security.bulk_admit_tick_v1()';
do $t$ begin
  if not exists (select from pipeline.rollup_targets where target_code = 'bulk-admit'
                   and call_sql = 'select security.bulk_admit_tick_v1() || security.admit_ready_tick_v1()') then
    raise exception 's1944: the bulk-admit target was not changed'; end if;
end $t$;

-- 9. queue the stored proofs of the look-back for courses lacking the field
do $b$ declare r jsonb; begin
  r := security.admit_ready_backfill_v1(security.pipeline_num_v1('admit.ready_backfill_days', 7)::integer);
  raise notice 's1944 backfill: %', r;
end $b$;

-- 10. housekeeping (Decision 260)
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, usage, note, registered_at, updated_at)
values
 ('function', 'security.admit_ready_tick_v1', 'Platform', 'D74 checks', 'Proof to admission: validates new receipts, then judges new container proofs through the D74 writer, courses lacking the field first', 'active', '{}', null, 's1944', null, '{}'::jsonb, 'Runs in rollup target bulk-admit after bulk admission', now(), now()),
 ('function', 'security.admit_row_take_v1', 'Platform', 'D74 checks', 'Which proved rows the D74 batch writers judge: the fast path''s scope; unchanged already-filled rows rest', 'active', '{}', null, 's1944', null, '{}'::jsonb, 'Called by security.d74_fee_batch_v1, d74_english_batch_v1 and d74_intake_batch_v1', now(), now()),
 ('function', 'security.proof_admission_measures_v1', 'Platform', 'D74 checks', 'Proof-to-admission latency, queue age, receipts and course-fields per hour, already-filled share', 'active', '{}', null, 's1944', null, '{}'::jsonb, null, now(), now()),
 ('function', 'security.fee_native_conflicts_v1', 'Platform', 'D74 checks', 'Review list of still-missing fees blocked by an earlier row on the same native key, classified', 'active', '{}', null, 's1944', null, '{}'::jsonb, null, now(), now()),
 ('function', 'security.fee_identity_reverify_v2', 'Platform', 'D74 checks', 'Governed re-verification of an unverified fee row: every guard checked at the call; caller, decision and reason recorded', 'active', '{security.fee_identity_reverify_v1}', null, 's1944', null, '{}'::jsonb, null, now(), now()),
 ('function', 'security.fee_identity_reverify_v1', 'Platform', 'D74 checks', 'Re-verification of an unverified fee row (fixed audit labels)', 'retiring', '{}', 'security.fee_identity_reverify_v2', null, current_date + 14, '{}'::jsonb, 'CF-247 s1944: replaced by security.fee_identity_reverify_v2', now(), now()),
 ('function', 'security.admit_ready_backfill_v1', 'Platform', 'D74 checks', 'Queues stored proofs of the look-back for courses lacking the field', 'active', '{}', null, 's1944', null, '{}'::jsonb, null, now(), now()),
 ('function', 'security.admit_field_missing_v1', 'Platform', 'D74 checks', 'Whether an active international course lacks a field (English included)', 'active', '{}', null, 's1944', null, '{}'::jsonb, null, now(), now()),
 ('function', 'security.admit_ready_capture_candidates_tg_v1', 'Platform', 'D74 checks', 'Queues each stored fee or English proof', 'active', '{}', null, 's1944', null, '{}'::jsonb, 'Trigger admit_ready_capture on pipeline.d74_proved_candidates', now(), now()),
 ('function', 'security.admit_ready_capture_rows_tg_v1', 'Platform', 'D74 checks', 'Queues each stored intake proof ordinal', 'active', '{}', null, 's1944', null, '{}'::jsonb, 'Trigger admit_ready_capture on pipeline.d74_proved_rows', now(), now()),
 ('table', 'pipeline.admit_ready_items', 'Platform', 'D74 checks', 'One row per container proof from storage to receipt', 'active', '{}', null, 's1944', null, '{}'::jsonb, null, now(), now()),
 ('table', 'pipeline.admit_ready_job_timings', 'Platform', 'D74 checks', 'Measured time of each fast-path job', 'active', '{}', null, 's1944', null, '{}'::jsonb, null, now(), now()),
 ('table', 'pipeline.admit_ready_runs', 'Platform', 'D74 checks', 'One row per fast-path run', 'active', '{}', null, 's1944', null, '{}'::jsonb, null, now(), now())
on conflict (kind, name) do update set status = excluded.status, replaced_by = excluded.replaced_by, retire_after = excluded.retire_after,
  note = coalesce(pipeline.component_register.note || ' | ', '') || coalesce(excluded.note, 'CF-247 s1944'), updated_at = now();

-- 11. the D74 build key moved once (three batch writers); recorded for the release read-back
do $bk$ begin
  if security.d74_build_key_v1() is not distinct from current_setting('s1944.build_key_before', true) then
    raise exception 's1944: the D74 build key did not move: the writers were not changed'; end if;
  raise notice 's1944: D74 build key % -> %', current_setting('s1944.build_key_before', true), security.d74_build_key_v1();
end $bk$;
