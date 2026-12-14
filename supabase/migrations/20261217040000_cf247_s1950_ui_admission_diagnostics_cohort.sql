-- CF-247 s1950: UI-AdmissionDiagnosticsCohort (a frozen admission cohort, traced key by key to its first failed check).
-- Approval (RULE 0.1): Platform Admin, 14 Dec 2026 12:11 AEDT, "Approve Engine-ValidatorBatchBound and UI-AdmissionDiagnosticsCohort"
--   (PC-V73-20261214-05, relayed by SS-Programme-Control); priority raised by PA-P0-ADMISSION-RECOVERY-01 (14 Dec 2026 12:58 AEDT).
-- Failing case before (S1-Build fixture F3, admin docs/platform/globaled-pim/v7.3/evidence/s1build/f3_fixture.sql): the Admission
--   diagnostics list ordered by time alone and re-read "now" on every page, so a fixed 200-row cohort with live arrivals came back with
--   50 duplicates and totals of 200, 225 and 250. No frozen cohort could be taken from it, and nothing said where each key stopped.
-- What changes (operator read only; no writer, admission rule, identity rule, D74 function, job, setting value, spend or consumer object):
--   1. security.admission_diagnostics_v1, view list: rows are ordered by time and then trace, and the screen can pass the last row it
--      showed (after_at, after_trace) with the frozen from and until it was given. Paging then returns each row of the cohort once.
--      Offset paging without a cursor is unchanged.
--   2. View cohort (security.admission_cohort_v1): a bounded, frozen sample of the proof-to-admission queue (from, until, field,
--      reason, state, unresolved; ordered by id, continued with after_id; at most diagnostics.cohort_max keys). For each key, in order:
--      receipt and validation, proof, page-proof wait, already held, held by its own reason, course identity, offered at all, a writer
--      decision for the page, for the row, for this course. It returns the first failed check, why, how often it was offered
--      (repeats), and counts by first failed check and by why, each with an example trace. No quote, page text or value is returned.
--   3. Index pipeline.d74_field_batches (job, field, year, provider, newest first) for the recent-batch lookup of the cohort and trace views.
--   Rank 6, enforced on the server in both functions. Nothing is dropped or deleted.
-- Replaces: security.admission_diagnostics_v1 (prosrc md5 ebf91717aed12f06e43d4e7830753e68; body kept, cursor and cohort view added).
-- Retires: nothing.

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.admission_diagnostics_v1(jsonb)'::regprocedure;
  if v is distinct from 'ebf91717aed12f06e43d4e7830753e68' then raise exception 's1950: security.admission_diagnostics_v1 is not the reviewed body (%)', v; end if;
  perform set_config('s1950.build_key', security.d74_build_key_v1(), true);
end $guard$;

-- 1. setting (G2)
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'diagnostics.cohort_max', 'Admission diagnostics: keys per cohort read',
  'The largest number of queue keys one cohort read traces to their first failed check; a larger cohort is read in parts.',
  'number', to_jsonb(200), 10, 1000, 'keys', 'D74 checks', 'security.admission_cohort_v1', 4043, 'CF-247 s1950 UI-AdmissionDiagnosticsCohort (Platform Admin named approval, 14 Dec 2026 12:11)')
on conflict do nothing;

-- 2. the cohort read; an index for the recent batches of a job (also used by the trace view)
set local lock_timeout = '5s';  -- fixed: lock wait for the index and the function replace
create index if not exists d74_field_batches_job_recent_idx on pipeline.d74_field_batches (job_id, field, reporting_year, provider_id, created_at desc);
create or replace function security.admission_cohort_v1(p_args jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $c$
declare
  v_args jsonb := coalesce(p_args, '{}'::jsonb);
  v_max integer := least(greatest(coalesce(nullif(v_args->>'limit', '')::int, security.pipeline_num_v1('diagnostics.cohort_max', 200)::int), 1),
                         security.pipeline_num_v1('diagnostics.cohort_max', 200)::int);
  v_field text := nullif(v_args->>'field', '');
  v_reason text := nullif(v_args->>'reason', '');
  v_state text := nullif(v_args->>'state', '');
  v_unresolved boolean := nullif(v_args->>'unresolved', '')::boolean;
  v_from timestamptz := coalesce(nullif(v_args->>'from', '')::timestamptz, now() - interval '7 days');
  v_until timestamptz := coalesce(nullif(v_args->>'until', '')::timestamptz, now());
  v_after bigint := coalesce(nullif(v_args->>'after_id', '')::bigint, 0);
  v_out jsonb;
begin
  -- rank 6 is checked by the caller (security.admission_diagnostics_v1) and again here
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then
    raise exception using errcode = '42501', message = 'Access to admission diagnostics is not permitted';
  end if;
  with s as (
    select i.* from pipeline.admit_ready_items i
     where i.updated_at between v_from and v_until and i.id > v_after
       and (v_field is null or i.field = v_field) and (v_reason is null or i.reason = v_reason) and (v_state is null or i.state = v_state)
       and (v_unresolved is null or (i.course_id is null) = v_unresolved)
     order by i.id limit v_max
  ), jb as (  -- each job's recent batches, read once per job rather than once per key
    select x.provider_id, x.job_id, x.field, x.reporting_year, b.id as batch_id
      from (select distinct s.provider_id, s.job_id, s.field, s.reporting_year from s) x
      cross join lateral (select b.id from pipeline.d74_field_batches b
                           where b.reporting_year = x.reporting_year and b.field = x.field and b.provider_id = x.provider_id and b.job_id = x.job_id
                           order by b.created_at desc limit 20) b  -- fixed: the same recent-batch window as the trace view
  ), k as (
    select s.id, s.field, s.reporting_year, s.state, s.reason, s.settled_by, coalesce(s.offers, 0) as offers, s.ordinal, s.course_id,
           s.course_checked, s.proof_at, s.queued_at, s.updated_at,
           coalesce(s.receipt_ids, case when s.receipt_id is not null then array[s.receipt_id] end, '{}') as receipts,
           coalesce(rc.class, 'unclassified') as class, coalesce(rc.stage, 'decision') as reason_stage,
           (s.source = 'proved_row' and exists (select 1 from pipeline.d74_proved_rows pr where pr.id = s.source_row_id))
             or (s.source <> 'proved_row' and exists (select 1 from pipeline.d74_proved_candidates pc where pc.id = s.source_row_id)) as has_proof,
           (select coalesce(jsonb_agg(x.key order by x.key), '[]'::jsonb) from pipeline.d74_proved_candidates pc, jsonb_object_keys(case when jsonb_typeof(pc.identity) = 'object' then pc.identity else '{}'::jsonb end) x(key)
             where s.source <> 'proved_row' and pc.id = s.source_row_id) as identity_keys,
           d.page_decisions, d.own_decisions, d.own_same_course, d.own_other_course, d.writer_reason,
           o.state as validation, o.reason as validation_reason
      from s
      left join pipeline.admission_reason_catalogue rc on rc.reason = s.reason
      left join lateral (
        select count(*) as page_decisions,
               count(*) filter (where (s.field = 'intakes' and s.ordinal is not null and dd.row_number = s.ordinal)
                                   or (not (s.field = 'intakes' and s.ordinal is not null) and (s.course_id is null or dd.course_id = s.course_id))) as own_decisions,
               count(*) filter (where ((s.field = 'intakes' and s.ordinal is not null and dd.row_number = s.ordinal) or not (s.field = 'intakes' and s.ordinal is not null))
                                  and dd.course_id = s.course_id) as own_same_course,
               count(*) filter (where s.field = 'intakes' and s.ordinal is not null and dd.row_number = s.ordinal and dd.course_id is distinct from s.course_id) as own_other_course,
               max(nullif(coalesce(dd.writer_reason, dd.reason), '')) filter (where dd.course_id = s.course_id) as writer_reason
          from jb join pipeline.d74_row_dispositions dd on dd.batch_id = jb.batch_id and dd.evidence_id = s.evidence_id
         where jb.provider_id = s.provider_id and jb.job_id = s.job_id and jb.field = s.field and jb.reporting_year = s.reporting_year
      ) d on true
      left join lateral (
        select w.state, w.reason from pipeline.pilot_write_outcomes w
         where w.receipt_event_id = any(coalesce(s.receipt_ids, case when s.receipt_id is not null then array[s.receipt_id] end, '{}'))
         order by w.id desc limit 1
      ) o on true
  ), f as (
    select k.*,
      case
        when cardinality(k.receipts) > 0 and k.validation is null then 'validation'
        when cardinality(k.receipts) > 0 and k.validation not in ('valid', 'recovered') then 'validation'
        when cardinality(k.receipts) > 0 then 'retained'
        when not k.has_proof then 'proof'
        when k.state = 'waiting_proof' then 'proof'
        when k.class in ('unchanged') then 'unchanged'
        when k.class in ('policy_hold', 'evidence') then 'hold'
        when k.course_id is null then 'identity'
        when k.state in ('ready', 'claimed') and k.offers = 0 then 'offer_waiting'
        when k.page_decisions = 0 then 'offer'
        when k.own_decisions = 0 then 'offer'
        when k.own_other_course > 0 and k.own_same_course = 0 then 'identity'
        else 'decision'
      end as first_failed,
      case
        when cardinality(k.receipts) > 0 and k.validation is null then 'receipt not yet validated'
        when cardinality(k.receipts) > 0 and k.validation not in ('valid', 'recovered') then 'validation ' || k.validation || coalesce(': ' || k.validation_reason, '')
        when cardinality(k.receipts) > 0 then 'admitted and validated (consumer read not checked here)'
        when not k.has_proof then 'proof row not found'
        when k.state = 'waiting_proof' then 'waiting for its page proof'
        when k.class in ('unchanged') then 'already held: ' || coalesce(k.reason, '')
        when k.class in ('policy_hold', 'evidence') then 'held by its own reason: ' || coalesce(k.reason, '')
        when k.course_id is null and coalesce(k.course_checked, false) then 'proof has no course: the page row matched no unique course'
        when k.course_id is null then 'proof has no course: identity not yet checked'
        when k.state in ('ready', 'claimed') and k.offers = 0 then 'queued, never offered yet'
        when k.page_decisions = 0 then 'writer made no decision for this page in the job''s recent batches'
        when k.own_decisions = 0 then 'writer decided other rows of this page, not this row'
        when k.own_other_course > 0 and k.own_same_course = 0 then 'this row was decided for another course'
        else 'decided for this course without a receipt: ' || coalesce(k.writer_reason, k.reason, 'no reason')
      end as why
      from k
  )
  select jsonb_build_object(
    'view', 'cohort', 'as_of', now(), 'from', v_from, 'until', v_until, 'after_id', v_after, 'limit', v_max,
    'filters', jsonb_strip_nulls(jsonb_build_object('field', v_field, 'reason', v_reason, 'state', v_state, 'unresolved', v_unresolved)),
    'size', (select count(*) from f),
    'next_after_id', (select max(id) from f),
    'by_first_failed', coalesce((select jsonb_object_agg(g.first_failed, g.n) from (select first_failed, count(*) as n from f group by 1) g), '{}'::jsonb),
    'by_why', coalesce((select jsonb_agg(jsonb_build_object('first_failed', g.first_failed, 'why', g.why, 'count', g.n, 'repeated', g.rep, 'example', 'ar:' || g.ex) order by g.n desc)
                          from (select first_failed, why, count(*) as n, count(*) filter (where offers > 1) as rep, min(id) as ex from f group by 1, 2) g), '[]'::jsonb),
    'repeated', (select count(*) from f where offers > 1),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('trace', 'ar:' || id, 'field', field, 'year', reporting_year, 'state', state, 'reason', reason,
                        'settled_by', settled_by, 'offers', offers, 'unresolved', course_id is null, 'identity_keys', identity_keys,
                        'page_decisions', page_decisions, 'own_decisions', own_decisions, 'own_other_course', own_other_course,
                        'receipts', cardinality(receipts), 'validation', validation, 'first_failed', first_failed, 'why', why) order by id) from f), '[]'::jsonb)
  ) into v_out;
  return v_out;
end
$c$;

revoke all on function security.admission_cohort_v1(jsonb) from public, anon, authenticated, service_role;
comment on function security.admission_cohort_v1(jsonb) is
  'CF-247 s1950 (UI-AdmissionDiagnosticsCohort): frozen cohort of the proof-to-admission queue, each key with its first failed check and why. Rank 6. Called through security.admission_diagnostics_v1 view cohort.';

-- 3. the diagnostics read: keyset cursor on the list and the cohort view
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
  v_after_at timestamptz := nullif(v_args->>'after_at', '')::timestamptz;  -- s1950: keyset cursor (time, trace) of the last row shown
  v_after_trace text := nullif(v_args->>'after_trace', '');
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
  if v_view = 'cohort' then return security.admission_cohort_v1(v_args); end if;  -- s1950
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
             'rows', coalesce((select jsonb_agg(to_jsonb(r) order by r.at desc, r.trace desc) from (
                select * from allr
                 where v_after_at is null or (allr.at, allr.trace) < (v_after_at, coalesce(v_after_trace, ''))
                 order by at desc, trace desc limit v_limit offset case when v_after_at is null then v_offset else 0 end) r), '[]'::jsonb))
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

-- 4. register
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, usage, note, registered_at, updated_at)
values
 ('function', 'security.admission_cohort_v1', 'Platform', 'D74 checks', 'Frozen admission cohort traced to each key''s first failed check', 'active', '{}', null, 's1950', null, '{}'::jsonb, 'CF-247 s1950 UI-AdmissionDiagnosticsCohort', now(), now())
on conflict (kind, name) do update set purpose = excluded.purpose, note = coalesce(pipeline.component_register.note || ' | ', '') || excluded.note, updated_at = now();

-- 5. the D74 build key did not move
do $bk$ begin
  if security.d74_build_key_v1() is distinct from current_setting('s1950.build_key', true) then
    raise exception 's1950: the D74 build key moved (% to %)', current_setting('s1950.build_key', true), security.d74_build_key_v1(); end if;
end $bk$;
