-- CF-247 s1947: Engine-AdmissionObservability (one searchable trace from capture to consumer for every admission attempt).
-- Approval (RULE 0.1): Platform Admin, 13 Dec 2026 21:45 AEDT, "I approve Engine-AdmissionObservability by name as ONE consolidated
--   generic Pilot PR. Execute PC-OD3-20261213-08 and PC-OD3-20261213-09." (pasted in the S1-Build chat; recorded in the S1-Build outbox).
-- Gap map (read-only, 13 Dec 2026 21:55 AEDT; F-OPS.07 part 2):
--   * Kept with no purge path: proofs (d74_proved_rows, d74_proved_candidates), dispositions, receipts (admin_control_events),
--     validation outcomes, bulk receipts and skips, proof claims, reader job items and results. rollup_runs is trimmed after
--     rollup.keep_days (14); pg_cron's own run log (cron.job_run_details) goes back 14 days and is the only record of a tick that
--     timed out, because a statement timeout is not caught by the dispatcher and rolls its run row back.
--   * Lost today: the fast-path queue (admit_ready_items) keeps only its latest state, so earlier attempts, waits and holds of an item
--     are overwritten; d74_row_judgements keeps only the latest judgement of a row. No screen joins queued and resolved identity, so a
--     proof credited to a sibling course (the Southern Cross, Torrens and SAE cases) needs hand-written SQL to see.
--   * Not recorded anywhere: commit time (the receipt is written inside the writer's transaction; its time is the receipt time),
--     authenticated HTTP or rendered consumer checks (the validator records the database projection only).
-- What changes (generic engine and operator read; no university, course, URL, code, word list, amount or date in this file; no
--   security.d74_% function and no admission rule or identity rule is changed, so the D74 build key does not move, checked at the end):
--   1. pipeline.admission_trace_events: append-only attempt history of the fast-path queue, written by two statement-level triggers on
--      pipeline.admit_ready_items (one insert per statement, no per-row subtransaction). Stable event key per item, attempt (offers),
--      state and reason, so a replayed or repeated update writes nothing. Events of a rolled-back statement roll back with it (no
--      committed gain), and the failure itself stays in rollup_runs or pg_cron's run log, which the read shows.
--   2. pipeline.admission_reason_catalogue: for every engine reason code, its stage, class (policy hold, unchanged, identity, evidence,
--      no offer, unfinished, failure, admitted), owner, plain explanation and retry condition. An unknown reason is shown as
--      unclassified with S1-Build as owner, never dropped.
--   3. security.admission_diagnostics_v1(args): one bounded, paged read over the existing records: summary (sources, freshness,
--      retention, exception classes with count, oldest age, owner and an example trace, unresolved identities, scheduler failures from
--      the independent run log), list (filter by course code, field, reason, class, owner, state, writer path, time; both writer paths),
--      and trace (capture, reader result and build, proof with fresh or reused, queue, attempts, claim, every disposition with the
--      resolved course beside the queued one, judgement, receipt, validation, consumer projection, and the signals that are missing).
--      Quotes, page text and request payloads are never returned; hashes are shortened.
--   4. security/public admin_course_delivery_v1(section, args): the existing Coverage read gains section 'diagnostics' (rank 6,
--      enforced on the server); the one-argument read is unchanged.
--   5. Retention: events older than diagnostics.events_keep_days are trimmed in bounded batches by the existing daily housekeeping
--      trim (security.rollup_runs_trim_v1 gains one call). No new job.
--   No consumer API object, cron job, schedule, protected setting, spend or writer is changed or added. Nothing is dropped or deleted.
-- Replaces: security.rollup_runs_trim_v1 (prosrc md5 74474c01fde44153eb6a59c3d34bd991; body kept, one call added).
-- Retires: nothing.

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.rollup_runs_trim_v1()'::regprocedure;
  if v is distinct from '74474c01fde44153eb6a59c3d34bd991' then raise exception 's1947: security.rollup_runs_trim_v1 is not the reviewed body (%)', v; end if;
  perform set_config('s1947.build_key', security.d74_build_key_v1(), true);
end $guard$;

-- 1. settings (G2)
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'diagnostics.events_keep_days', 'Admission diagnostics: days of attempt history kept',
  'Attempt events of the proof-to-admission queue older than this are removed by the daily housekeeping trim. Receipts, dispositions, proofs and validation outcomes are not affected.',
  'number', to_jsonb(90), 7, 730, 'days', 'D74 checks', 'security.admission_trace_events_trim_v1', 4040, 'CF-247 s1947 Engine-AdmissionObservability (Platform Admin named approval, 13 Dec 2026 21:45)'),
 ('pipeline', 'diagnostics.trim_batch', 'Admission diagnostics: most attempt events removed per trim',
  'Upper bound on attempt events removed in one daily housekeeping run, so the trim stays short.',
  'number', to_jsonb(50000), 1000, 500000, 'events', 'D74 checks', 'security.admission_trace_events_trim_v1', 4041, 'CF-247 s1947 Engine-AdmissionObservability (Platform Admin named approval, 13 Dec 2026 21:45)'),
 ('pipeline', 'diagnostics.page_size', 'Admission diagnostics: rows per page',
  'Rows returned per page by the Admission diagnostics list on Coverage & completeness; the screen pages through the rest on the server.',
  'number', to_jsonb(50), 10, 200, 'rows', 'D74 checks', 'security.admission_diagnostics_v1', 4042, 'CF-247 s1947 Engine-AdmissionObservability (Platform Admin named approval, 13 Dec 2026 21:45)')
on conflict do nothing;

-- 2. attempt history
create table if not exists pipeline.admission_trace_events (
  id bigserial primary key,
  at timestamptz not null default clock_timestamp(),
  trace text not null,
  item_id bigint not null,
  attempt integer not null default 0,
  state text not null,
  reason text,
  run_id bigint,
  receipt_ids bigint[],
  settled_by text,
  event_key text not null
);
comment on table pipeline.admission_trace_events is 'CF-247 s1947: append-only attempt history of the proof-to-admission queue (pipeline.admit_ready_items), one row per change of state, reason, attempt, run or receipt. Written by statement-level triggers; trimmed after diagnostics.events_keep_days by the daily housekeeping trim. Read by security.admission_diagnostics_v1.';
create unique index if not exists admission_trace_events_key on pipeline.admission_trace_events (event_key);
create index if not exists admission_trace_events_item on pipeline.admission_trace_events (item_id, id);
create index if not exists admission_trace_events_at on pipeline.admission_trace_events (at);
revoke all on pipeline.admission_trace_events from public, anon, authenticated;

create or replace function security.admission_trace_capture_v1()
returns trigger language plpgsql security definer set search_path = '' as $f$
begin
  if tg_op = 'INSERT' then
    insert into pipeline.admission_trace_events(trace, item_id, attempt, state, reason, run_id, receipt_ids, settled_by, event_key)
    select 'ar:' || n.id, n.id, coalesce(n.offers, 0), n.state, n.reason, n.run_id, n.receipt_ids, n.settled_by,
           'ar:' || n.id || ':' || coalesce(n.offers, 0) || ':' || n.state || ':' || coalesce(n.reason, '') || ':' || coalesce(n.run_id::text, '') || ':' || coalesce(array_to_string(n.receipt_ids, ','), '')
      from new_rows n
    on conflict (event_key) do nothing;
  else
    insert into pipeline.admission_trace_events(trace, item_id, attempt, state, reason, run_id, receipt_ids, settled_by, event_key)
    select 'ar:' || n.id, n.id, coalesce(n.offers, 0), n.state, n.reason, n.run_id, n.receipt_ids, n.settled_by,
           'ar:' || n.id || ':' || coalesce(n.offers, 0) || ':' || n.state || ':' || coalesce(n.reason, '') || ':' || coalesce(n.run_id::text, '') || ':' || coalesce(array_to_string(n.receipt_ids, ','), '')
      from new_rows n join old_rows o on o.id = n.id
     where (n.state, n.reason, n.offers, n.run_id, n.receipt_ids) is distinct from (o.state, o.reason, o.offers, o.run_id, o.receipt_ids)
    on conflict (event_key) do nothing;
  end if;
  return null;
end $f$;
revoke all on function security.admission_trace_capture_v1() from public, anon, authenticated;

do $t$ begin
  if not exists (select 1 from pg_trigger where tgname = 'admission_trace_ins' and tgrelid = 'pipeline.admit_ready_items'::regclass) then
    create trigger admission_trace_ins after insert on pipeline.admit_ready_items
      referencing new table as new_rows for each statement execute function security.admission_trace_capture_v1();
  end if;
  if not exists (select 1 from pg_trigger where tgname = 'admission_trace_upd' and tgrelid = 'pipeline.admit_ready_items'::regclass) then
    create trigger admission_trace_upd after update on pipeline.admit_ready_items
      referencing old table as old_rows new table as new_rows for each statement execute function security.admission_trace_capture_v1();
  end if;
end $t$;

-- the current state of every existing item is the first event of its history (attempts before this release were not kept)
insert into pipeline.admission_trace_events(at, trace, item_id, attempt, state, reason, run_id, receipt_ids, settled_by, event_key)
select coalesce(i.updated_at, i.queued_at, now()), 'ar:' || i.id, i.id, coalesce(i.offers, 0), i.state, i.reason, i.run_id, i.receipt_ids, i.settled_by,
       'ar:' || i.id || ':' || coalesce(i.offers, 0) || ':' || i.state || ':' || coalesce(i.reason, '') || ':' || coalesce(i.run_id::text, '') || ':' || coalesce(array_to_string(i.receipt_ids, ','), '')
  from pipeline.admit_ready_items i
on conflict (event_key) do nothing;

-- 3. reason catalogue
create table if not exists pipeline.admission_reason_catalogue (
  reason text primary key,
  stage text not null,
  class text not null check (class in ('admitted','unchanged','policy_hold','evidence','identity','no_offer','unfinished','failure')),
  owner text not null,
  explanation text not null,
  retry_condition text not null,
  updated_at timestamptz not null default now()
);
comment on table pipeline.admission_reason_catalogue is 'CF-247 s1947: engine reason codes of the admission path with their stage, class, owner, plain explanation and retry condition, shown by Admission diagnostics on Coverage & completeness. Engine metadata only (no university or course value). A reason not listed is shown as unclassified, owner S1-Build.';
revoke all on pipeline.admission_reason_catalogue from public, anon, authenticated;

insert into pipeline.admission_reason_catalogue(reason, stage, class, owner, explanation, retry_condition) values
 ('ADMITTED', 'receipt', 'admitted', 'none', 'The writer admitted the value and recorded a receipt.', 'none'),
 ('FIELD_ALREADY_FILLED', 'decision', 'unchanged', 'none', 'The course already holds a value for this field; nothing new to write.', 'a changed value on a new capture of the page'),
 ('FIELD_HELD_LEFT_TO_SWEEP', 'decision', 'unchanged', 'none', 'The field is already held for this course; the regular sweep re-checks it.', 'next sweep, or a changed value on the page'),
 ('DUPLICATE_VERIFIED_FEE', 'decision', 'unchanged', 'none', 'The same verified fee is already held.', 'a different value on a new capture'),
 ('DUPLICATE_VERIFIED_IELTS', 'decision', 'unchanged', 'none', 'The same verified English requirement is already held.', 'a different value on a new capture'),
 ('NO_ROW_OFFERED', 'offer', 'no_offer', 'S1-Build', 'The writer finished its pass without deciding a row for this course; often the page row was resolved to a sibling course.', 'identity of the page row reconciled to this course, then re-checked'),
 ('SETTLEMENT_AMBIGUOUS', 'decision', 'failure', 'S1-Build', 'More than one decision matched this proof; it was not counted as a pass.', 'engine review of the competing decisions'),
 ('SUPERSEDE_ROLLED_BACK', 'receipt', 'failure', 'S1-Build', 'A replacement write was rolled back; no change was kept.', 'engine review, then the next writer pass'),
 ('PROOF_CHECKPOINT_PENDING', 'proof', 'unfinished', 'S1-Build', 'Waiting for the page proof of its job to finish.', 'the open page-proof claim closes'),
 ('PROOF_NOT_READY_AFTER_RETRIES', 'proof', 'unfinished', 'S1-Build', 'The page proof did not finish within the allowed offers; held until new evidence.', 'a new capture or a finished page proof'),
 ('CONTINUES_NEXT_RUN', 'offer', 'unfinished', 'S1-Build', 'The writer stopped at its batch or time limit before this proof; it is offered again.', 'next fast-path run'),
 ('CONTINUATION_LIMIT', 'offer', 'unfinished', 'S1-Build', 'Offered the maximum number of times without a decision; held.', 'a new capture of the page'),
 ('OFFICIAL_COURSE_BINDING_MISSING', 'eligible', 'identity', 'UniFinder', 'The course has no confirmed official course page binding.', 'official course page bound for the course'),
 ('MAPPING_VERSION_NOT_QUALIFIED', 'eligible', 'evidence', 'UniFinder', 'The reader mapping version for this university is not qualified.', 'mapping version qualified'),
 ('INTERNATIONAL_VIEW_UNPROVED', 'eligible', 'evidence', 'UniFinder', 'The page was not proved to show the international student view.', 'international view proved by the reader settings'),
 ('DOMESTIC_VIEW_SELECTED', 'eligible', 'evidence', 'UniFinder', 'The capture shows the domestic view.', 'capture of the international view'),
 ('TARGET_YEAR_UNPROVED', 'eligible', 'evidence', 'UniFinder', 'The page does not prove which year the value applies to.', 'year source configured or a page that states the year'),
 ('REPORTING_YEAR_PAGE_UNPROVED', 'eligible', 'evidence', 'UniFinder', 'The page is not proved to be for the reporting year.', 'year source configured or a current page'),
 ('CAMPUS_UNPROVED', 'eligible', 'evidence', 'UniFinder', 'The campus of the row is not proved.', 'campus detail configured or printed on the page'),
 ('QUOTE_NOT_ON_PAGE', 'proof', 'evidence', 'UniFinder', 'The quoted text was not found on the stored page.', 'a new capture or corrected reader rule'),
 ('RULE_B_APPROVED_CALENDAR_REQUIRED', 'eligible', 'policy_hold', 'UniFinder', 'A month-only start needs the university''s approved academic calendar (Rule B).', 'approved calendar registered for the university'),
 ('RULE_B_PERIOD_NOT_IN_QUOTE', 'proof', 'evidence', 'UniFinder', 'The study period is not in the quoted text.', 'reader period phrases configured'),
 ('RULE_B_NO_MATCHING_START', 'eligible', 'evidence', 'UniFinder', 'No calendar start matches the stated period.', 'calendar or period phrases corrected'),
 ('DATE_NOT_IN_QUOTE', 'proof', 'evidence', 'UniFinder', 'The date is not in the quoted text.', 'a new capture or corrected reader rule'),
 ('CALENDAR_QUOTE_NOT_ON_EVIDENCE', 'proof', 'evidence', 'UniFinder', 'The calendar quote is not on its stored document.', 'calendar evidence re-captured'),
 ('FEE_BASIS_UNPROVED', 'proof', 'evidence', 'UniFinder', 'The fee basis (per year, per unit, total) is not proved.', 'fee basis configured or printed'),
 ('FEE_LEVEL_BAND_MISSING', 'eligible', 'evidence', 'UniFinder', 'No fee level band is configured to check the amount against.', 'fee level band configured'),
 ('AUD_VALUE_NOT_IN_QUOTE', 'proof', 'evidence', 'UniFinder', 'The amount is not in the quoted text.', 'a new capture or corrected reader rule'),
 ('IELTS_BLOCK_INCOMPLETE', 'proof', 'evidence', 'UniFinder', 'The English test block on the page is incomplete.', 'reader band detail configured or a complete page'),
 ('IELTS_OVERALL_UNPROVED', 'proof', 'evidence', 'UniFinder', 'The overall IELTS score is not proved.', 'reader rule or page corrected'),
 ('IELTS_COMPONENT_MINIMUM_UNPROVED', 'proof', 'evidence', 'UniFinder', 'The IELTS band minimum is not proved.', 'reader band detail configured'),
 ('TEST_BLOCK_INCOMPLETE', 'proof', 'evidence', 'UniFinder', 'The English test block is incomplete.', 'reader rule or page corrected'),
 ('ELR_NATIVE_EVIDENCE_UNBOUND', 'eligible', 'evidence', 'UniFinder', 'The English evidence is not bound to the course''s own page.', 'evidence bound to the course page'),
 ('FEE_OUTSIDE_LEVEL_BAND', 'decision', 'policy_hold', 'Layer 4 reviewer', 'The amount is outside the expected band for the level; held for review.', 'Layer 4 decision'),
 ('FEE_BASIS_CONFLICT', 'decision', 'policy_hold', 'Layer 4 reviewer', 'Two fee bases conflict; held for review.', 'Layer 4 decision'),
 ('NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING', 'decision', 'policy_hold', 'Layer 4 reviewer', 'The fee conflicts with a held value or lacks its key; on the review list.', 'Layer 4 decision'),
 ('NATIVE_FEE_ROW_REFUSED', 'decision', 'policy_hold', 'Layer 4 reviewer', 'The fee was refused by the writer''s checks.', 'Layer 4 decision'),
 ('CONFLICTING_VERIFIED_AMOUNTS', 'decision', 'policy_hold', 'Layer 4 reviewer', 'Two verified amounts conflict.', 'Layer 4 decision'),
 ('IELTS_BANDS_DIFFER', 'decision', 'policy_hold', 'Layer 4 reviewer', 'The English bands differ from the held requirement.', 'Layer 4 decision'),
 ('TEST_BANDS_DIFFER', 'decision', 'policy_hold', 'Layer 4 reviewer', 'The test bands differ from the held requirement.', 'Layer 4 decision'),
 ('IELTS_QUOTE_OUTSIDE_NATIVE_RANGE', 'decision', 'policy_hold', 'Layer 4 reviewer', 'The quoted score is outside the held range.', 'Layer 4 decision'),
 ('ELR_NATIVE_ADMISSION_HELD', 'decision', 'policy_hold', 'Layer 4 reviewer', 'English admission held for review.', 'Layer 4 decision'),
 ('SOURCE_VALUE_CHANGED', 'decision', 'policy_hold', 'Layer 4 reviewer', 'The page value changed from the held one.', 'Layer 4 decision'),
 ('SOURCE_CHANGED_PRIOR_QUOTE_MISSING', 'decision', 'policy_hold', 'Layer 4 reviewer', 'The page changed and the earlier quote is gone.', 'Layer 4 decision'),
 ('equivalence_not_clean', 'eligible', 'evidence', 'UniFinder', 'Bulk path: the candidate is not a clean equivalent of the held value.', 'a clean candidate on a new capture'),
 ('rules_changed', 'proof', 'unfinished', 'S1-Build', 'Bulk path: the reader rules changed since the candidate was proved; it is re-proved.', 'candidate proved under the current rules'),
 ('candidates', 'offer', 'unfinished', 'S1-Build', 'Bulk path: candidate waiting for its turn.', 'next bulk run'),
 ('same', 'decision', 'unchanged', 'none', 'Bulk path: the value is already held.', 'a changed value on a new capture'),
 ('held', 'decision', 'policy_hold', 'Layer 4 reviewer', 'Bulk path: held by the writer''s checks.', 'Layer 4 decision or new evidence'),
 ('refused', 'decision', 'policy_hold', 'Layer 4 reviewer', 'Bulk path: refused by the writer''s checks.', 'new evidence')
on conflict (reason) do nothing;

-- 4. retention trim (called by the existing daily housekeeping trim)
create or replace function security.admission_trace_events_trim_v1()
returns integer language plpgsql security definer set search_path = '' as $function$
declare v_n integer;
begin
  delete from pipeline.admission_trace_events e
   where e.id in (select x.id from pipeline.admission_trace_events x
                   where x.at < now() - make_interval(days => security.pipeline_num_v1('diagnostics.events_keep_days', 90)::int)
                   order by x.id limit security.pipeline_num_v1('diagnostics.trim_batch', 50000)::int);
  get diagnostics v_n = row_count;
  return v_n;
end $function$;
revoke all on function security.admission_trace_events_trim_v1() from public, anon, authenticated;

create or replace function security.rollup_runs_trim_v1()
returns integer language plpgsql security definer set search_path = '' as $function$
 declare v_n int; begin delete from pipeline.rollup_runs where tick_at < now() - make_interval(days => security.pipeline_num_v1('rollup.keep_days', 14)::int); get diagnostics v_n = row_count; perform security.admission_trace_events_trim_v1(); return v_n; end
$function$;

-- text-like keys are removed from a proof value before it is shown (page text is never returned)
create or replace function security.admission_value_redact_v1(p jsonb)
returns jsonb language sql immutable set search_path = '' as $f$
  select case when jsonb_typeof(p) = 'object' then
           coalesce((select jsonb_object_agg(k, case when jsonb_typeof(v) = 'object' then security.admission_value_redact_v1(v) else v end)
                       from jsonb_each(p) e(k, v) where k !~* '(quote|text|html|raw|snippet|markdown|page|body|context)'), '{}'::jsonb)
         when jsonb_typeof(p) = 'array' then
           coalesce((select jsonb_agg(security.admission_value_redact_v1(x)) from jsonb_array_elements(p) x), '[]'::jsonb)
         else p end;
$f$;
revoke all on function security.admission_value_redact_v1(jsonb) from public, anon, authenticated;

-- 5. the diagnostics read
create or replace function security.admission_diagnostics_v1(p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
declare
  v_args jsonb := coalesce(p_args, '{}'::jsonb);
  v_view text := coalesce(nullif(v_args->>'view', ''), 'summary');
  v_page integer := security.pipeline_num_v1('diagnostics.page_size', 50)::int;
  v_limit integer;
  v_offset integer := greatest(coalesce(nullif(v_args->>'offset', '')::int, 0), 0);
  v_code text := nullif(upper(btrim(coalesce(v_args->>'course', ''))), '');
  v_field text := nullif(v_args->>'field', '');
  v_reason text := nullif(v_args->>'reason', '');
  v_class text := nullif(v_args->>'class', '');
  v_owner text := nullif(v_args->>'owner', '');
  v_state text := nullif(v_args->>'state', '');
  v_writer text := coalesce(nullif(v_args->>'writer', ''), 'any');
  v_from timestamptz := coalesce(nullif(v_args->>'from', '')::timestamptz, now() - interval '7 days');
  v_until timestamptz := coalesce(nullif(v_args->>'until', '')::timestamptz, now());
  v_trace text := nullif(v_args->>'trace', '');
  v_courses uuid[];
  v_out jsonb;
  v_item pipeline.admit_ready_items%rowtype;
  v_bulk pipeline.bulk_admission_receipts%rowtype;
  v_cand bigint;
  v_gaps text[] := '{}';
  v_tbl text;
  v_target text;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then
    raise exception using errcode = '42501', message = 'Access to admission diagnostics is not permitted';
  end if;
  v_limit := least(greatest(coalesce(nullif(v_args->>'limit', '')::int, v_page), 1), 200); -- fixed: page ceiling guards the response size
  if v_code is not null then
    select array_agg(c.id) into v_courses from catalogue.courses c where upper(c.course_code) = v_code;
    v_courses := coalesce(v_courses, '{}');
  end if;

  if v_view = 'summary' then
    with cls as (
      select i.field, coalesce(i.reason, upper(i.state)) as reason, i.state,
             coalesce(rc.class, case when i.state in ('ready','claimed','waiting_proof') then 'unfinished' else 'unclassified' end) as class,
             coalesce(rc.stage, case when i.state in ('ready','claimed') then 'offer' when i.state = 'waiting_proof' then 'proof' else 'decision' end) as stage,
             coalesce(rc.owner, 'S1-Build') as owner, coalesce(rc.explanation, 'Reason not yet classified by the engine.') as explanation,
             coalesce(rc.retry_condition, 'engine classification') as retry_condition,
             count(*) as n, count(*) filter (where i.course_id is null) as unresolved,
             extract(epoch from now() - min(coalesce(i.proof_at, i.queued_at)))::bigint as oldest_age_s, min(i.id) as example
        from pipeline.admit_ready_items i
        left join pipeline.admission_reason_catalogue rc on rc.reason = i.reason
       group by 1,2,3,4,5,6,7,8
    ), bulk as (
      select s.field, s.reason, coalesce(rc.class, 'unclassified') as class, coalesce(rc.owner, 'S1-Build') as owner,
             coalesce(rc.explanation, 'Reason not yet classified by the engine.') as explanation, coalesce(rc.retry_condition, 'engine classification') as retry_condition,
             count(*) as n, extract(epoch from now() - min(s.skipped_at))::bigint as oldest_age_s, min(s.candidate_id) as example
        from pipeline.bulk_admit_skipped s left join pipeline.admission_reason_catalogue rc on rc.reason = s.reason
       group by 1,2,3,4,5,6
    ), bulk_out as (
      select b.field, b.outcome, coalesce(b.reasons[1], b.outcome) as reason, count(*) as n, max(b.received_at) as last_at, max(b.id) as example
        from pipeline.bulk_admission_receipts b where b.received_at >= now() - interval '24 hours' group by 1,2,3
    ), fails as (
      select r.target_code, r.status, count(*) as n, max(r.tick_at) as last_at, max(left(r.error, 160)) as last_error
        from pipeline.rollup_runs r
       where r.tick_at >= now() - interval '24 hours' and r.target_code in ('bulk-admit','validator-batch')
         and r.status not in ('succeeded','ok','deferred','skipped') group by 1,2
    ), cron_fails as (
      select j.jobname, count(*) as n, max(d.start_time) as last_at, max(left(d.return_message, 160)) as last_message
        from cron.job_run_details d join cron.job j on j.jobid = d.jobid
       where d.start_time >= now() - interval '24 hours' and d.status = 'failed' and j.command ~ 'rollup_tick' group by 1
    )
    select jsonb_build_object(
      'view', 'summary', 'as_of', now(),
      'release', jsonb_build_object('migration_head', (select max(version) from supabase_migrations.schema_migrations), 'build_key', security.d74_build_key_v1()),
      'sources', jsonb_build_array(
        jsonb_build_object('source', 'Fast-path queue', 'latest', (select max(updated_at) from pipeline.admit_ready_items), 'rows', (select count(*) from pipeline.admit_ready_items),
                           'oldest', (select min(queued_at) from pipeline.admit_ready_items), 'retention', 'kept; no purge path'),
        jsonb_build_object('source', 'Attempt history', 'latest', (select max(at) from pipeline.admission_trace_events), 'rows', (select count(*) from pipeline.admission_trace_events),
                           'oldest', (select min(at) from pipeline.admission_trace_events), 'retention', security.pipeline_num_v1('diagnostics.events_keep_days', 90)::int || ' days'),
        jsonb_build_object('source', 'Fast-path runs', 'latest', (select max(started_at) from pipeline.admit_ready_runs), 'retention', 'kept; no purge path'),
        jsonb_build_object('source', 'Bulk receipts', 'latest', (select max(received_at) from pipeline.bulk_admission_receipts), 'retention', 'kept; no purge path'),
        jsonb_build_object('source', 'Scheduler run log', 'latest', (select max(tick_at) from pipeline.rollup_runs where target_code = 'bulk-admit'),
                           'retention', security.pipeline_num_v1('rollup.keep_days', 14)::int || ' days'),
        jsonb_build_object('source', 'Independent scheduler log (timeouts)', 'latest', (select max(d.start_time) from cron.job_run_details d join cron.job j on j.jobid = d.jobid where j.command ~ 'rollup_tick'),
                           'oldest', (select min(start_time) from cron.job_run_details), 'retention', 'database scheduler housekeeping (about 14 days observed)'),
        jsonb_build_object('source', 'Commit time', 'latest', null, 'retention', 'not recorded: the receipt time is written inside the writer''s transaction'),
        jsonb_build_object('source', 'Authenticated website and Zoho checks', 'latest', null, 'retention', 'not recorded here: the validator records the database projection only')),
      'classes', coalesce((select jsonb_agg(jsonb_build_object('writer', 'fast', 'field', c.field, 'reason', c.reason, 'state', c.state, 'class', c.class, 'stage', c.stage,
                           'owner', c.owner, 'explanation', c.explanation, 'retry', c.retry_condition, 'count', c.n, 'unresolved', c.unresolved,
                           'oldest_age_s', c.oldest_age_s, 'example', 'ar:' || c.example) order by c.n desc) from cls c), '[]'::jsonb)
                || coalesce((select jsonb_agg(jsonb_build_object('writer', 'bulk', 'field', b.field, 'reason', b.reason, 'state', 'skipped', 'class', b.class, 'stage', 'offer',
                           'owner', b.owner, 'explanation', b.explanation, 'retry', b.retry_condition, 'count', b.n, 'unresolved', 0,
                           'oldest_age_s', b.oldest_age_s, 'example', 'bs:' || b.example) order by b.n desc) from bulk b), '[]'::jsonb),
      'bulk_24h', coalesce((select jsonb_agg(jsonb_build_object('field', o.field, 'outcome', o.outcome, 'reason', o.reason, 'count', o.n, 'last_at', o.last_at, 'example', 'bk:' || o.example) order by o.n desc) from bulk_out o), '[]'::jsonb),
      'unresolved', (select count(*) from pipeline.admit_ready_items where course_id is null),
      'failures', coalesce((select jsonb_agg(jsonb_build_object('target', f.target_code, 'status', f.status, 'count', f.n, 'last_at', f.last_at, 'last_error', f.last_error)) from fails f), '[]'::jsonb),
      'scheduler_failures', coalesce((select jsonb_agg(jsonb_build_object('job', c.jobname, 'count', c.n, 'last_at', c.last_at, 'last_message', c.last_message)) from cron_fails c), '[]'::jsonb),
      'page_size', v_page)
    into v_out;
    return v_out;
  end if;

  if v_view = 'list' then
    with fast as (
      select 'ar:' || i.id as trace, 'fast' as writer, i.field, i.reporting_year, c.course_code as queued_code, i.course_id is null as unresolved,
             i.state, i.reason, coalesce(rc.class, 'unclassified') as class, coalesce(rc.owner, 'S1-Build') as owner, coalesce(rc.stage, 'decision') as stage,
             coalesce(i.offers, 0) as attempts, i.proof_at, i.queued_at, i.selected_at, i.checked_at, coalesce(i.receipt_at, null) as receipt_at,
             coalesce(i.receipt_ids, case when i.receipt_id is not null then array[i.receipt_id] end) as receipts, i.updated_at as at
        from pipeline.admit_ready_items i
        left join catalogue.courses c on c.id = i.course_id
        left join pipeline.admission_reason_catalogue rc on rc.reason = i.reason
       where v_writer in ('any','fast')
         and i.updated_at between v_from and v_until
         and (v_courses is null or i.course_id = any(v_courses))
         and (v_field is null or i.field = v_field) and (v_reason is null or i.reason = v_reason) and (v_state is null or i.state = v_state)
         and (v_class is null or coalesce(rc.class, 'unclassified') = v_class) and (v_owner is null or coalesce(rc.owner, 'S1-Build') = v_owner)
    ), bulk as (
      select 'bk:' || b.id as trace, 'bulk' as writer, b.field, b.reporting_year, c.course_code as queued_code, b.course_id is null as unresolved,
             b.outcome as state, coalesce(b.reasons[1], case when b.outcome = 'same' then 'FIELD_ALREADY_FILLED' when b.outcome = 'admitted' then 'ADMITTED' else b.outcome end) as reason,
             coalesce(rc.class, 'unclassified') as class, coalesce(rc.owner, 'S1-Build') as owner, coalesce(rc.stage, 'decision') as stage,
             1 as attempts, null::timestamptz as proof_at, null::timestamptz as queued_at, null::timestamptz as selected_at, b.received_at as checked_at,
             case when b.outcome = 'admitted' then b.received_at end as receipt_at, case when b.outcome = 'admitted' then array[b.id] end as receipts, b.received_at as at
        from pipeline.bulk_admission_receipts b
        left join catalogue.courses c on c.id = b.course_id
        left join pipeline.admission_reason_catalogue rc on rc.reason = coalesce(b.reasons[1], case when b.outcome = 'same' then 'FIELD_ALREADY_FILLED' when b.outcome = 'admitted' then 'ADMITTED' else b.outcome end)
       where v_writer in ('any','bulk')
         and b.received_at between v_from and v_until
         and (v_courses is null or b.course_id = any(v_courses))
         and (v_field is null or b.field = v_field) and (v_state is null or b.outcome = v_state)
         and (v_reason is null or coalesce(b.reasons[1], case when b.outcome = 'same' then 'FIELD_ALREADY_FILLED' when b.outcome = 'admitted' then 'ADMITTED' else b.outcome end) = v_reason)
         and (v_class is null or coalesce(rc.class, 'unclassified') = v_class) and (v_owner is null or coalesce(rc.owner, 'S1-Build') = v_owner)
    ), allr as (select * from fast union all select * from bulk)
    select jsonb_build_object('view', 'list', 'as_of', now(), 'from', v_from, 'until', v_until, 'offset', v_offset, 'limit', v_limit,
             'total', (select count(*) from allr),
             'rows', coalesce((select jsonb_agg(to_jsonb(r) order by r.at desc) from (select * from allr order by at desc limit v_limit offset v_offset) r), '[]'::jsonb))
      into v_out;
    return v_out;
  end if;

  if v_view = 'trace' and v_trace like 'ar:%' then
    select * into v_item from pipeline.admit_ready_items where id = substr(v_trace, 4)::bigint;
    if not found then return jsonb_build_object('view', 'trace', 'trace', v_trace, 'found', false); end if;
    with proof as (
      select r.created_at, r.reader_build, r.rules_sha, r.proof_version, left(r.evidence_sha256, 12) as evidence_hash, r.route, r.reader_version,
             r.stored_by_job, r.year_source, r.value, null::jsonb as identity, length(r.quote) as quote_chars
        from (select pr.created_at, pr.reader_build, pr.rules_sha, pr.proof_version, pr.evidence_sha256, pr.route, pr.reader_version, pr.stored_by_job,
                     null::text as year_source, pr.value, pr.quote from pipeline.d74_proved_rows pr where v_item.source = 'proved_row' and pr.id = v_item.source_row_id
              union all
              select pc.created_at, pc.reader_build, pc.rules_sha, pc.proof_version, pc.evidence_sha256, pc.route, pc.reader_version, pc.stored_by_job,
                     pc.year_source, pc.value, pc.quote from pipeline.d74_proved_candidates pc where v_item.source <> 'proved_row' and pc.id = v_item.source_row_id) r
    ), cap as (
      select e.captured_at, e.created_at, split_part(split_part(e.source_url, '://', 2), '/', 1) as host, left(e.content_hash, 12) as content_hash
        from pipeline.evidence_artifacts e where e.id = v_item.evidence_id
    ), rdr as (
      select x.recorded_at, x.reader_build, left(x.settings_sha256, 12) as settings_hash, x.status, x.outcome, x.wall_ms, x.callbacks
        from pipeline.reader_job_item_results x, proof p
       where x.job_id = p.stored_by_job and x.evidence_id = v_item.evidence_id and x.route = 'fields_v1' order by x.recorded_at desc limit 1
    ), claims as (
      select k.state, k.claimed_at, k.finished_at, k.attempts, k.rows_proved
        from pipeline.d74_proof_claims k where k.job_id = v_item.job_id and k.field = v_item.field and k.reporting_year = v_item.reporting_year
       order by k.id desc limit 5
    ), batches as (
      select b.id, b.created_at from pipeline.d74_field_batches b
       where b.reporting_year = v_item.reporting_year and b.field = v_item.field and b.provider_id = v_item.provider_id and b.job_id = v_item.job_id
       order by b.created_at desc limit 20
    ), disp as (
      select b.created_at as decided_at, c.course_code as resolved_code, d.course_id = v_item.course_id as same_course, d.reason, nullif(d.writer_reason, '') as writer_reason,
             d.receipt_id, d.proof_ok, d.row_number
        from batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id and d.evidence_id = v_item.evidence_id
        left join catalogue.courses c on c.id = d.course_id
       where (v_item.field = 'intakes' and v_item.ordinal is not null and d.row_number = v_item.ordinal)
          or (not (v_item.field = 'intakes' and v_item.ordinal is not null) and (v_item.course_id is null or d.course_id = v_item.course_id))
    ), rec as (
      select a.id, a.created_at, o.state as validation, o.validated_at, o.latency_ms, o.consumer, o.reason as validation_reason
        from pipeline.admin_control_events a
        left join lateral (select * from pipeline.pilot_write_outcomes w where w.receipt_event_id = a.id order by w.id desc limit 1) o on true
       where a.id = any(coalesce(v_item.receipt_ids, case when v_item.receipt_id is not null then array[v_item.receipt_id] end, '{}'))
    ), jud as (
      select j.reason, j.judged_at from pipeline.d74_row_judgements j
       where j.provider_id = v_item.provider_id and j.field = v_item.field and j.reporting_year = v_item.reporting_year
         and j.evidence_id = v_item.evidence_id and j.row_number = coalesce(v_item.ordinal, v_item.row_number)
    )
    select jsonb_build_object(
      'view', 'trace', 'trace', v_trace, 'found', true, 'as_of', now(), 'writer', 'fast',
      'scope', jsonb_build_object('field', v_item.field, 'year', v_item.reporting_year, 'position', v_item.ordinal, 'job', left(v_item.job_id::text, 8),
                                  'evidence', left(v_item.evidence_id::text, 8),
                                  'queued_code', (select course_code from catalogue.courses where id = v_item.course_id), 'unresolved', v_item.course_id is null,
                                  'resolved_codes', coalesce((select jsonb_agg(distinct d.resolved_code) from disp d where d.resolved_code is not null), '[]'::jsonb)),
      'current', jsonb_build_object('state', v_item.state, 'reason', v_item.reason, 'settled_by', v_item.settled_by, 'attempts', v_item.offers,
                                    'next_at', v_item.next_at, 'age_s', extract(epoch from now() - coalesce(v_item.proof_at, v_item.queued_at))::bigint),
      'owner', coalesce((select jsonb_build_object('class', rc.class, 'stage', rc.stage, 'owner', rc.owner, 'explanation', rc.explanation, 'retry', rc.retry_condition)
                           from pipeline.admission_reason_catalogue rc where rc.reason = v_item.reason),
                        jsonb_build_object('class', 'unclassified', 'owner', 'S1-Build', 'explanation', 'Reason not yet classified by the engine.', 'retry', 'engine classification')),
      'timeline', (
        select coalesce(jsonb_agg(t.e order by t.at nulls last, t.ord), '[]'::jsonb) from (
          select (select captured_at from cap) as at, 1 as ord, jsonb_build_object('stage', 'capture', 'at', (select captured_at from cap), 'host', (select host from cap), 'content_hash', (select content_hash from cap)) as e where exists (select 1 from cap)
          union all select r.recorded_at, 2, jsonb_build_object('stage', 'read', 'at', r.recorded_at, 'reader_build', r.reader_build, 'settings_hash', r.settings_hash, 'status', r.status, 'outcome', r.outcome, 'wall_ms', r.wall_ms, 'callbacks', r.callbacks) from rdr r
          union all select p.created_at, 3, jsonb_build_object('stage', 'proof', 'at', p.created_at, 'reader_build', p.reader_build, 'rules', left(p.rules_sha, 10), 'proof_version', p.proof_version,
                                  'evidence_hash', p.evidence_hash, 'reused', p.stored_by_job is distinct from v_item.job_id, 'year_source', p.year_source, 'quote_chars', p.quote_chars, 'value', security.admission_value_redact_v1(p.value)) from proof p
          union all select v_item.queued_at, 4, jsonb_build_object('stage', 'queued', 'at', v_item.queued_at, 'backfilled', v_item.backfilled, 'source', v_item.source)
          union all select k.claimed_at, 5, jsonb_build_object('stage', 'page proof claim', 'at', k.claimed_at, 'state', k.state, 'finished_at', k.finished_at, 'attempts', k.attempts, 'rows_proved', k.rows_proved) from claims k
          union all select ev.at, 6, jsonb_build_object('stage', 'attempt', 'at', ev.at, 'attempt', ev.attempt, 'state', ev.state, 'reason', ev.reason, 'run', ev.run_id, 'receipts', ev.receipt_ids, 'settled_by', ev.settled_by)
            from pipeline.admission_trace_events ev where ev.item_id = v_item.id
          union all select d.decided_at, 7, jsonb_build_object('stage', 'decision', 'at', d.decided_at, 'resolved_code', d.resolved_code, 'same_course', d.same_course, 'reason', d.reason,
                                  'writer_reason', d.writer_reason, 'receipt', d.receipt_id, 'proof_ok', d.proof_ok, 'row', d.row_number) from disp d
          union all select j.judged_at, 8, jsonb_build_object('stage', 'judgement', 'at', j.judged_at, 'reason', j.reason) from jud j
          union all select r.created_at, 9, jsonb_build_object('stage', 'receipt', 'at', r.created_at, 'receipt', r.id, 'time_kind', 'receipt time (commit time not recorded)') from rec r
          union all select r.validated_at, 10, jsonb_build_object('stage', 'validation', 'at', r.validated_at, 'state', r.validation, 'reason', r.validation_reason, 'latency_ms', r.latency_ms) from rec r where r.validation is not null
          union all select r.validated_at, 11, jsonb_build_object('stage', 'consumers', 'at', r.validated_at, 'projection', r.consumer, 'http', 'not checked') from rec r where r.consumer is not null
        ) t),
      'gaps', to_jsonb(array_remove(array[
          case when not exists (select 1 from cap) then 'capture record not found' end,
          case when not exists (select 1 from rdr) then 'reader result not found for the proving job' end,
          case when not exists (select 1 from proof) then 'proof row not found' end,
          case when not exists (select 1 from disp) and v_item.state not in ('ready','claimed','waiting_proof') then 'no writer decision for this page in the job''s recent batches' end,
          case when exists (select 1 from disp d where d.same_course is false) then 'the page row was decided for another course (queued and resolved identities differ)' end,
          case when exists (select 1 from rec) then 'commit time not recorded (receipt time shown)' end,
          case when exists (select 1 from rec r where r.validation is null) then 'receipt not yet validated' end,
          'attempts before 13 Dec 2026 21:55 AEDT were not kept'
        ], null))
    ) into v_out;
    return v_out;
  end if;

  if v_view = 'trace' and v_trace like 'bk:%' then
    select * into v_bulk from pipeline.bulk_admission_receipts where id = substr(v_trace, 4)::bigint;
    if not found then return jsonb_build_object('view', 'trace', 'trace', v_trace, 'found', false); end if;
    v_tbl := case v_bulk.field when 'fees' then 'catalogue.course_fees' when 'intakes' then 'catalogue.course_intakes'
                               when 'english' then 'catalogue.course_english_requirements' when 'official_link' then 'catalogue.course_links' end;
    v_target := coalesce(v_bulk.detail->'writer'->>'fee_id', v_bulk.detail->'writer'->>'intake_id', v_bulk.detail->'writer'->>'english_id',
                         v_bulk.detail->'writer'->>'link_id', v_bulk.detail->'writer'->>'row_id');
    with cand as (
      select pc.created_at, pc.reader_build, pc.rules_sha, pc.proof_version, left(pc.evidence_sha256, 12) as evidence_hash, pc.year_source, pc.value, length(pc.quote) as quote_chars
        from pipeline.d74_proved_candidates pc where pc.id = v_bulk.candidate_id
    ), cap as (
      select e.captured_at, split_part(split_part(e.source_url, '://', 2), '/', 1) as host, left(e.content_hash, 12) as content_hash
        from pipeline.evidence_artifacts e where e.id = v_bulk.evidence_id
    ), val as (
      select o.state, o.validated_at, o.latency_ms, o.consumer, o.reason, o.receipt_event_id, o.receipt_at from pipeline.pilot_write_outcomes o
       where v_tbl is not null and v_target is not null and o.target_table = v_tbl and o.target_row = v_target order by o.id desc limit 1
    )
    select jsonb_build_object(
      'view', 'trace', 'trace', v_trace, 'found', true, 'as_of', now(), 'writer', 'bulk',
      'scope', jsonb_build_object('field', v_bulk.field, 'year', v_bulk.reporting_year, 'evidence', left(v_bulk.evidence_id::text, 8),
                                  'queued_code', (select course_code from catalogue.courses where id = v_bulk.course_id), 'unresolved', v_bulk.course_id is null,
                                  'resolved_codes', to_jsonb(array_remove(array[(select course_code from catalogue.courses where id = (v_bulk.detail->'writer'->>'course_id')::uuid)], null))),
      'current', jsonb_build_object('state', v_bulk.outcome, 'reason', coalesce(v_bulk.reasons[1], v_bulk.outcome), 'writer', v_bulk."by", 'batch', left(v_bulk.batch_key, 16)),
      'owner', coalesce((select jsonb_build_object('class', rc.class, 'stage', rc.stage, 'owner', rc.owner, 'explanation', rc.explanation, 'retry', rc.retry_condition)
                           from pipeline.admission_reason_catalogue rc where rc.reason = coalesce(v_bulk.reasons[1], case when v_bulk.outcome = 'same' then 'FIELD_ALREADY_FILLED' when v_bulk.outcome = 'admitted' then 'ADMITTED' else v_bulk.outcome end)),
                        jsonb_build_object('class', 'unclassified', 'owner', 'S1-Build', 'explanation', 'Reason not yet classified by the engine.', 'retry', 'engine classification')),
      'timeline', (
        select coalesce(jsonb_agg(t.e order by t.at nulls last, t.ord), '[]'::jsonb) from (
          select c.captured_at as at, 1 as ord, jsonb_build_object('stage', 'capture', 'at', c.captured_at, 'host', c.host, 'content_hash', c.content_hash) as e from cap c
          union all select p.created_at, 3, jsonb_build_object('stage', 'proof', 'at', p.created_at, 'reader_build', p.reader_build, 'rules', left(p.rules_sha, 10), 'proof_version', p.proof_version,
                                  'evidence_hash', p.evidence_hash, 'year_source', p.year_source, 'quote_chars', p.quote_chars, 'value', security.admission_value_redact_v1(p.value)) from cand p
          union all select v_bulk.received_at, 7, jsonb_build_object('stage', 'decision', 'at', v_bulk.received_at, 'outcome', v_bulk.outcome, 'reasons', to_jsonb(v_bulk.reasons), 'writer', v_bulk."by")
          union all select v_bulk.received_at, 9, jsonb_build_object('stage', 'receipt', 'at', v_bulk.received_at, 'receipt', 'bulk ' || v_bulk.id, 'row', left(coalesce(v_target, ''), 8),
                                  'time_kind', 'receipt time (commit time not recorded)') where v_bulk.outcome = 'admitted'
          union all select v.validated_at, 10, jsonb_build_object('stage', 'validation', 'at', v.validated_at, 'state', v.state, 'reason', v.reason, 'latency_ms', v.latency_ms, 'of_receipt', v.receipt_event_id, 'receipt_at', v.receipt_at, 'note', 'latest validation of the written row; it may belong to an earlier receipt of the same row') from val v
          union all select v.validated_at, 11, jsonb_build_object('stage', 'consumers', 'at', v.validated_at, 'projection', v.consumer, 'http', 'not checked') from val v where v.consumer is not null
        ) t),
      'gaps', to_jsonb(array_remove(array[
          case when not exists (select 1 from cap) then 'capture record not found' end,
          case when not exists (select 1 from cand) then 'proved candidate not found' end,
          case when v_bulk.outcome = 'admitted' then 'commit time not recorded (receipt time shown)' end,
          case when v_bulk.outcome = 'admitted' and not exists (select 1 from val) then 'no validation outcome found for the written row' end,
          case when v_bulk.outcome = 'admitted' and exists (select 1 from val v where v.receipt_at < v_bulk.received_at) then 'this bulk receipt is not validated yet; the latest validation of the row belongs to an earlier receipt' end,
          'bulk path keeps one receipt per decision; earlier offers of the candidate are counted in its skip record only'
        ], null))
    ) into v_out;
    return v_out;
  end if;

  if v_view = 'trace' and v_trace like 'bs:%' then
    v_cand := substr(v_trace, 4)::bigint;
    select jsonb_build_object('view', 'trace', 'trace', v_trace, 'found', true, 'as_of', now(), 'writer', 'bulk',
             'scope', jsonb_build_object('field', s.field, 'job', left(s.job_id::text, 8)),
             'current', jsonb_build_object('state', 'skipped', 'reason', s.reason, 'checks', s.checks, 'offered_at', s.offered_at, 'last_checked_at', s.last_checked_at),
             'owner', coalesce((select jsonb_build_object('class', rc.class, 'stage', rc.stage, 'owner', rc.owner, 'explanation', rc.explanation, 'retry', rc.retry_condition)
                                  from pipeline.admission_reason_catalogue rc where rc.reason = s.reason),
                               jsonb_build_object('class', 'unclassified', 'owner', 'S1-Build', 'explanation', 'Reason not yet classified by the engine.', 'retry', 'engine classification')),
             'timeline', jsonb_build_array(
                 jsonb_build_object('stage', 'proof', 'at', (select created_at from pipeline.d74_proved_candidates where id = s.candidate_id)),
                 jsonb_build_object('stage', 'offer', 'at', s.skipped_at, 'outcome', 'skipped', 'reason', s.reason, 'checks', s.checks)),
             'gaps', jsonb_build_array('the bulk skip record keeps its latest reason only'))
      into v_out
      from pipeline.bulk_admit_skipped s where s.candidate_id = v_cand;
    return coalesce(v_out, jsonb_build_object('view', 'trace', 'trace', v_trace, 'found', false));
  end if;

  raise exception using errcode = '22023', message = 'INVALID_INPUT: view must be summary, list or trace (trace ids start ar:, bk: or bs:)';
end $f$;
revoke all on function security.admission_diagnostics_v1(jsonb) from public, anon, authenticated, service_role;
comment on function security.admission_diagnostics_v1(jsonb) is
  'CF-247 s1947 (Engine-AdmissionObservability): Admission diagnostics read (summary, list, trace) over the existing admission records and the attempt history. Rank 6. Quotes and page text are never returned.';

-- 6. the Coverage read gains section diagnostics (rank 6, server-side); the one-argument read is unchanged
create or replace function security.admin_course_delivery_v1(p_section text, p_args jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
begin
  if p_section is distinct from 'diagnostics' then
    return security.admin_course_delivery_v1(p_section);
  end if;
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then
    raise exception using errcode = '42501', message = 'Access to this report section is not permitted';
  end if;
  return security.admission_diagnostics_v1(coalesce(p_args, '{}'::jsonb));
end $f$;
revoke all on function security.admin_course_delivery_v1(text, jsonb) from public, anon, authenticated, service_role;
grant execute on function security.admin_course_delivery_v1(text, jsonb) to authenticated;

create or replace function public.admin_course_delivery_v1(p_section text, p_args jsonb)
returns jsonb language sql stable security invoker set search_path = '' as $f$
  select security.admin_course_delivery_v1(p_section, p_args);
$f$;
revoke all on function public.admin_course_delivery_v1(text, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.admin_course_delivery_v1(text, jsonb) to authenticated;
comment on function public.admin_course_delivery_v1(text, jsonb) is
  'CF-247 s1947: Coverage & completeness read with arguments. Section diagnostics (rank 6): Admission diagnostics summary, list and trace. Other sections pass through to the one-argument read.';
comment on function security.admin_course_delivery_v1(text, jsonb) is
  'CF-247 s1947 (Engine-AdmissionObservability): section diagnostics, rank 6 enforced here; other sections pass to admin_course_delivery_v1(text).';

-- 7. register
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, usage, note, registered_at, updated_at)
values
 ('table', 'pipeline.admission_trace_events', 'Platform', 'D74 checks', 'Attempt history of the proof-to-admission queue for Admission diagnostics', 'active', '{}', null, 's1947', null, '{}'::jsonb, 'CF-247 s1947 Engine-AdmissionObservability', now(), now()),
 ('table', 'pipeline.admission_reason_catalogue', 'Platform', 'D74 checks', 'Reason codes of the admission path with stage, class, owner and retry condition', 'active', '{}', null, 's1947', null, '{}'::jsonb, 'CF-247 s1947 Engine-AdmissionObservability', now(), now()),
 ('function', 'security.admission_diagnostics_v1', 'Platform', 'D74 checks', 'Admission diagnostics read: summary, list and capture-to-consumer trace', 'active', '{}', null, 's1947', null, '{}'::jsonb, 'CF-247 s1947 Engine-AdmissionObservability', now(), now()),
 ('function', 'security.admission_trace_capture_v1', 'Platform', 'D74 checks', 'Statement-level triggers recording queue state changes as attempt events', 'active', '{}', null, 's1947', null, '{}'::jsonb, 'CF-247 s1947 Engine-AdmissionObservability', now(), now()),
 ('function', 'security.admission_trace_events_trim_v1', 'Platform', 'D74 checks', 'Bounded retention trim of attempt events, called by the daily housekeeping trim', 'active', '{}', null, 's1947', null, '{}'::jsonb, 'CF-247 s1947 Engine-AdmissionObservability', now(), now()),
 ('function', 'public.admin_course_delivery_v1(text,jsonb)', 'Platform', 'Admin UI', 'Coverage & completeness read with arguments (Admission diagnostics, rank 6)', 'active', '{}', null, 's1947', null, '{}'::jsonb, 'CF-247 s1947 Engine-AdmissionObservability', now(), now())
on conflict (kind, name) do update set purpose = excluded.purpose, note = coalesce(pipeline.component_register.note || ' | ', '') || excluded.note, updated_at = now();

-- 8. the D74 build key did not move
do $bk$ begin
  if security.d74_build_key_v1() is distinct from current_setting('s1947.build_key', true) then
    raise exception 's1947: the D74 build key moved (% to %)', current_setting('s1947.build_key', true), security.d74_build_key_v1(); end if;
end $bk$;
