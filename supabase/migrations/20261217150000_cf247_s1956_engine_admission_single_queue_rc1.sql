-- CF-247 s1956: Engine-AdmissionSingleQueue, release candidate 1. Items 7 and 8 of the Platform Admin's mandate (14 Dec 2026 22:55 AEDT, by name).
-- Item 7: the offer trace of security.admit_ready_tick_v1 listed and counted its keys by run_id after settlement, so every key whose run_id
--   settlement clears (proof wait, writer busy or error, continuation, the s1955 new offer) dropped out of the trace: S2-Admission-Shadow's traces
--   14, 16, 18, 22 and 23. The tick now keeps the ids it claimed for each job and builds the trace from them. Settlement is unchanged.
-- Item 8: existing-year fee changes go to Layer 4 review and the held value is preserved pending approval. Fee proofs for a course that already
--   holds an active international fee for the year are parked by tick step 3 (unchanged); new security.admit_fee_change_review_v1 then opens one
--   Layer 4 provider_current_tuition_validation review item for a clean proof whose amount differs (held row as before_value, proved row as proposed_value)
--   and holds the key FEE_CHANGE_LAYER4_REVIEW. The held fee is changed only by the Layer 4 decision (security.layer4_tuition_apply_impl). An
--   identical amount stays parked. The proved amount is compared annualised, as the fee writer stores it; a per-session, per-semester or
--   whole-course figure is never compared with an annual one and stays parked (basis_not_comparable). Setting admit.fee_change_layer4_on:
--   1 (the default) opens the review; 0 switches it off without a release.
-- No security.d74_* body changes (the D74 build key does not move); no catalogue value, writer, eligibility, job, consumer object or spend.
-- Guard: the live tick is compared with comment lines that start a line removed (the CLI schema dump drops them), so the same check holds on the
--   live project and on the local rebuild.
-- Replaces: security.admit_ready_tick_v1 (s1955 body; md5 without column-0 comment lines 31ccb6466b359f578ca6d178d0321c76)
-- Replaces: security.admit_no_decision_settle_v1 (s1955 body; md5 without column-0 comments 67a441ad23d41ca4efaa04bf17461f58): a missing value is not settled ADMITTED
-- Replaces (in place, guarded): security.layer4_tuition_apply_impl source lookup (falls back to the source on an item this release opens)
-- Retires: the run_id-based item list and settlement map of the offer trace
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $guard$
declare v text;
begin
  select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc where oid = 'security.admit_ready_tick_v1()'::regprocedure;
  if v is distinct from '31ccb6466b359f578ca6d178d0321c76' then raise exception 's1956: security.admit_ready_tick_v1 is not the reviewed s1955 body (%)', v; end if;
  select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc
   where oid = 'security.admit_no_decision_settle_v1(bigint,uuid,uuid,text,integer,jsonb,timestamptz)'::regprocedure;
  if v is distinct from '67a441ad23d41ca4efaa04bf17461f58' then raise exception 's1956: security.admit_no_decision_settle_v1 is not the reviewed s1955 body (%)', v; end if;
  perform set_config('s1956.build_key', security.d74_build_key_v1(), true);
end $guard$;

-- 1. setting (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'admit.fee_change_layer4_on', 'Admission: send existing-year fee changes to Layer 4', '1 opens one Layer 4 review when a proved fee differs from the fee held for the year; the held fee stays until it is approved. 0 leaves such proofs parked.',
        'number', to_jsonb(1), 0, 1, 'switch', 4049, 'D74 checks', 'security.admit_fee_change_review_v1 (s1956)', 'CF-247 s1956 Engine-AdmissionSingleQueue item 8 (Platform Admin, 14 Dec 2026)')
on conflict do nothing;

-- 2. Existing-year fee changes go to Layer 4 (Platform Admin mandate item 8): a fee proof for a course that already holds an active international
--    fee for the year is parked by tick step 3 (the field is held). If its own checks pass and its amount differs from the held amount, one Layer 4
--    review item opens with the held value as before_value and the proved value as proposed_value. The held value is never changed here; it changes
--    only through the Layer 4 decision (security.layer4_tuition_apply_impl). An identical amount stays parked: no duplicate.
create or replace function security.admit_fee_change_review_v1(p_ids bigint[])
returns jsonb language plpgsql security definer set search_path = '' as $function$
-- CF-247 s1956 Engine-AdmissionSingleQueue item 8. Called by security.admit_ready_tick_v1 step 3 with the fee keys it has just parked.
declare
  r record; v_opened integer := 0; v_same integer := 0; v_refused integer := 0; v_basis integer := 0; v_open uuid; v_period text; v_band text; v_ann jsonb; v_amt numeric;
begin
  if security.pipeline_num_v1('admit.fee_change_layer4_on', 1) < 1 then return jsonb_build_object('on', false); end if;
  for r in
    select i.id item, i.course_id, i.reporting_year yr, i.evidence_id, pc.id cand, pc.value, pc.quote, pc.checks, pc.evidence_sha256, e.content_hash,
           case when pc.value->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (pc.value->>'amount')::numeric end amount,
           coalesce(pc.value->>'period', '') period,
           case lower(c.duration_unit) when 'years' then c.duration_value when 'semesters' then c.duration_value / 2 when 'months' then c.duration_value / 12
                                       when 'weeks' then c.duration_value / 52 end course_years,
           (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'amount', f.amount, 'currency_code', f.currency_code, 'basis', f.basis, 'fee_year', f.fee_year,
                                                         'evidence_id', f.evidence_id) order by f.id), '[]'::jsonb)
              from catalogue.course_fees f where f.course_id = i.course_id and f.status = 'active' and f.audience = 'international'
                and f.fee_year = i.reporting_year and f.fee_type = 'provider_current_tuition') held
      from pipeline.admit_ready_items i
      join pipeline.d74_proved_candidates pc on i.source = 'candidate' and pc.id = i.source_row_id and pc.field = 'fees'
      join pipeline.evidence_artifacts e on e.id = pc.evidence_id
      join catalogue.courses c on c.id = i.course_id
     where i.id = any (p_ids) and i.field = 'fees' and i.state = 'not_lacking' and i.course_id is not null
     order by i.id
  loop
    -- the proof's own checks, as the fee writer applies them; anything short of a clean proof is left parked
    if r.amount is null or r.amount <= 0 or r.content_hash is null or r.evidence_sha256 is distinct from r.content_hash
       or coalesce((r.checks->>'domestic_view')::boolean, false) or (r.checks->>'international_view')::boolean is distinct from true
       or (r.checks->>'target_year')::boolean is distinct from true or coalesce((r.checks->>'year_disclaimer')::boolean, false)
       or (r.checks->>'quote_on_page')::boolean is distinct from true or (r.checks->>'aud_value')::boolean is distinct from true
       or (r.checks->>'period_allowed')::boolean is distinct from true or (r.checks->>'basis_proved')::boolean is distinct from true
       or jsonb_array_length(r.held) <> 1 then
      v_refused := v_refused + 1; continue;
    end if;
    -- the proved amount is compared as the fee writer stores it (annualised over the printed period); a per-session, per-semester or whole-course
    -- figure is not compared with an annual one: it stays parked (basis_not_comparable), never a Layer 4 change
    v_ann := security.fee_annualise_v1(r.amount, coalesce(nullif(r.period, ''), 'year'), null, r.course_years);
    if v_ann->>'held' is not null or v_ann->>'basis' is distinct from 'annual' or coalesce(r.held->0->>'basis', '') not in ('annual', 'indicative_annual') then
      v_basis := v_basis + 1; continue;
    end if;
    v_amt := (v_ann->>'amount')::numeric;
    if (r.held->0->>'amount')::numeric = v_amt then v_same := v_same + 1; continue; end if;  -- identical: unchanged, no duplicate
    v_band := security.d74_fee_level_reason_v2(r.course_id, r.amount, r.period);
    if v_band is distinct from 'OK' then v_refused := v_refused + 1; continue; end if;
    v_period := 'annual';
    select l.id into v_open from pipeline.layer4_review_items l
     where l.entity_type = 'course' and l.entity_id = r.course_id and l.field_code = 'provider_current_tuition_validation' and l.status in ('pending', 'more_evidence')
       and l.proposed_value->>'fee_year' = r.yr::text and l.proposed_value->>'amount' = v_amt::text
     limit 1;
    if v_open is null then
      insert into pipeline.layer4_review_items (entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state, status,
                                                escalation_reason, change_control_ref)
      values ('course', r.course_id, 'provider_current_tuition_validation', r.evidence_id, r.held->0,
              jsonb_build_object('amount', v_amt, 'currency_code', 'AUD', 'basis', v_period, 'fee_year', r.yr, 'audience', 'international'),
              jsonb_build_object('source', 'admit_fee_change_review_v1', 'admission_key', r.item, 'proof_candidate', r.cand, 'quote', left(r.quote, 500),
                                 'checks', r.checks, 'period', r.period, 'printed_amount', r.amount,
                                 'source_id', security.coverage_sweep_source((select c.provider_id from catalogue.courses c where c.id = r.course_id))),
              '{}'::jsonb, 'pending',
              format('The university''s page now shows a %s international fee of A$%s, different from the A$%s we hold. The held fee stays until this change is approved.',
                     r.yr, to_char(v_amt, 'FM999,999,990.00'), to_char((r.held->0->>'amount')::numeric, 'FM999,999,990.00')),
              'CF-CHG-20260915-247')
      returning id into v_open;
      v_opened := v_opened + 1;
    end if;
    update pipeline.admit_ready_items i set state = 'held', reason = 'FEE_CHANGE_LAYER4_REVIEW', settled_by = 'layer4_review',
           settle_detail = jsonb_build_object('layer4_item', v_open, 'held_fee', r.held->0->'id', 'held_amount', r.held->0->'amount', 'proved_amount', v_amt),
           checked_at = now(), updated_at = now()
     where i.id = r.item;
  end loop;
  return jsonb_build_object('opened', v_opened, 'identical', v_same, 'basis_not_comparable', v_basis, 'left_parked', v_refused);
end $function$;
revoke all on function security.admit_fee_change_review_v1(bigint[]) from public, anon, authenticated, service_role;
comment on function security.admit_fee_change_review_v1(bigint[]) is 'CF-247 s1956 (Engine-AdmissionSingleQueue item 8): a proved different fee for a year already held opens one Layer 4 review item; the held fee is preserved until the Layer 4 decision.';

-- 2b. the Layer 4 tuition decision reads the fee's source from its evidence; D74 evidence carries none (the D74 writer uses the university's
--     coverage source). For an item opened by admit_fee_change_review_v1 the decision uses the source recorded on the item. Guarded text edit:
--     the anchor must occur exactly once.
do $l4$
declare d text; a text := 'select source_id into v_source from pipeline.evidence_artifacts where id=v_item.evidence_id;'; b text := '  returning id into v_fee;';
begin
  select pg_get_functiondef('security.layer4_tuition_apply_impl(uuid,uuid,jsonb,text)'::regprocedure) into d;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's1956: layer4_tuition_apply_impl source anchor not found once'; end if;
  d := replace(d, a, 'select coalesce(e.source_id, case when v_item.layer2_state->>''source'' = ''admit_fee_change_review_v1'' then nullif(v_item.layer2_state->>''source_id'', '''')::uuid end) into v_source from pipeline.evidence_artifacts e where e.id=v_item.evidence_id;  -- s1956: a D74 fee change item carries its source');
  -- an approved change replaces the held fee: the approved row is written first, then the held rows of the same year are superseded
  if (length(d) - length(replace(d, b, ''))) / length(b) <> 1 then raise exception 's1956: layer4_tuition_apply_impl insert anchor not found once'; end if;
  d := replace(d, b, b || '
  if v_item.layer2_state->>''source'' = ''admit_fee_change_review_v1'' and v_fee is not null then  -- s1956 item 8: the approved change replaces the held fee
    update catalogue.course_fees f set status = ''superseded'', updated_at = now(),
           notes = left(coalesce(f.notes, '''') || '' | superseded by Layer 4 review item '' || v_item.id, 1000)
     where f.course_id = v_item.entity_id and f.status = ''active'' and f.audience = v_aud and f.fee_year is not distinct from v_year
       and f.fee_type = ''provider_current_tuition'' and f.id <> v_fee;
  end if;');
  execute d;
end $l4$;

-- 2c. a missing value is never called ADMITTED because the same job decided it earlier (PC-V73-20261215-35 release hold): the s1955
--     settlement holds such a key ADMITTED_VALUE_MISSING, with the earlier decision kept in settle_detail. Restoring the value needs a new
--     reading of the page: the D74 writers decide each row once per job (named scope Engine-RestoreMissingAdmitted).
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
    select i.id, pj.match, pj.batch_id, pj.at, pj.reason, pj.row_number, pj.quote,
           -- s1956: an earlier ADMITTED or FIELD_ALREADY_FILLED decision does not settle a key whose field is missing now
           (pj.reason in ('ADMITTED', 'FIELD_ALREADY_FILLED') and i.course_id is not null
            and security.admit_field_missing_v1(i.course_id, i.field, i.reporting_year)) gone
      from pipeline.admit_ready_items i
      cross join lateral security.admit_prior_decision_v1(i.provider_id, i.job_id, i.field, i.reporting_year, i.evidence_id, i.course_id, i.ordinal) pj
     where i.run_id = p_run and i.state = 'claimed' and (i.provider_id, i.job_id, i.field) = (p_provider, p_job, p_field)
  ), u as (
    update pipeline.admit_ready_items i set
           state = case when m.gone then 'held' when m.reason = 'FIELD_ALREADY_FILLED' then 'already_filled' else 'held' end,
           reason = case when m.gone then 'ADMITTED_VALUE_MISSING' else coalesce(m.reason, 'PRIOR_DISPOSITION_NO_REASON') end, row_number = coalesce(i.row_number, m.row_number), quote = coalesce(i.quote, m.quote),
           settled_by = 'prior_judgement', settle_detail = jsonb_build_object('match', m.match, 'batch', m.batch_id, 'decided_at', m.at, 'writer', v_writer, 'earlier_reason', m.reason,
                                              'value_missing_now', m.gone),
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

-- 3. the tick: claimed ids kept for the trace (item 7); parked fee keys offered to the Layer 4 review (item 8)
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
  v_cids bigint[]; v_fee_parked bigint[];  -- s1956: the keys claimed for this job in this run, kept for the trace whatever settlement does to run_id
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
  ), u as (
  update pipeline.admit_ready_items i set state = 'not_lacking', reason = 'FIELD_HELD_LEFT_TO_SWEEP', settled_by = 'writer_state', checked_at = now(), updated_at = now()
    from p where i.id = p.id
  returning i.id, i.field)
  select count(*), coalesce(array_agg(u.id order by u.id) filter (where u.field = 'fees'), '{}'::bigint[]) into v_parked, v_fee_parked from u;
  -- s1956 item 8: a parked fee proof whose amount differs from the held fee for the year opens one Layer 4 review; the held fee is kept
  if cardinality(v_fee_parked) > 0 then
    begin
      perform security.admit_fee_change_review_v1(v_fee_parked);
    exception when others then
      null;  -- a review that cannot open leaves the keys parked, exactly as before
    end;
  end if;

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
    with c as (
      update pipeline.admit_ready_items i set state = 'claimed', run_id = v_run, selected_at = coalesce(i.selected_at, clock_timestamp()),
             attempts = i.attempts + 1, offers = i.offers + 1, updated_at = now()
       where i.state = 'ready' and (i.provider_id, i.job_id, i.field, i.reporting_year) = (g.provider_id, g.job_id, g.field, v_year)
         and (i.next_at is null or i.next_at <= now())
      returning i.id)
    select coalesce(array_agg(c.id order by c.id), '{}'::bigint[]), count(*) into v_cids, v_cj from c;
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
                       where i.id = any(v_cids) group by 1) x),  -- s1956: by the claimed ids, so keys whose run_id settlement cleared still count
        'items', (select coalesce(jsonb_agg(i.id order by i.id), '[]'::jsonb) from (
                    select x.id from unnest(v_cids) x(id)
                     order by x.id limit security.pipeline_num_v1('trace.admission_items_per_offer', 50)::integer) i)));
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

insert into pipeline.admission_reason_catalogue(reason, stage, class, owner, explanation, retry_condition) values
 ('ADMITTED_VALUE_MISSING', 'decision', 'failure', 'S1-Build', 'This job admitted (or found) the value earlier, but the field is missing now. Held, never counted as admitted.', 'a new reading of the page (Engine-RestoreMissingAdmitted)'),
 ('FEE_CHANGE_LAYER4_REVIEW', 'decision', 'policy_hold', 'Layer 4', 'The university page proves a different fee for a year already held. One Layer 4 review is open; the held fee stays until it is approved.', 'the Layer 4 decision')
on conflict (reason) do nothing;
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, usage, note, registered_at, updated_at)
values ('function', 'security.admit_fee_change_review_v1', 'Platform', 'D74 checks', 'Opens one Layer 4 review for a proved fee that differs from the fee held for the year', 'active', '{}', null, 's1956', null, '{}'::jsonb,
        'CF-247 s1956 Engine-AdmissionSingleQueue item 8', now(), now())
on conflict (kind, name) do update set purpose = excluded.purpose, note = excluded.note, updated_at = now();

do $bk$ begin
  if security.d74_build_key_v1() is distinct from current_setting('s1956.build_key', true) then raise exception 's1956: the D74 build key moved'; end if;
end $bk$;
