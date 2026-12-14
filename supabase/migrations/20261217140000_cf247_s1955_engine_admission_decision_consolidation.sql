-- CF-247 s1955: Engine-AdmissionDecisionConsolidation and Engine-NoDecisionRequeue (one release).
-- Approval (RULE 0.1): Platform Admin, 14 Dec 2026. Engine-AdmissionDecisionConsolidation: "Approve implementation and governed deployment after
--   parity tests" (PC-V73-20261214-25). Engine-NoDecisionRequeue: "Approve bounded future retries in the same PR after parity and load tests"
--   (PC-V73-20261214-26). Both in msinghbs-ai/Coursefinder-Pilot, S1-Build.
-- Why: the fast path's settlement and the diagnosis looked up earlier writer decisions in two different ways, and a missing writer decision was
--   recorded as a completed judgement:
--   A. settlement matched course and ordinal, and could take a decision from another job without saying so;
--   B. diagnosis matched job and ordinal without the course;
--   C. diagnosis cut the list at trace.admission_diagnose_rows before looking for the exact row, so a decision (or the writer's row) after the
--      cut was missed;
--   D. no earlier decision at all was settled as judged / NO_ROW_OFFERED, the same as a completed judgement.
--   And the exact printed-CRICOS course match existed as two copies (the queue's and the intake writer's).
-- What changes:
--   1. security.admit_cricos_courses_v1: the one exact registration match (CRICOS scheme, the code as printed, active courses of the university).
--      The admission queue (tick step 3) uses it. The intake writer (security.d74_course_pages_v1) keeps its byte-identical inline copy: any
--      change to a security.d74_* body moves the D74 build key and every job would be judged again (a replay this approval excludes). Parity of
--      the two copies is guarded by a text test and a fixture test. The queue keeps no writer fallback (official-link recheck, configured
--      university course code): eligibility is not broadened.
--   2. security.admit_prior_decision_v1: the one exact lookup of an earlier writer decision for a queue key (university, field, year, stored page,
--      course, and the ordinal for an intake row), the same job's decision first, then an earlier job's decision on the same stored page. Used by
--      settlement and diagnosis; the match kind is recorded.
--   3. security.admit_no_decision_settle_v1 (tick step 5b, a complete pass with no decision of the proof's own): an exact earlier decision
--      settles it as before (prior_judgement). With none, it is never judged. Engine-NoDecisionRequeue: an intake row the writer still reads,
--      for the same course and with no hold of its own (or not measured because the run's time ran out), is offered again after admit.no_decision_backoff_seconds x offers, up to
--      admit.no_decision_max_offers offers, then held NO_WRITER_DECISION_AFTER_RETRIES. A row with a current evidence or policy hold (for example
--      TARGET_YEAR_UNPROVED), a row for another course, no writer row, and every other field are held at once (NO_WRITER_DECISION or
--      NO_WRITER_ROW): no known failure is retried. What the writer returned, the current row and the offers are kept in
--      pipeline.admit_ready_items.settle_detail (codes only).
--   4. security.admission_item_diagnose_v1: the exact row and the exact earlier decision are found before any display limit; the course is
--      checked; a row held now by its own evidence is told apart from an eligible one.
--   Only newly offered keys are affected: no key is reopened, reset, replayed or backfilled; the held recheck (tick step 2) wakes only the write
--   refusal reasons (security.d74_write_refusal_reasons_v1), which the new reasons are not. No admission rule, writer, catalogue value, job,
--   consumer object or spend. Settings admit.no_decision_max_offers (3) and admit.no_decision_backoff_seconds (300) (G2).
-- Rollback: re-apply the s1954 bodies of security.admit_ready_tick_v1 (prosrc md5 482f964846bc5776860e735c763bb2e4) and
--   security.admission_item_diagnose_v1 (3dde24b1d9fbd14ee46c340b82af5b73) from 20261217130000; the new functions, column and settings may stay
--   (nothing else calls them) or be dropped by a paste file.
-- Replaces: security.admit_ready_tick_v1 (prosrc md5 482f964846bc5776860e735c763bb2e4, s1954; step 3 identity through the shared match, step 5b
--   through the shared settlement) and security.admission_item_diagnose_v1 (prosrc md5 3dde24b1d9fbd14ee46c340b82af5b73, s1954).
-- Retires: the inline prior-judgement lookup of the tick (settled judged / NO_ROW_OFFERED on no match), the queue's inline CRICOS join, and the
--   capped exact-row lookups of the diagnosis.
set local lock_timeout = '5s';  -- fixed: lock wait for the column and function replaces

do $guard$
declare v text;
  w constant text := $wm$        select distinct c.id course_id from catalogue.course_registrations cr
        join catalogue.courses c on c.id=cr.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
        where lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=upper(result.output->>'cricos')$wm$;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.admit_ready_tick_v1()'::regprocedure;
  if v is distinct from '482f964846bc5776860e735c763bb2e4' then raise exception 's1955: security.admit_ready_tick_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.admission_item_diagnose_v1(bigint)'::regprocedure;
  if v is distinct from '3dde24b1d9fbd14ee46c340b82af5b73' then raise exception 's1955: security.admission_item_diagnose_v1 is not the reviewed body (%)', v; end if;
  -- the writer's copy of the exact match is the reviewed text, once (so the shared function is the same rule)
  select prosrc into v from pg_proc where oid = 'security.d74_course_pages_v1(uuid,uuid)'::regprocedure;
  if (length(v) - length(replace(v, w, ''))) / length(w) <> 1 then
    raise exception 's1955: the intake writer''s exact CRICOS match is not the reviewed text (md5 %)', md5(v);
  end if;
  perform set_config('s1955.build_key', security.d74_build_key_v1(), true);
end $guard$;

-- 1. settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values
 ('pipeline', 'admit.no_decision_max_offers', 'Admission: offers for a row left undecided', 'An intake row the writer still reads, with no hold of its own, that a complete writer pass left without a decision is offered again up to this many offers in all, then held NO_WRITER_DECISION_AFTER_RETRIES.',
  'number', to_jsonb(3), 1, 10, 'offers', 4047, 'D74 checks', 'security.admit_no_decision_settle_v1 (s1955)', 'CF-247 s1955 Engine-NoDecisionRequeue (Platform Admin named approval, 14 Dec 2026)'),
 ('pipeline', 'admit.no_decision_backoff_seconds', 'Admission: wait before offering an undecided row again', 'Seconds, multiplied by the offers so far, before such a row is offered again.',
  'number', to_jsonb(300), 60, 3600, 'seconds', 4048, 'D74 checks', 'security.admit_no_decision_settle_v1 (s1955)', 'CF-247 s1955 Engine-NoDecisionRequeue (Platform Admin named approval, 14 Dec 2026)')
on conflict do nothing;

-- 2. what settled a key with no decision of its own (codes and ids only)
alter table pipeline.admit_ready_items add column if not exists settle_detail jsonb;
comment on column pipeline.admit_ready_items.settle_detail is 'CF-247 s1955: how a key with no decision of its own in its run was settled: match (same_job, historical, none), the earlier batch, what the writer returned, the writer''s current row (eligible, a hold code, other_course, absent, not_measured) and the offers. Codes and ids only.';

-- 3. the one exact registration match
create or replace function security.admit_cricos_courses_v1(p_provider uuid, p_code text)
returns setof uuid language sql stable set search_path = '' as $function$
  -- CF-247 s1955: the active courses of the university registered under the CRICOS code as printed (scheme cricos, the stored code trimmed,
  -- case ignored). The caller decides what more than one course means (no identity). The intake writer's identical copy is in
  -- security.d74_course_pages_v1 (printed_code), kept there because a d74_* body change moves the D74 build key.
  select distinct c.id from catalogue.course_registrations cr
    join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active'
   where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = upper(p_code)
$function$;
revoke all on function security.admit_cricos_courses_v1(uuid, text) from public, anon, authenticated, service_role;
comment on function security.admit_cricos_courses_v1(uuid, text) is 'CF-247 s1955 (Engine-AdmissionDecisionConsolidation): the exact printed-CRICOS course match shared by the admission queue; the intake writer holds the identical rule (guarded parity).';

-- 4. the one exact lookup of an earlier writer decision
create or replace function security.admit_prior_decision_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_evidence uuid, p_course uuid, p_ordinal bigint)
returns table(match text, batch_id uuid, job_id uuid, at timestamptz, reason text, receipt_id bigint, row_number bigint, quote text, course_id uuid)
language sql stable security definer set search_path = '' as $function$
  -- CF-247 s1955: the decision the writer recorded for this key on the same stored page: same university, field and year, the key's course when
  -- known, its row when it is an intake ordinal. The same job's decision first (match same_job), else the newest of an earlier job on the same
  -- stored copy (match historical). Every match is exact before any limit; no match returns no row.
  select case when b.job_id = p_job then 'same_job' else 'historical' end, d.batch_id, b.job_id, b.created_at, d.reason, d.receipt_id, d.row_number, d.quote, d.course_id
    from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
   where d.evidence_id = p_evidence and b.provider_id = p_provider and b.field = p_field and b.reporting_year = p_year
     and (p_course is null or d.course_id = p_course)
     and (p_field <> 'intakes' or p_ordinal is null or d.row_number = p_ordinal)
   order by (b.job_id = p_job) desc, b.created_at desc, d.batch_id, d.row_number
   limit 1
$function$;
revoke all on function security.admit_prior_decision_v1(uuid, uuid, text, integer, uuid, uuid, bigint) from public, anon, authenticated, service_role;
comment on function security.admit_prior_decision_v1(uuid, uuid, text, integer, uuid, uuid, bigint) is 'CF-247 s1955 (Engine-AdmissionDecisionConsolidation): the exact earlier writer decision for an admission queue key, same job first; used by settlement and diagnosis.';

-- 5. settlement of claimed keys a complete writer pass left without a decision of their own
create or replace function security.admit_no_decision_settle_v1(p_run bigint, p_provider uuid, p_job uuid, p_field text, p_year integer, p_writer jsonb,
                                                              p_cutoff timestamptz)
returns jsonb language plpgsql security definer set search_path = '' as $function$
-- CF-247 s1955. Called by security.admit_ready_tick_v1 (step 5b) only after a complete pass: not partial, not busy, error, held or waiting for a
-- page proof. Never writes a value, a receipt or a judgement; never counts a key as admitted.
declare
  v_cap integer := greatest(1, security.pipeline_num_v1('admit.no_decision_max_offers', 3)::integer);
  v_wait numeric := greatest(1, security.pipeline_num_v1('admit.no_decision_backoff_seconds', 300));
  v_complete boolean := coalesce(p_writer->>'state', '') in ('done', 'awaiting_readback');
  v_writer jsonb := jsonb_build_object('state', substring(coalesce(p_writer->>'state', '') from '^[a-z_]{1,40}'),
                                       'reason', substring(coalesce(p_writer->>'reason', '') from '^[A-Z0-9_]{1,80}'),
                                       'batches', case when jsonb_typeof(p_writer->'batches') = 'number' then p_writer->'batches' end);
  v_prior integer := 0; v_rows jsonb := '[]'::jsonb; v_read text := 'not_needed'; v_out jsonb;
begin
  -- 1. an exact earlier decision settles the key as before; a matched decision without a reason is held, never judged
  with m as (
    select i.id, pj.match, pj.batch_id, pj.at, pj.reason, pj.row_number, pj.quote
      from pipeline.admit_ready_items i
      cross join lateral security.admit_prior_decision_v1(i.provider_id, i.job_id, i.field, i.reporting_year, i.evidence_id, i.course_id, i.ordinal) pj
     where i.run_id = p_run and i.state = 'claimed' and (i.provider_id, i.job_id, i.field) = (p_provider, p_job, p_field)
  ), u as (
    update pipeline.admit_ready_items i set
           state = case when m.reason = 'FIELD_ALREADY_FILLED' then 'already_filled' else 'held' end,
           reason = coalesce(m.reason, 'PRIOR_DISPOSITION_NO_REASON'), row_number = coalesce(i.row_number, m.row_number), quote = coalesce(i.quote, m.quote),
           settled_by = 'prior_judgement', settle_detail = jsonb_build_object('match', m.match, 'batch', m.batch_id, 'decided_at', m.at, 'writer', v_writer),
           checked_at = now(), updated_at = now()
      from m where i.id = m.id
    returning 1
  )
  select count(*) into v_prior from u;

  -- 2. no earlier decision: the writer's own current row for an intake ordinal (one read of the writer's input, only when needed and only
  --    within the run's time; a key not measured for time waits for its next offer, within the same offer limit)
  if v_complete and p_field = 'intakes' and clock_timestamp() >= p_cutoff then
    v_read := 'no_time';
  elsif v_complete and p_field = 'intakes' and exists (select from pipeline.admit_ready_items i where i.run_id = p_run and i.state = 'claimed'
       and (i.provider_id, i.job_id, i.field) = (p_provider, p_job, p_field) and i.ordinal is not null) then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('e', p.evidence_id, 'n', p.row_number, 'c', p.course_id, 'r', p.reason)), '[]'::jsonb) into v_rows
        from security.d74_intake_proofs_v1(p_provider, p_job, p_year) p
       where (p.evidence_id, p.row_number) in (select i.evidence_id, i.ordinal::bigint from pipeline.admit_ready_items i
                                                where i.run_id = p_run and i.state = 'claimed' and (i.provider_id, i.job_id, i.field) = (p_provider, p_job, p_field));
      v_read := 'read';
    exception when others then
      v_rows := '[]'::jsonb; v_read := 'unreadable';
    end;
  end if;
  with k as (
    select i.id, i.offers,
           case when not v_complete or p_field <> 'intakes' or i.ordinal is null then 'not_measured'
                when v_read = 'unreadable' then 'unreadable'
                when v_read = 'no_time' then 'unmeasured'
                when cur.n is null then 'absent'
                when cur.n > 1 then 'ambiguous'
                when i.course_id is not null and cur.c is distinct from i.course_id then 'other_course'
                when cur.r is not null then coalesce(substring(cur.r from '^[A-Z0-9_]{1,80}'), 'hold')
                else 'eligible' end now_row
      from pipeline.admit_ready_items i
      left join lateral (select count(*) n, (array_agg((x->>'c')::uuid))[1] c, (array_agg(x->>'r'))[1] r from jsonb_array_elements(v_rows) x
                          where (x->>'e')::uuid = i.evidence_id and (x->>'n')::bigint = i.ordinal having count(*) > 0) cur on true
     where i.run_id = p_run and i.state = 'claimed' and (i.provider_id, i.job_id, i.field) = (p_provider, p_job, p_field)
  )
  , u as (
  update pipeline.admit_ready_items i set
         state = case when k.now_row in ('eligible', 'unmeasured') and i.offers < v_cap then 'ready' else 'held' end,
         reason = case when k.now_row in ('eligible', 'unmeasured') and i.offers < v_cap then 'NO_WRITER_DECISION_RETRY'
                       when k.now_row in ('eligible', 'unmeasured') then 'NO_WRITER_DECISION_AFTER_RETRIES'
                       when k.now_row = 'absent' then 'NO_WRITER_ROW'
                       else 'NO_WRITER_DECISION' end,
         next_at = case when k.now_row in ('eligible', 'unmeasured') and i.offers < v_cap then now() + make_interval(secs => v_wait * greatest(1, i.offers)) end,
         run_id = case when k.now_row in ('eligible', 'unmeasured') and i.offers < v_cap then null else i.run_id end,
         settled_by = 'no_decision',
         settle_detail = jsonb_build_object('match', 'none', 'writer', v_writer, 'current_row', k.now_row, 'offers', i.offers, 'max_offers', v_cap),
         checked_at = now(), updated_at = now()
    from k where i.id = k.id
    returning i.reason
  )
  select jsonb_build_object('prior', v_prior, 'current_rows', v_read,
           'no_decision', coalesce((select jsonb_object_agg(x.reason, x.n) from (select u.reason, count(*) n from u group by 1) x), '{}'::jsonb)) into v_out;

  return v_out;
end $function$;
revoke all on function security.admit_no_decision_settle_v1(bigint, uuid, uuid, text, integer, jsonb, timestamptz) from public, anon, authenticated, service_role;
comment on function security.admit_no_decision_settle_v1(bigint, uuid, uuid, text, integer, jsonb, timestamptz) is 'CF-247 s1955 (Engine-AdmissionDecisionConsolidation, Engine-NoDecisionRequeue): settles claimed keys a complete writer pass left without a decision of their own: an exact earlier decision as before; otherwise never judged: a bounded new offer only for an eligible intake row, else a recorded hold.';

-- 6. the tick: step 3 through the shared match, step 5b through the shared settlement
create or replace function security.admit_ready_tick_v1()
 returns jsonb language plpgsql security definer set search_path to ''
as $f$
-- CF-247 s1944, corrected in s1945. Runs after bulk admission in the bulk-admit target (lane B, every minute; no new schedule).
declare
  v_year integer := security.d74_reporting_year_v1();
  v_started timestamptz := clock_timestamp();
  v_cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('admit.ready_seconds', 20));
  v_margin numeric := security.pipeline_num_v1('rollup.timeout_margin_seconds', 10);
  v_rows integer := security.pipeline_num_v1('d74.field_rows_per_batch', 40)::integer;
  v_slots integer := greatest(1, security.pipeline_num_v1('admit.ready_jobs_per_run', 4)::integer);
  v_max_offers integer := greatest(1, security.pipeline_num_v1('admit.ready_max_continuations', 6)::integer);
  v_countries text[] := array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)));  -- Rule 0 item 7
  v_order text[]; v_run bigint; v_qualified text; g record; vb record; r jsonb; v_left numeric; v_exp numeric; v_ids uuid[];
  v_partial boolean; v_t0 timestamptz; v_ms integer; v_n integer; v_cj integer; v_taken jsonb := '{}'::jsonb;
  v_validated integer := 0; v_woken integer := 0; v_resolved integer := 0; v_parked integer := 0; v_jobs integer := 0; v_deferred integer := 0;
  v_claimed integer := 0; v_written integer := 0; v_waiting integer := 0; v_out jsonb := '[]'::jsonb;
  v_nd jsonb;  -- s1955: how keys with no decision of their own were settled
begin
  if security.pipeline_num_v1('admit.ready_enabled', 1) < 1 then return jsonb_build_object('ready', jsonb_build_object('off', true)); end if;
  if not pg_try_advisory_xact_lock(hashtext('admit-ready-tick')) then return jsonb_build_object('ready', jsonb_build_object('busy', true)); end if;
  select q.validator_md5 into v_qualified from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1;
  if v_qualified is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('ready', jsonb_build_object('status', 'held', 'reason', 'VALIDATOR_QUALIFICATION_REQUIRED'));
  end if;
  insert into pipeline.admit_ready_runs (started_at) values (v_started) returning id into v_run;
  v_order := (array['fees', 'english', 'intakes'])[(v_run % 3)::int + 1:3] || (array['fees', 'english', 'intakes'])[1:(v_run % 3)::int];  -- fixed: the three D74 fields, rotated each run

  -- 1. post-commit validation of new receipts (any D74 writer), first and bounded
  for vb in select x.id from pipeline.d74_field_batches x
            where x.state = 'awaiting_readback' and x.field in ('fees', 'english', 'intakes')
            order by (x.last_readback_at is null) desc, x.created_at
            limit security.pipeline_num_v1('admit.validate_batches_per_run', 6)::integer
            for update skip locked
  loop
    exit when clock_timestamp() >= v_cutoff;
    perform security.d74_validate_pending_v1(vb.id, security.pipeline_num_v1('d74.field_readbacks_per_batch', 20)::integer);
    v_validated := v_validated + 1;
  end loop;

  -- 2. proofs waiting for a page proof wake when their job has no open claim; offered too often, they are held with the reason
  update pipeline.admit_ready_items i
     set state = case when i.offers >= v_max_offers then 'held' else 'ready' end,
         reason = case when i.offers >= v_max_offers then 'PROOF_NOT_READY_AFTER_RETRIES' else i.reason end,
         settled_by = 'proof_wait', next_at = null, run_id = null, checked_at = now(), updated_at = now()
   where i.state = 'waiting_proof'
     and not exists (select from pipeline.d74_proof_claims k where (k.job_id, k.field, k.reporting_year) = (i.job_id, i.field, i.reporting_year) and k.state = 'claimed');
  -- refused proofs wake only when their D74 judgement key changed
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
           next_at = null, run_id = case when k.changed then null else i.run_id end, offers = case when k.changed then 0 else i.offers end
      from k where i.id = k.id
    returning k.changed
  )
  select count(*) filter (where changed) into v_woken from u;

  -- 3. the course of a proof without one (the one course bound to its own stored page); proofs of courses holding the field are left to
  --    the sweeping writers (refresh and correction)
  with n as (
    select i.id, i.evidence_id, i.provider_id, i.job_id, i.field, i.source from pipeline.admit_ready_items i
     where i.state = 'ready' and i.course_id is null and not i.course_checked
     order by i.id limit security.pipeline_num_v1('admit.ready_course_reads_per_run', 500)::integer
     for update skip locked
  ), c as (
    -- s1952 Engine-IntakeRowIdentity: an intake proof ordinal takes the course the writer itself resolves for its page (the course code
    -- the job's own reading printed, matched to exactly one active course of the university, as security.d74_course_pages_v1 does),
    -- never the page's single bound course. No match, or a contradictory one, stays unresolved. Other proofs are unchanged.
    -- s1955: the exact match is the shared security.admit_cricos_courses_v1 (the writer's own rule); no writer fallback is added here.
    select n.id,
           case when n.field = 'intakes' and n.source = 'proved_row' then
             (select (array_agg(distinct m.course_id))[1]
                from pipeline.reader_job_item_results x
                cross join lateral security.admit_cricos_courses_v1(n.provider_id, x.output->>'cricos') m(course_id)
               where x.job_id = n.job_id and x.evidence_id = n.evidence_id and x.status = 'ok'
              having count(distinct m.course_id) = 1)
           else (select case when count(distinct p.course_id) = 1 then min(p.course_id::text)::uuid end
                   from pipeline.coverage_course_pages p where p.evidence_id = n.evidence_id and p.status = 'bound') end course_id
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
  update pipeline.admit_ready_items i set state = 'not_lacking', reason = 'FIELD_HELD_LEFT_TO_SWEEP', settled_by = 'writer_state', checked_at = now(), updated_at = now()
    from p where i.id = p.id;
  get diagnostics v_parked = row_count;

  -- 4. jobs with an open page-proof claim are not offered: their proofs wait for the claim to close (no repeated request)
  with w as (
    update pipeline.admit_ready_items i set state = 'waiting_proof', reason = 'PROOF_CHECKPOINT_PENDING', settled_by = 'proof_wait', updated_at = now()
     where i.state = 'ready' and i.reporting_year = v_year
       and exists (select from pipeline.d74_proof_claims k where (k.job_id, k.field, k.reporting_year) = (i.job_id, i.field, i.reporting_year) and k.state = 'claimed')
    returning i.job_id, i.field
  )
  select count(distinct (job_id, field)) into v_waiting from w;

  -- 5. selection: round one gives each field with ready proofs one job (the order rotates each run); within a field newly proven proofs of
  --    courses lacking the field come first. Round two spends the spare slots on the backfill, oldest first, then anything else ready.
  for g in
  with grp as (
    select i.provider_id, i.job_id, i.field,
           count(*) filter (where i.course_id is not null) lacking, count(*) filter (where not i.backfilled) fresh,
           min(i.proof_at) filter (where not i.backfilled) fresh_oldest, min(i.proof_at) oldest
      from pipeline.admit_ready_items i
     where i.state = 'ready' and i.reporting_year = v_year and (i.next_at is null or i.next_at <= now())
     group by 1, 2, 3
  ), ok as (
    select gr.* from grp gr
      join catalogue.providers p on p.id = gr.provider_id and p.lifecycle_status = 'active'
      join ref.countries country on country.id = p.country_id and country.iso_alpha2 = any (v_countries)
      join ref.provider_types typ on typ.id = p.provider_type_id and typ.code in ('university', 'university_college')
     where security.d74_write_stop_v1(gr.provider_id, gr.field, v_year) is null and security.engine_pick_ok_v1(gr.provider_id)
  ), r1 as (
    select distinct on (ok.field) ok.*, array_position(v_order, ok.field) fo
      from ok order by ok.field, (ok.fresh > 0 and ok.lacking > 0) desc, (ok.fresh > 0) desc, (ok.lacking > 0) desc, ok.fresh_oldest nulls last, ok.oldest, ok.job_id
  ), r2 as (
    select ok.* from ok where (ok.job_id, ok.field) not in (select job_id, field from r1)
     order by (ok.fresh = 0) desc, ok.oldest, (ok.lacking > 0) desc, ok.job_id
     limit greatest(0, v_slots - (select count(*) from r1))
  )
  select row_number() over (order by k, fo)::integer ord, x.* from (
    select 1 k, r1.fo, r1.provider_id, r1.job_id, r1.field, r1.lacking::integer lacking, r1.fresh::integer fresh from r1 where r1.fo <= v_slots
    union all
    select 2, 99, r2.provider_id, r2.job_id, r2.field, r2.lacking::integer, r2.fresh::integer from r2) x
  order by 1
  loop
    exit when clock_timestamp() >= v_cutoff;
    v_left := security.run_remaining_seconds_v1();
    v_exp := coalesce((select t.max_ms / 1000.0 from pipeline.admit_ready_job_timings t where (t.job_id, t.field, t.reporting_year) = (g.job_id, g.field, v_year)),
                      security.admit_job_expected_seconds_v1(g.job_id, g.field, v_year));
    if v_left is not null and v_left - v_margin < v_exp then
      v_deferred := v_deferred + 1;
      perform security.admit_stage_trace_v1(v_run, 'deferred_time', g.provider_id, g.job_id, g.field, v_year,  -- s1954: why a selected job was passed over
        jsonb_build_object('rank', g.ord, 'left_s', round(v_left, 1), 'margin_s', v_margin, 'estimate_s', round(v_exp, 1), 'lacking', g.lacking, 'fresh', g.fresh));
      continue;
    end if;  -- the next field is served instead
    update pipeline.admit_ready_items i set state = 'claimed', run_id = v_run, selected_at = coalesce(i.selected_at, clock_timestamp()),
           attempts = i.attempts + 1, offers = i.offers + 1, updated_at = now()
     where i.state = 'ready' and (i.provider_id, i.job_id, i.field, i.reporting_year) = (g.provider_id, g.job_id, g.field, v_year)
       and (i.next_at is null or i.next_at <= now());
    get diagnostics v_cj = row_count;
    continue when v_cj = 0;
    v_claimed := v_claimed + v_cj;
    v_jobs := v_jobs + 1;
    v_taken := jsonb_set(v_taken, array[g.field], to_jsonb(coalesce((v_taken->>g.field)::int, 0) + 1));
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
    v_partial := r ? 'batch';  -- the writer stopped at its batch count or time limit with rows still to judge

    -- 5a. exact settlement on the proof's own dispositions in this run's batches
    with own as (
      select i.id item_id, (i.field = 'intakes' and i.ordinal is not null) exact_row, d.batch_id, d.reason, d.receipt_id, d.row_number, d.quote, d.course_id
        from pipeline.admit_ready_items i
        join pipeline.d74_row_dispositions d on d.batch_id = any (v_ids) and d.evidence_id = i.evidence_id
                                            and (i.course_id is null or d.course_id = i.course_id)
                                            and (i.field <> 'intakes' or i.ordinal is null or d.row_number = i.ordinal)
       where i.run_id = v_run and i.state = 'claimed' and (i.provider_id, i.job_id, i.field) = (g.provider_id, g.job_id, g.field)
    ), per as (
      select o.item_id, bool_and(o.exact_row) exact_row, count(*) n, count(distinct o.course_id) courses,
             array_agg(o.receipt_id order by o.receipt_id) filter (where o.receipt_id is not null) receipts,
             (array_agg(o.batch_id order by o.receipt_id nulls last, o.batch_id))[1] batch_id,
             (array_agg(o.reason order by o.receipt_id nulls last, o.reason))[1] reason,
             bool_and(o.reason = 'FIELD_ALREADY_FILLED') all_filled,
             (array_agg(o.row_number order by o.row_number))[1] row_number, (array_agg(o.quote order by o.row_number))[1] quote,
             (array_agg(o.course_id order by o.course_id))[1] course_id
        from own o group by o.item_id
    ), u as (
      update pipeline.admit_ready_items i set
             state = case when p.n > 1 and p.courses = 1 and not p.exact_row then 'held'
                          when p.receipts is not null then 'written' when p.all_filled then 'already_filled' else 'held' end,
             reason = case when p.n > 1 and p.courses = 1 and not p.exact_row then 'SETTLEMENT_AMBIGUOUS' else p.reason end,
             receipt_ids = case when p.n > 1 and p.courses = 1 and not p.exact_row then null else p.receipts end,
             receipt_id = case when p.n > 1 and p.courses = 1 and not p.exact_row then null else p.receipts[1] end,
             receipt_at = case when p.receipts is not null and not (p.n > 1 and p.courses = 1 and not p.exact_row) then clock_timestamp() end,
             batch_id = p.batch_id, row_number = p.row_number, quote = p.quote,
             course_id = coalesce(i.course_id, case when p.courses = 1 then p.course_id end),
             settled_by = 'own_disposition', checked_at = now(), updated_at = now()
        from per p where i.id = p.item_id
      returning cardinality(i.receipt_ids) w
    )
    select coalesce(sum(w), 0) into v_n from u;
    v_written := v_written + v_n;

    v_nd := null;
    -- 5b. proofs with no disposition of their own in this run
    if r->>'reason' = 'PROOF_CHECKPOINT_PENDING' then
      update pipeline.admit_ready_items i set state = 'waiting_proof', reason = 'PROOF_CHECKPOINT_PENDING', settled_by = 'proof_wait', run_id = null,
             checked_at = now(), updated_at = now()
       where i.run_id = v_run and i.state = 'claimed' and (i.provider_id, i.job_id, i.field) = (g.provider_id, g.job_id, g.field);
    elsif r->>'state' in ('busy', 'error') then
      update pipeline.admit_ready_items i set state = case when i.offers >= v_max_offers then 'held' else 'ready' end,
             reason = case when i.offers >= v_max_offers then 'WRITER_' || upper(r->>'state') || '_AFTER_RETRIES' else r->>'reason' end,
             next_at = now() + make_interval(secs => least(600, 30 * i.offers)), run_id = null, settled_by = 'writer_state', checked_at = now(), updated_at = now()
       where i.run_id = v_run and i.state = 'claimed' and (i.provider_id, i.job_id, i.field) = (g.provider_id, g.job_id, g.field);
    elsif r->>'state' = 'held' then
      update pipeline.admit_ready_items i set state = 'held', reason = r->>'reason', settled_by = 'writer_state', checked_at = now(), updated_at = now()
       where i.run_id = v_run and i.state = 'claimed' and (i.provider_id, i.job_id, i.field) = (g.provider_id, g.job_id, g.field);
    elsif v_partial then
      update pipeline.admit_ready_items i set state = case when i.offers >= v_max_offers then 'held' else 'ready' end,
             reason = case when i.offers >= v_max_offers then 'CONTINUATION_LIMIT' else 'CONTINUES_NEXT_RUN' end,
             run_id = null, settled_by = 'continuation', checked_at = now(), updated_at = now()
       where i.run_id = v_run and i.state = 'claimed' and (i.provider_id, i.job_id, i.field) = (g.provider_id, g.job_id, g.field);
    else
      -- s1955 Engine-AdmissionDecisionConsolidation and Engine-NoDecisionRequeue: a complete pass left the proof without a decision of its own.
      -- An exact earlier decision settles it as before; no decision is never judged (a bounded new offer for an eligible intake row, else a hold).
      begin
        v_nd := security.admit_no_decision_settle_v1(v_run, g.provider_id, g.job_id, g.field, v_year, r, v_cutoff);
      exception when others then
        update pipeline.admit_ready_items i set state = 'held', reason = 'NO_WRITER_DECISION', settled_by = 'no_decision',
               settle_detail = jsonb_build_object('match', 'unsettled', 'error', sqlstate), checked_at = now(), updated_at = now()
         where i.run_id = v_run and i.state = 'claimed' and (i.provider_id, i.job_id, i.field) = (g.provider_id, g.job_id, g.field);
        v_nd := jsonb_build_object('error', sqlstate);
      end;
    end if;
    -- s1954 Engine-AdmissionStageTrace: what the writer was given and returned for this job, and how its claimed proofs were settled
    perform security.admit_stage_trace_v1(v_run, 'offer', g.provider_id, g.job_id, g.field, v_year,
      jsonb_build_object('rank', g.ord, 'left_s', round(v_left, 1), 'estimate_s', round(v_exp, 1), 'claimed', v_cj, 'rows_per_batch', v_rows,
        'writer_state', r->>'state', 'writer_reason', r->>'reason', 'batches', r->'batches', 'batch_ids', r->'batch_ids', 'partial', v_partial, 'ms', v_ms,
        'written', v_n, 'no_decision', v_nd,
        'settled', (select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) from (
                      select coalesce(i.settled_by, 'unsettled') || ':' || coalesce(i.reason, '-') k, count(*) n from pipeline.admit_ready_items i
                       where i.run_id = v_run and (i.provider_id, i.job_id, i.field) = (g.provider_id, g.job_id, g.field) group by 1) x),
        'items', (select coalesce(jsonb_agg(i.id order by i.id), '[]'::jsonb) from (
                    select i.id from pipeline.admit_ready_items i where i.run_id = v_run and (i.provider_id, i.job_id, i.field) = (g.provider_id, g.job_id, g.field)
                     order by i.id limit security.pipeline_num_v1('trace.admission_items_per_offer', 50)::integer) i)));
    v_out := v_out || jsonb_build_array(jsonb_build_object('provider_id', g.provider_id, 'job_id', g.job_id, 'field', g.field, 'lacking', g.lacking,
                                                           'fresh', g.fresh, 'state', r->>'state', 'reason', r->>'reason', 'batches', r->'batches',
                                                           'partial', v_partial, 'ms', v_ms, 'claimed', v_cj, 'written', v_n));
  end loop;

  update pipeline.admit_ready_runs set ms = round(extract(epoch from clock_timestamp() - v_started) * 1000)::integer, validated = v_validated,
         woken = v_woken, resolved = v_resolved, parked = v_parked, jobs = v_jobs, deferred_time = v_deferred, claimed = v_claimed, written = v_written,
         waiting_passed = v_waiting, fields = jsonb_build_object('order', to_jsonb(v_order), 'taken', v_taken)
   where id = v_run;
  return jsonb_build_object('ready', jsonb_build_object('run', v_run, 'order', to_jsonb(v_order), 'validated', v_validated, 'woken', v_woken,
                                                        'resolved', v_resolved, 'parked', v_parked, 'waiting_passed', v_waiting, 'jobs', v_jobs,
                                                        'deferred_time', v_deferred, 'claimed', v_claimed, 'written', v_written, 'work', v_out));
end $f$;

-- 7. the diagnosis of one key
create or replace function security.admission_item_diagnose_v1(p_item bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $d$
-- s1954 Engine-AdmissionStageTrace: one queue key measured now against the writer, in the writer's own order. Read only; rank 6.
-- s1955: the exact writer row and the exact earlier decision (security.admit_prior_decision_v1, course checked) are found before any display
-- limit; a row held now by its own evidence is told apart from an eligible one. Codes are public course codes; no quote, page text or value.
declare
  i record; v_code text; v_all jsonb; v_proofs jsonb; v_mine jsonb; v_prior jsonb; v_match jsonb; v_jud jsonb; v_verdict text; v_why text; v_owner text; v_next text;
  v_pages integer; v_prior_n integer; v_cap integer := greatest(1, security.pipeline_num_v1('trace.admission_diagnose_rows', 50)::integer);
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then
    raise exception using errcode = '42501', message = 'Access to admission diagnostics is not permitted';
  end if;
  select * into i from pipeline.admit_ready_items where id = p_item;
  if not found then return jsonb_build_object('kind', 'diagnose', 'trace', 'ar:' || p_item, 'found', false); end if;
  v_code := (select c.course_code from catalogue.courses c where c.id = i.course_id);
  -- the writer's pages for this job now, and all its rows on this page (intakes: security.d74_intake_proofs_v1, the writer's own input)
  if i.field = 'intakes' then
    select count(*) into v_pages from security.d74_course_pages_v1(i.provider_id, i.job_id) p where p.evidence_id = i.evidence_id;
    select coalesce(jsonb_agg(jsonb_build_object('row', p.row_number, 'course', (select c.course_code from catalogue.courses c where c.id = p.course_id), 'reason', p.reason) order by p.row_number), '[]'::jsonb)
      into v_all from security.d74_intake_proofs_v1(i.provider_id, i.job_id, i.reporting_year) p where p.evidence_id = i.evidence_id;
    v_proofs := coalesce((select jsonb_agg(x order by o) from jsonb_array_elements(v_all) with ordinality t(x, o) where o <= v_cap), '[]'::jsonb);
    v_mine := (select x from jsonb_array_elements(v_all) x where (x->>'row')::bigint = i.ordinal limit 1);  -- exact, before the display limit
  end if;
  -- the exact earlier decision for this key (same job first), and every earlier decision on this page for the display, newest first
  select jsonb_build_object('match', x.match, 'batch', x.batch_id, 'at', x.at, 'row', x.row_number, 'reason', x.reason, 'receipt', x.receipt_id is not null,
                            'course', (select c.course_code from catalogue.courses c where c.id = x.course_id))
    into v_match from security.admit_prior_decision_v1(i.provider_id, i.job_id, i.field, i.reporting_year, i.evidence_id, i.course_id, i.ordinal) x;
  select count(*) into v_prior_n from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
   where d.evidence_id = i.evidence_id and b.provider_id = i.provider_id and b.field = i.field and b.reporting_year = i.reporting_year;
  select coalesce(jsonb_agg(jsonb_build_object('row', x.row_number, 'course', x.code, 'reason', x.reason, 'receipt', x.receipt_id is not null, 'same_job', x.job_id = i.job_id,
                                               'at', x.created_at) order by x.created_at desc), '[]'::jsonb)
    into v_prior from (select d.row_number, (select c.course_code from catalogue.courses c where c.id = d.course_id) code, d.reason, d.receipt_id, b.job_id, b.created_at
                         from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
                        where d.evidence_id = i.evidence_id and b.provider_id = i.provider_id and b.field = i.field and b.reporting_year = i.reporting_year
                        order by b.created_at desc limit v_cap) x;
  select to_jsonb(j) - 'provider_id' - 'judgement_key' into v_jud from pipeline.d74_row_judgements j
   where (j.provider_id, j.field, j.reporting_year, j.evidence_id) = (i.provider_id, i.field, i.reporting_year, i.evidence_id) and (i.ordinal is null or j.row_number = i.ordinal);
  -- the first failed transition, in the writer's order
  if coalesce(i.offers, 0) = 0 then
    v_verdict := 'writer_never_called'; v_why := 'the key was never offered to the writer'; v_owner := 'S1-Build'; v_next := 'see the cohort read: never-picked conditions';
  elsif i.field <> 'intakes' then
    v_verdict := 'not_measured'; v_why := 'this read measures the intake writer only (the exact earlier decision is in prior_decision)'; v_owner := 'S1-Build'; v_next := 'extend to this field';
  elsif v_pages = 0 then
    v_verdict := 'page_not_in_writer_scope'; v_why := 'the writer''s pages for this job (security.d74_course_pages_v1) do not include this page now, so it is never written';
    v_owner := 'S1-Build'; v_next := 'compare the writer''s page scope with the queue''s; a configuration gap goes to its UniFinder owner';
  elsif jsonb_array_length(v_all) = 0 then
    v_verdict := 'page_has_no_writer_rows'; v_why := 'the page is in scope but the writer reads no intake rows on it for this year';
    v_owner := 'S1-Build'; v_next := 'compare the reader''s proved rows with the writer''s calendar rows for the year';
  elsif v_mine is null then
    v_verdict := 'row_number_not_in_writer_rows'; v_why := 'the writer numbers the rows of this page differently: no writer row has the queued ordinal';
    v_owner := 'S1-Build'; v_next := 'named engine scope: settle intake proofs on the writer''s row identity';
  elsif v_mine->>'course' is distinct from v_code then
    v_verdict := 'writer_row_for_other_course'; v_why := 'the writer resolves this row to ' || coalesce(v_mine->>'course', 'no course');
    v_owner := 'S1-Build'; v_next := 'identity: queue and writer disagree on the course';
  elsif v_match->>'match' = 'same_job' then
    v_verdict := 'row_already_decided_earlier'; v_why := 'the writer skips a row it decided in an earlier batch of this job (' || coalesce(v_match->>'reason', '-') || ' for ' || coalesce(v_match->>'course', 'no course') || ')';
    v_owner := 'S1-Build'; v_next := 'settlement reads that earlier decision (security.admit_prior_decision_v1)';
  elsif v_match->>'match' = 'historical' then
    v_verdict := 'row_decided_in_other_job'; v_why := 'an earlier job decided this row on the same stored page (' || coalesce(v_match->>'reason', '-') || ')';
    v_owner := 'S1-Build'; v_next := 'settlement reads that decision as historical (security.admit_prior_decision_v1)';
  elsif v_mine->>'reason' is not null then
    v_verdict := 'row_held_now_by_its_evidence'; v_why := 'the writer would read this row now and hold it (' || (v_mine->>'reason') || '); it has not decided it yet';
    v_owner := 'UniFinder'; v_next := 'the hold''s own retry condition (reason catalogue); no engine retry';
  else
    v_verdict := 'row_eligible_not_yet_decided'; v_why := 'the writer would read this row with no hold and has not decided it yet';
    v_owner := 'S1-Build'; v_next := 'the next offer decides it (Engine-NoDecisionRequeue, bounded by admit.no_decision_max_offers)';
  end if;
  return jsonb_build_object('kind', 'diagnose', 'trace', 'ar:' || i.id, 'found', true, 'as_of', now(),
    'key', jsonb_build_object('field', i.field, 'year', i.reporting_year, 'course', v_code, 'ordinal', i.ordinal, 'state', i.state, 'reason', i.reason,
                              'settled_by', i.settled_by, 'offers', i.offers, 'attempts', i.attempts, 'run', i.run_id, 'source', i.source,
                              'settle_detail', i.settle_detail),
    'writer_pages_with_this_page', v_pages, 'writer_rows_on_page', v_proofs, 'writer_rows_on_page_total', jsonb_array_length(coalesce(v_all, '[]'::jsonb)),
    'writer_row_for_ordinal', v_mine,
    'prior_decision', v_match, 'earlier_decisions_on_page', v_prior, 'earlier_decisions_total', v_prior_n, 'row_judgement', v_jud,
    'first_failed', v_verdict, 'why', v_why, 'owner', v_owner, 'next', v_next);
end $d$;
revoke all on function security.admission_item_diagnose_v1(bigint) from public, anon, authenticated, service_role;
comment on function security.admission_item_diagnose_v1(bigint) is
  'CF-247 s1954 (Engine-AdmissionStageTrace), s1955: one admission queue key measured now against the intake writer''s own scope, rows and earlier decisions (exact before any limit); first failed transition. Rank 6; read only.';

-- 8. reason catalogue (engine codes only) and the register
insert into pipeline.admission_reason_catalogue(reason, stage, class, owner, explanation, retry_condition) values
 ('NO_WRITER_DECISION_RETRY', 'offer', 'unfinished', 'S1-Build', 'A complete writer pass left this row without a decision although the writer still reads it with no hold; it is offered again after a wait.', 'next offer, up to admit.no_decision_max_offers'),
 ('NO_WRITER_DECISION_AFTER_RETRIES', 'offer', 'no_offer', 'S1-Build', 'The writer still left the row without a decision after the allowed offers; held, not judged.', 'engine review of the writer pass (stage trace)'),
 ('NO_WRITER_DECISION', 'offer', 'no_offer', 'S1-Build', 'A complete writer pass left this key without a decision, and its row is held now by its own evidence, is for another course, or cannot be measured for this field; held, not judged, not retried.', 'the hold recorded in settle_detail clears, then a new capture or reader job'),
 ('NO_WRITER_ROW', 'offer', 'no_offer', 'S1-Build', 'The writer reads no row with this key''s number on the page now; held, not judged.', 'a new capture or reader job of the page'),
 ('PRIOR_DISPOSITION_NO_REASON', 'decision', 'failure', 'S1-Build', 'An earlier writer decision matched this key but carries no reason; held, never counted as judged.', 'engine review of that decision')
on conflict (reason) do nothing;
update pipeline.admission_reason_catalogue set explanation = 'Before s1955 (14 Dec 2026): a complete writer pass left no decision for this key and none was found earlier; recorded as judged. Since s1955 such keys are NO_WRITER_DECISION, NO_WRITER_DECISION_RETRY or NO_WRITER_ROW.',
       updated_at = now()
 where reason = 'NO_ROW_OFFERED';

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, usage, note, registered_at, updated_at)
values
 ('function', 'security.admit_cricos_courses_v1', 'Platform', 'D74 checks', 'The exact printed-CRICOS course match shared by the admission queue', 'active', '{}', null, 's1955', null, '{}'::jsonb, 'CF-247 s1955 Engine-AdmissionDecisionConsolidation', now(), now()),
 ('function', 'security.admit_prior_decision_v1', 'Platform', 'D74 checks', 'The exact earlier writer decision for an admission queue key, same job first', 'active', '{}', null, 's1955', null, '{}'::jsonb, 'CF-247 s1955 Engine-AdmissionDecisionConsolidation', now(), now()),
 ('function', 'security.admit_no_decision_settle_v1', 'Platform', 'D74 checks', 'Settles keys a complete writer pass left undecided: earlier decision, bounded new offer or recorded hold', 'active', '{}', null, 's1955', null, '{}'::jsonb, 'CF-247 s1955 Engine-AdmissionDecisionConsolidation, Engine-NoDecisionRequeue', now(), now())
on conflict (kind, name) do update set purpose = excluded.purpose, note = coalesce(pipeline.component_register.note || ' | ', '') || excluded.note, updated_at = now();

-- 9. the D74 build key did not move (no d74_* body changed)
do $bk$ begin
  if security.d74_build_key_v1() is distinct from current_setting('s1955.build_key', true) then
    raise exception 's1955: the D74 build key moved'; end if;
end $bk$;
