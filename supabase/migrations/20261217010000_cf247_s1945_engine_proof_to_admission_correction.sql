-- CF-247 s1945: Engine-ProofToAdmission-Correction (exact receipt settlement; readiness-first and field-fair selection; fresh before
--   historical with a protected share; no repeated page-proof requests; explicit reasons for every unfinished proof; measures).
-- Approval (RULE 0.1): Platform Admin, 13 Dec 2026 19:54 AEDT, "I approve Engine-ProofToAdmission-Correction as ONE consolidated
--   global engine PR" (pasted in the S1-Build chat; recorded in the S1-Build outbox under PC-OD3-20261213-04).
-- Measured before (production, s1944 live from 19:33):
--   * Settlement matched a proof to any disposition of its page and course and ranked receipts first, so one intake receipt could be
--     credited to other ordinals of the same page (Programme Control replay: 122 items credited against 21 genuine receipts).
--   * Programme Control at 19:45: 1,763 attempts on 490 items (1,273 repeats), no new arrivals and no fee or English item attempted, no
--     receipts. The first-ranked intake job lacked a current page proof; ready intake, fee and English groups ranked 8th, 19th and 59th
--     for four slots. Proofs waiting for a page proof were offered again every 60 seconds and asked for the same proof each time.
--   * 223 proofs were closed as NO_ROW_TAKEN without saying why; 120 of them had an earlier calendar hold.
-- What changes (generic engine; no university, course, URL, code, word list, amount or date in this file; no security.d74_% function is
-- changed, so the D74 build key does not move, checked at the end):
--   1. Exact settlement: a proof settles only on the disposition with its own identity in the batches its own run wrote (same page and
--      course; for an intake ordinal also the same row). One ordinal admitted for several courses of a shared page keeps all its own
--      receipts (receipt_ids). Two dispositions for one fee or English proof are SETTLEMENT_AMBIGUOUS, never a pass. The writer's own
--      competing-value checks are unchanged. Existing tracking rows are re-checked the same way; no catalogue write is replayed.
--   2. Readiness first: a job with an open page-proof claim (pipeline.d74_proof_claims, state claimed) is not offered; its proofs wait and
--      wake when the claim closes. The writer asks for a page proof once per job, field and proof key (security.d74_proof_claim_v1 already
--      deduplicates claims). A proof still waiting after admit.ready_max_continuations offers is held with its reason.
--   3. Field fairness: each run gives one slot to each field with ready proofs (fees, English, intakes; the order rotates each run), then
--      spends spare slots. A job that does not fit the time left is passed over and the next field is served.
--   4. New and historical: within a field, newly proven proofs of courses lacking the field come first; spare slots go to the release
--      backfill, oldest first, so it cannot starve. Both are counted apart.
--   5. Unfinished proofs: when the writer stops at its batch or time limit, untouched proofs go back to the queue (bounded by
--      admit.ready_max_continuations). After a complete pass a proof with no disposition of its own takes its latest earlier judgement
--      (already filled, or the hold and its reason) or NO_ROW_OFFERED; settled_by records which path decided it.
--   6. Measures: arrivals per hour, distinct proofs processed per hour, new versus historical, repeat share, queue-to-selection and
--      proof-to-receipt p50 and p95, oldest actionable proof per field, waiting jobs passed over, distinct receipts.
--   No consumer API object, cron job, schedule, protected setting, spend or writer is changed or added. Nothing is dropped or deleted.
-- Replaces: security.admit_ready_tick_v1 (prosrc md5 b87397058579d163ed813c04cc68e441), security.proof_admission_measures_v1(timestamptz)
--   (7466ed260d66de27123f403c3c98707a).
-- Retires: nothing.

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.admit_ready_tick_v1()'::regprocedure;
  if v is distinct from 'b87397058579d163ed813c04cc68e441' then raise exception 's1945: security.admit_ready_tick_v1 is not the reviewed body (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.proof_admission_measures_v1(timestamptz)'::regprocedure;
  if v is distinct from '7466ed260d66de27123f403c3c98707a' then raise exception 's1945: security.proof_admission_measures_v1 is not the reviewed body (%)', v; end if;
  perform set_config('s1945.build_key', security.d74_build_key_v1(), true);
end $guard$;

-- 1. settings (G2)
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'admit.ready_max_continuations', 'Proof to admission: offers before a proof is held',
  'A proof returned to the queue because its job stopped at a batch or time limit, or because its page proof was still pending, is offered at most this many times; then it is held with its reason until new evidence arrives.',
  'number', to_jsonb(6), 1, 50, 'offers', 'D74 checks', 'security.admit_ready_tick_v1', 4032, 'CF-247 s1945 Engine-ProofToAdmission-Correction (Platform Admin named approval, 13 Dec 2026 19:54)')
on conflict do nothing;

-- 2. tracking columns
alter table pipeline.admit_ready_items add column if not exists receipt_ids bigint[];
alter table pipeline.admit_ready_items add column if not exists settled_by text;
alter table pipeline.admit_ready_items add column if not exists offers integer not null default 0;
comment on column pipeline.admit_ready_items.receipt_ids is 'CF-247 s1945: every receipt of the proof''s own dispositions (an intake ordinal on a shared page can admit several courses).';
comment on column pipeline.admit_ready_items.settled_by is 'CF-247 s1945: what settled the proof: own_disposition, prior_judgement, continuation, proof_wait, writer_state or audit.';
comment on column pipeline.admit_ready_items.offers is 'CF-247 s1945: times the proof was offered to the writer.';
alter table pipeline.admit_ready_runs add column if not exists waiting_passed integer;
alter table pipeline.admit_ready_runs add column if not exists fields jsonb;
comment on column pipeline.admit_ready_runs.waiting_passed is 'CF-247 s1945: job-fields passed over because a page-proof claim was still open (no repeated request).';
comment on column pipeline.admit_ready_runs.fields is 'CF-247 s1945: the field order used by the run and the jobs taken per field.';
create index if not exists admit_ready_items_field_idx on pipeline.admit_ready_items (field, state, backfilled, proof_at) where state = 'ready';

-- 3. the fast path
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
    if v_left is not null and v_left - v_margin < v_exp then v_deferred := v_deferred + 1; continue; end if;  -- the next field is served instead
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
      -- a complete pass left the proof untouched: its latest earlier judgement on the same page and course (and row, for an ordinal) decides
      with prior as (
        select i.id item_id, pj.reason, pj.row_number, pj.quote
          from pipeline.admit_ready_items i
          left join lateral (
            select d.reason, d.row_number, d.quote from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
             where d.evidence_id = i.evidence_id and b.field = i.field and b.reporting_year = i.reporting_year and b.provider_id = i.provider_id
               and (i.course_id is null or d.course_id = i.course_id) and (i.field <> 'intakes' or i.ordinal is null or d.row_number = i.ordinal)
             order by b.created_at desc limit 1) pj on true
         where i.run_id = v_run and i.state = 'claimed' and (i.provider_id, i.job_id, i.field) = (g.provider_id, g.job_id, g.field)
      )
      update pipeline.admit_ready_items i set
             state = case when p.reason is null then 'judged' when p.reason = 'FIELD_ALREADY_FILLED' then 'already_filled' else 'held' end,
             reason = coalesce(p.reason, 'NO_ROW_OFFERED'), row_number = coalesce(i.row_number, p.row_number), quote = coalesce(i.quote, p.quote),
             settled_by = 'prior_judgement', checked_at = now(), updated_at = now()
        from prior p where i.id = p.item_id;
    end if;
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
revoke all on function security.admit_ready_tick_v1() from public;

-- 4. measures
create or replace function security.proof_admission_measures_v1(p_since timestamptz default null)
 returns jsonb language sql stable security definer set search_path to ''
as $f$
-- CF-247 s1944, extended in s1945: from stored times only (proof stored, queued, selected, receipt, first valid outcome); receipts are
-- counted once each from the proofs' own dispositions; nothing is estimated.
with s as (select coalesce(p_since, now() - interval '1 hour') since, now() at_now),
hrs as (select greatest(extract(epoch from s.at_now - s.since) / 3600.0, 0.01) h from s),
it as (select i.* from pipeline.admit_ready_items i, s where i.receipt_at >= s.since),
rc as (select distinct x.rid from it cross join lateral unnest(coalesce(it.receipt_ids, array[it.receipt_id])) x(rid) where x.rid is not null),
lat as (select extract(epoch from i.receipt_at - i.proof_at) p2r, extract(epoch from i.receipt_at - i.queued_at) q2r,
               extract(epoch from o.first_valid - i.receipt_at) r2v
          from it i left join lateral (select min(v.validated_at) filter (where v.state = 'valid') first_valid
                                         from pipeline.pilot_write_outcomes v where v.receipt_event_id = i.receipt_id) o on true),
sel as (select extract(epoch from i.selected_at - i.queued_at) q2s, i.backfilled from pipeline.admit_ready_items i, s where i.selected_at >= s.since),
arr as (select count(*) filter (where not i.backfilled) n from pipeline.admit_ready_items i, s where i.queued_at >= s.since),
proc as (select i.backfilled, i.offers from pipeline.admit_ready_items i, s where i.updated_at >= s.since and i.offers > 0),
q as (select count(*) filter (where state = 'ready') ready, count(*) filter (where state = 'claimed') claimed,
             count(*) filter (where state = 'waiting_proof') waiting_proof, count(*) filter (where state = 'held') held,
             round(extract(epoch from now() - min(proof_at) filter (where state in ('ready', 'waiting_proof')))) oldest_wait_s
        from pipeline.admit_ready_items),
oldest as (select coalesce(jsonb_object_agg(field || case when backfilled then ':historical' else ':new' end, s), '{}'::jsonb) v
             from (select field, backfilled, round(extract(epoch from now() - min(proof_at))) s from pipeline.admit_ready_items where state = 'ready' group by 1, 2) x),
ev as (select e.id, e.area, (e.detail->>'course_id')::uuid course_id, e.created_at from pipeline.admin_control_events e, s
        where e.action = 'pilot_write_v1' and e.created_at >= s.since and pg_input_is_valid(e.detail->>'course_id', 'uuid')),
jd as (select b.field, d.reason from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id, s
        where b.created_at >= s.since and b.field in ('fees', 'english', 'intakes')),
yr as (select security.d74_reporting_year_v1() y)
select jsonb_build_object(
  'since', (select since from s), 'measured_at', (select at_now from s),
  'queue', (select to_jsonb(q) from q), 'oldest_actionable_s', (select v from oldest),
  'fast_path', jsonb_build_object(
     'arrivals_per_hour', (select round(n / h, 1) from arr, hrs),
     'distinct_processed', (select count(*) from proc), 'distinct_processed_per_hour', (select round(count(*) / max(h), 1) from proc, hrs),
     'processed_new', (select count(*) filter (where not backfilled) from proc), 'processed_historical', (select count(*) filter (where backfilled) from proc),
     'offers', (select coalesce(sum(offers), 0) from proc),
     'repeat_offer_pct', (select round(100.0 * (coalesce(sum(offers), 0) - count(*)) / nullif(sum(offers), 0), 1) from proc),
     'receipts', (select count(*) from rc),
     'proof_to_receipt_s', (select jsonb_build_object('p50', round(percentile_cont(0.5) within group (order by p2r)::numeric, 1),
                                                       'p95', round(percentile_cont(0.95) within group (order by p2r)::numeric, 1),
                                                       'max', round(max(p2r)::numeric, 1)) from lat),
     'queue_to_selected_s', (select jsonb_build_object('p50', round(percentile_cont(0.5) within group (order by q2s)::numeric, 1),
                                                        'p95', round(percentile_cont(0.95) within group (order by q2s)::numeric, 1),
                                                        'new_p95', round((percentile_cont(0.95) within group (order by q2s) filter (where not backfilled))::numeric, 1)) from sel),
     'receipt_to_valid_s', (select jsonb_build_object('n', count(r2v), 'p50', round(percentile_cont(0.5) within group (order by r2v)::numeric, 1),
                                                       'p95', round(percentile_cont(0.95) within group (order by r2v)::numeric, 1)) from lat where r2v is not null),
     'outcomes', (select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) from (select i.field || ':' || i.state || ':' || coalesce(i.reason, '-') || ':' || coalesce(i.settled_by, '-') k, count(*) n
                    from pipeline.admit_ready_items i, s where i.updated_at >= s.since and i.state not in ('ready', 'claimed') group by 1) x),
     'runs', (select jsonb_build_object('runs', count(*), 'avg_ms', round(avg(ms)), 'max_ms', max(ms), 'jobs', sum(jobs), 'deferred_time', sum(deferred_time),
                                        'written', sum(written), 'validated', sum(validated), 'waiting_passed', sum(waiting_passed))
                from pipeline.admit_ready_runs r, s where r.started_at >= s.since)),
  'all_writers', jsonb_build_object(
     'receipts', (select count(*) from ev),
     'course_fields', (select count(distinct (course_id, area)) from ev),
     'course_fields_per_hour', (select round(count(distinct (course_id, area)) / max(h), 1) from ev, hrs),
     'by_area', (select coalesce(jsonb_object_agg(area, n), '{}'::jsonb) from (select area, count(distinct course_id) n from ev group by 1) x),
     'courses_now_complete', (select count(distinct ev.course_id) from ev, yr
                               where not security.admit_course_lacks_v1(ev.course_id, 'official_link', yr.y)
                                 and not security.admit_course_lacks_v1(ev.course_id, 'fees', yr.y)
                                 and not security.admit_course_lacks_v1(ev.course_id, 'intakes', yr.y)),
     'judgements', (select count(*) from jd),
     'already_filled', (select count(*) from jd where reason = 'FIELD_ALREADY_FILLED'),
     'already_filled_share_pct', (select round(100.0 * count(*) filter (where reason = 'FIELD_ALREADY_FILLED') / nullif(count(*), 0), 1) from jd)))
$f$;
revoke all on function security.proof_admission_measures_v1(timestamptz) from public;
grant execute on function security.proof_admission_measures_v1(timestamptz) to service_role;

-- 5. audit of the existing tracking rows (no catalogue write): a receipt is kept only when it is the proof's own; proofs closed as
--    NO_ROW_TAKEN take their latest earlier judgement; proofs waiting for a page proof are re-checked by the new wake rule next run
with own as (
  select i.id, array_agg(d.receipt_id order by d.receipt_id) filter (where d.receipt_id is not null) receipts
    from pipeline.admit_ready_items i
    join pipeline.d74_row_dispositions d on d.batch_id = i.batch_id and d.evidence_id = i.evidence_id
                                        and (i.course_id is null or d.course_id = i.course_id)
                                        and (i.field <> 'intakes' or i.ordinal is null or d.row_number = i.ordinal)
   where i.receipt_id is not null
   group by i.id
)
update pipeline.admit_ready_items i set receipt_ids = o.receipts, receipt_id = o.receipts[1],
       state = case when o.receipts is null then 'held' else i.state end,
       reason = case when o.receipts is null then 'SETTLEMENT_CORRECTED' else i.reason end, settled_by = 'audit', updated_at = now()
  from (select x.id, o.receipts from pipeline.admit_ready_items x left join own o on o.id = x.id where x.receipt_id is not null) o
 where i.id = o.id;
with prior as (
  select i.id, pj.reason, pj.row_number
    from pipeline.admit_ready_items i
    left join lateral (
      select d.reason, d.row_number from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
       where d.evidence_id = i.evidence_id and b.field = i.field and b.reporting_year = i.reporting_year and b.provider_id = i.provider_id
         and (i.course_id is null or d.course_id = i.course_id) and (i.field <> 'intakes' or i.ordinal is null or d.row_number = i.ordinal)
       order by b.created_at desc limit 1) pj on true
   where i.state = 'judged' and i.reason = 'NO_ROW_TAKEN'
)
update pipeline.admit_ready_items i set
       state = case when p.reason is null then 'judged' when p.reason = 'FIELD_ALREADY_FILLED' then 'already_filled' else 'held' end,
       reason = coalesce(p.reason, 'NO_ROW_OFFERED'), row_number = coalesce(i.row_number, p.row_number), settled_by = 'audit', updated_at = now()
  from prior p where i.id = p.id;
update pipeline.admit_ready_items set offers = attempts where offers = 0 and attempts > 0;

-- 6. housekeeping (Decision 260)
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, usage, note, registered_at, updated_at)
values ('function', 'security.admit_ready_tick_v1', 'Platform', 'D74 checks', 'Proof to admission: validates new receipts, then judges ready container proofs through the D74 writer, one job per field first, newest proofs of courses lacking the field first', 'active', '{}', null, 's1944', null, '{}'::jsonb,
        'CF-247 s1945: exact settlement, readiness-first, field-fair, no repeated page-proof requests', now(), now())
on conflict (kind, name) do update set purpose = excluded.purpose, note = coalesce(pipeline.component_register.note || ' | ', '') || excluded.note, updated_at = now();

-- 7. the D74 build key did not move
do $bk$ begin
  if security.d74_build_key_v1() is distinct from current_setting('s1945.build_key', true) then
    raise exception 's1945: the D74 build key moved (% to %)', current_setting('s1945.build_key', true), security.d74_build_key_v1(); end if;
end $bk$;
