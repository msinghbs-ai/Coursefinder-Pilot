-- CF-247 PR N "Write once proved". APPROVED BY NAME: Platform Admin, 10 Dec 2026 19:35 AEDT, relayed by COORD-S1 (relay 2476). Design note:
-- S2BUILD-20261210-2015 (relay 2490); admin docs/platform/globaled-pim/v7.2/D74-WRITE-ONCE-PROVED.md. Generic engine work: no university, course,
-- address, pattern, amount, date or period wording is written here (RULE 0.5, 0.7). Admission rules do not change (GOLD2 identity, quote, year,
-- international view, manual locks, Layer 4 and golden-page holds).
--
-- Problem (live, 10 Dec 19:33): a written batch waits for its read-back (including "consumer showing") before the university's next batch may be
-- written (PRIOR_D57_BATCH_PENDING_OR_STOPPED), so a non-write check gated proved rows for 23+ minutes. And a page could be proved twice (container
-- and database) during the switch-over.
--
-- 1. One proof per page: security.d74_container_pages_v1 names the pages whose container proof meets PR J's own conditions page by page
--    (d74.proof_source = container; the reading carries a d74_proof block for the year on the current rules sha; its candidates are portable;
--    equivalence clean for the field, build and sha). The fee, English and intake picks take those pages' container rows and the database proof
--    (PR L's stored chunks) only for the other pages; never both. PR L's readiness, claims and prover cover only the database pages
--    (security.d74_proof_kind_pages_v1; English tests, which have no container proof, cover every page). All pages container = J's candidates
--    path; none (d74.proof_source = db) = the database path as before.
-- 2. No prior-batch gate: the PRIOR_D57_BATCH_PENDING_OR_STOPPED check leaves the fee, English, intake, closing-date and duration batches, and the
--    awaiting-read-back exclusion leaves the candidate pickers and the promoter. The fee/English and intake ticks write a job's batches back to back
--    (security.d74_job_batches_v1) while the tick's time setting lasts, at most d74.batches_per_job_per_tick.
-- 3. The validator and the consumer read-back keep running in the ticks, bounded by their settings, and gate nothing; every write keeps its receipt
--    and outcomes stay valid / invalid / cannot_validate.
-- 4. Stop rule (security.d74_write_stop_v1): a university's writes of a field stop only when its invalid share of the field's written receipts in
--    the last d74.write_stop_window_hours passes d74.intake_max_invalid_pct (the existing test, security.d74_batch_must_stop_v1), or the existing row
--    holds apply. The pickers skip a stopped university without judging it, so it resumes when the share recovers. Consumer not showing is reported
--    (validator lag), never a stop.
-- 5. Telemetry: pipeline.d74_write_runs (rows written, batches, seconds per 1,000 rows, validator lag, invalid share, stops and why).
-- Guards: each live body is md5-checked first (read 10 Dec 2026 20:15 AEDT); each edit point is found exactly once; PR L's own functions are
-- replaced whole after their md5 check. G1: no new job. G2: d74.batches_per_job_per_tick, d74.write_stop_window_hours. G3: no consumer object.
-- Nothing dropped or deleted.
-- live md5 before: security.d74_english_batch_v1 902ca19a4f8ae8f7dad0144c62c57ad3; security.d74_fee_batch_v1 e0234df23c2b2fa453329c0784a71f1f;
--   security.d74_intake_batch_v1 268c77f71eff2c59029e1adc5bc3e44e; security.d74_deadline_batch_v1 7ac730c8d4f4d22f990d7e34f26a6d46;
--   security.d74_duration_batch_v1 c62a9ac572d102be552b9046ca45d23c; security.d74_field_candidates_v1 4c98437539ec313d112bbe79787ca7c1;
--   security.d74_intake_candidates_v1 9f1db0472543dc7f29b86c0f52cc5d7c; security.d74_extra_candidates_v1 2356a3e4281325e0033cb44b76859623;
--   security.d74_promote_tick_v1 2b9077bfbcd8ce6d168008fe75869812; security.d74_fields_tick_v1 0c167e28488eb8cbc6c1ce905e084eea;
--   security.d74_intakes_tick_v1 8c2597f23478326da5e1a98b9a1aa5c0; security.d74_english_proofs_pick_v1 bcd597667bd51a50917cfa82d1973e66;
--   security.d74_fee_proofs_pick_v1 4d62c4e94d37fe7c1e4cf611a513187a; security.d74_intake_proofs_pick_v1 89a04584194c927c7b4c1f654070c2e0;
--   security.d74_proof_ready_v1 a0f0f38f21ea72dff3a0993df9b4b0ca; security.d74_proof_claim_v1 7911b62a35e6fdc4a00e3bd2b4a3a907;
--   security.d74_proof_prove_v1 c80c3490ff566fe5b313bf55f24aa385.
-- Replaces: security.d74_english_batch_v1, security.d74_fee_batch_v1, security.d74_intake_batch_v1, security.d74_deadline_batch_v1,
--   security.d74_duration_batch_v1 (prior-batch gate -> stop rule), security.d74_field_candidates_v1, security.d74_intake_candidates_v1,
--   security.d74_extra_candidates_v1, security.d74_promote_tick_v1 (awaiting exclusion -> stop rule), security.d74_fields_tick_v1,
--   security.d74_intakes_tick_v1 (back-to-back batches, telemetry), security.d74_english_proofs_pick_v1, security.d74_fee_proofs_pick_v1,
--   security.d74_intake_proofs_pick_v1, security.d74_proof_ready_v1, security.d74_proof_claim_v1, security.d74_proof_prove_v1 (one proof per page); in place
-- Retires: nothing (the prior-batch gate is removed in place)
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $chk$
declare r record;
begin
  for r in select * from (values
    ('security.d74_english_proofs_pick_v1(uuid,uuid,integer)', 'bcd597667bd51a50917cfa82d1973e66'),
    ('security.d74_fee_proofs_pick_v1(uuid,uuid,integer)', '4d62c4e94d37fe7c1e4cf611a513187a'),
    ('security.d74_intake_proofs_pick_v1(uuid,uuid,integer)', '89a04584194c927c7b4c1f654070c2e0'),
    ('security.d74_proof_ready_v1(uuid,uuid,text,integer)', 'a0f0f38f21ea72dff3a0993df9b4b0ca'),
    ('security.d74_proof_claim_v1(uuid,uuid,text,integer)', '7911b62a35e6fdc4a00e3bd2b4a3a907'),
    ('security.d74_proof_prove_v1()', 'c80c3490ff566fe5b313bf55f24aa385')) v(fn, m) loop
    if (select md5(prosrc) from pg_proc where oid = r.fn::regprocedure) <> r.m then raise exception 'PR N: % is not the expected live body', r.fn; end if;
  end loop;
end
$chk$;

-- G2
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'd74.batches_per_job_per_tick', 'D74: batches per job per tick', 'A D74 tick writes one job''s batches back to back, up to this many, while its time setting lasts; read-back and validation run beside it and gate nothing.',
  'number', to_jsonb(20), 1, 500, 'batches', 'D74 admission', 'security.d74_job_batches_v1', 3815, 'CF-247 PR N (Platform Admin approval 10 Dec 2026 19:35)'),
 ('pipeline', 'd74.write_stop_window_hours', 'D74: invalid share window', 'A university''s writes of a field stop when its invalid share of that field''s receipts written in this window passes d74.intake_max_invalid_pct.',
  'number', to_jsonb(24), 1, 336, 'hours', 'D74 admission', 'security.d74_write_stop_v1', 3816, 'CF-247 PR N (Platform Admin approval 10 Dec 2026 19:35)')
on conflict (toolset_key, key) do nothing;

create table if not exists pipeline.d74_write_runs (
  id bigint generated always as identity primary key,
  run_at timestamptz not null default now(),
  tick text not null,
  started_at timestamptz,
  ms integer,
  batches integer not null default 0,
  rows_written integer not null default 0,
  seconds_per_1000_rows numeric,
  validator_lag_seconds numeric,
  invalid_share_pct numeric,
  stops jsonb not null default '[]'::jsonb,
  detail jsonb not null default '{}'::jsonb
);
comment on table pipeline.d74_write_runs is 'CF-247 PR N: D74 write telemetry per tick: rows written, batches, seconds per 1,000 rows, validator lag (oldest receipt with no outcome), invalid share and the universities stopped, with why.';

-- 1. one proof per page
create or replace function security.d74_container_pages_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
returns uuid[] language plpgsql stable security definer set search_path = '' as $fn$
declare v_cur text; v_build text; v_out uuid[];
begin
  if p_field not in ('fees', 'english', 'intakes') then return '{}'::uuid[]; end if;
  if coalesce(security.toolset_setting('pipeline', 'd74.proof_source') #>> '{}', 'db') <> 'container' then return '{}'::uuid[]; end if;
  v_cur := security.d74_rules_sha_v1(p_provider, p_year);
  select j.reader_build into v_build from pipeline.reader_jobs j where j.id = p_job;
  if not coalesce(security.d74_proof_equivalence_clean_v1(p_field, v_build, v_cur), false) then return '{}'::uuid[]; end if;
  select coalesce(array_agg(distinct r.evidence_id), '{}'::uuid[]) into v_out
    from pipeline.reader_job_item_results r
    join pipeline.evidence_artifacts e on e.id = r.evidence_id and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = p_provider
   where r.job_id = p_job and r.route = 'fields_v1' and r.status = 'ok'
     and r.output -> 'd74_proof' ->> 'year' = p_year::text and r.output -> 'd74_proof' ->> 'rules_sha' = v_cur
     and (p_field in ('fees', 'english') or coalesce(r.output -> 'd74_proof' ->> 'version', '') not in ('', 'd74-proof-v1'))
     and not exists (select from pipeline.d74_proved_candidates c where c.evidence_id = r.evidence_id and c.route = r.route and c.reader_version = r.reader_version
                       and c.field = p_field and c.reporting_year = p_year and not c.portable)
     and not exists (select from pipeline.d74_proved_rows c where c.evidence_id = r.evidence_id and c.route = r.route and c.reader_version = r.reader_version
                       and c.field = p_field and c.reporting_year = p_year and not c.portable);
  return v_out;
end $fn$;
comment on function security.d74_container_pages_v1(uuid, uuid, text, integer) is 'CF-247 PR N: the pages of a job whose container proof meets PR J''s conditions page by page (proof source container, d74_proof block for the year on the current rules sha, portable candidates, equivalence clean); empty when the proof source is db.';

create or replace function security.d74_proof_kind_pages_v1(p_provider uuid, p_job uuid, p_kind text, p_year integer)
returns table(evidence_id uuid, sha text) language sql stable security definer set search_path = '' as $fn$
  with c as materialized (
    select case when p_kind = 'english_tests' then '{}'::uuid[] else security.d74_container_pages_v1(p_provider, p_job, p_kind, p_year) end cp)
  select pg.evidence_id, pg.sha from security.d74_proof_pages_v1(p_job) pg cross join c where not (pg.evidence_id = any (c.cp))
$fn$;
comment on function security.d74_proof_kind_pages_v1(uuid, uuid, text, integer) is 'CF-247 PR N: the pages of a job the database proves for one kind: every page less the container-proved pages (English tests: every page).';

create or replace function security.d74_proof_ready_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
returns boolean language sql stable security definer set search_path = '' as $fn$
  -- CF-247 PR N: only the pages the database proves for each kind
  with k as materialized (
    select security.d74_job_inputs_key_v1(p_provider, p_field, p_year, null) inputs_key,
           now() - make_interval(mins => security.pipeline_num_v1('d74.proof_checkpoint_max_age_minutes', 120)::integer) fresh)
  select not exists (
    select from unnest(security.d74_proof_kinds_v1(p_field)) kd(kind) cross join lateral security.d74_proof_kind_pages_v1(p_provider, p_job, kd.kind, p_year) pg cross join k
     where not exists (select from pipeline.d74_proof_checkpoints c
                        where (c.job_id, c.kind, c.reporting_year, c.evidence_id, c.evidence_sha256, c.inputs_key) = (p_job, kd.kind, p_year, pg.evidence_id, pg.sha, k.inputs_key)
                          and c.proved_at >= k.fresh))
$fn$;

create or replace function security.d74_proof_claim_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  v_key text := security.d74_job_inputs_key_v1(p_provider, p_field, p_year, null);
  v_chunk int := greatest(1, security.pipeline_num_v1('d74.proof_chunk_pages', 25)::int);
  v_per_job int := greatest(1, security.pipeline_num_v1('d74.proof_claims_per_job', 8)::int);
  v_fresh timestamptz := now() - make_interval(mins => security.pipeline_num_v1('d74.proof_checkpoint_max_age_minutes', 120)::int);
  v_acct jsonb; v_open int; v_new int := 0; v_total int; v_todo int; v_todo_ids uuid[];
begin
  if p_field is null or security.d74_proof_kinds_v1(p_field) is null then raise exception 'INVALID_INPUT: field %', p_field using errcode = '22023'; end if;
  v_acct := security.d74_proof_account_v1();
  if exists (select from pipeline.d74_proof_parks k where (k.job_id, k.field, k.reporting_year, k.inputs_key) = (p_job, p_field, p_year, v_key)) then
    return jsonb_build_object('state', 'held', 'reason', 'PROOF_TIMEOUT_PARKED', 'job_id', p_job, 'field', p_field, 'accounting', v_acct);
  end if;
  update pipeline.d74_proof_claims set state = 'superseded', finished_at = now()
   where (job_id, field, reporting_year) = (p_job, p_field, p_year) and state = 'claimed' and inputs_key <> v_key;
  select count(*) into v_open from pipeline.d74_proof_claims k where (k.job_id, k.field, k.reporting_year, k.inputs_key) = (p_job, p_field, p_year, v_key) and k.state = 'claimed';
  -- CF-247 PR N: the pages the database proves for each kind of the field (container-proved pages are not proved again)
  select coalesce(array_agg(t.evidence_id order by t.evidence_id), '{}') into v_todo_ids from (
    select distinct pg.evidence_id from unnest(security.d74_proof_kinds_v1(p_field)) kd(kind)
      cross join lateral security.d74_proof_kind_pages_v1(p_provider, p_job, kd.kind, p_year) pg
     where not exists (select from pipeline.d74_proof_checkpoints c
                        where (c.job_id, c.kind, c.reporting_year, c.evidence_id, c.evidence_sha256, c.inputs_key) = (p_job, kd.kind, p_year, pg.evidence_id, pg.sha, v_key)
                          and c.proved_at >= v_fresh)
       and not exists (select from pipeline.d74_proof_claims k where (k.job_id, k.field, k.reporting_year, k.inputs_key) = (p_job, p_field, p_year, v_key)
                         and k.state = 'claimed' and pg.evidence_id = any (k.evidence_ids))) t;
  v_todo := cardinality(v_todo_ids);
  select count(*) into v_total from security.d74_proof_pages_v1(p_job);
  if v_open < v_per_job and v_todo > 0 then
    insert into pipeline.d74_proof_claims(provider_id, job_id, field, reporting_year, inputs_key, evidence_ids)
    select p_provider, p_job, p_field, p_year, v_key, array_agg(t.evidence_id order by t.evidence_id)
      from (select u.evidence_id, (u.n - 1) / v_chunk grp from unnest(v_todo_ids) with ordinality u(evidence_id, n)) t
     group by t.grp order by t.grp limit v_per_job - v_open;
    get diagnostics v_new = row_count;
  end if;
  return jsonb_build_object('state', 'busy', 'reason', 'PROOF_CHECKPOINT_PENDING', 'job_id', p_job, 'field', p_field, 'pages', v_total,
                            'unclaimed', v_todo, 'open_claims', v_open + v_new, 'new_claims', v_new, 'accounting', v_acct);
end $fn$;

create or replace function security.d74_proof_prove_v1()
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  v_t0 timestamptz := clock_timestamp();
  v_budget_ms numeric := 1000 * security.pipeline_num_v1('d74.proof_call_seconds', 30);
  v_fresh timestamptz := now() - make_interval(mins => security.pipeline_num_v1('d74.proof_checkpoint_max_age_minutes', 120)::int);
  v_iso boolean; c record; v_kind text; v_c0 timestamptz; v_ms int; v_last int := 0; v_done int := 0; v_pages int := 0; v_rows int; v_claim_rows int;
  v_resumed int := 0; v_before int; v_detail jsonb := '[]'::jsonb; v_seen uuid[] := '{}'; v_total_ms int; v_kpages uuid[];
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-proof-prove')) then return jsonb_build_object('state', 'busy'); end if;
  v_iso := exists (select from pipeline.d74_proof_claims where state = 'claimed' and attempts > 0);
  for c in select * from pipeline.d74_proof_claims k where k.state = 'claimed' and (not v_iso or k.attempts > 0)
            order by k.attempts desc, k.id limit case when v_iso then 1 end loop
    -- fixed: 1.5 x the last chunk's time is the safety margin before the run's time setting
    exit when v_done > 0 and extract(epoch from clock_timestamp() - v_t0) * 1000 + 1.5 * v_last > v_budget_ms;
    if security.d74_job_inputs_key_v1(c.provider_id, c.field, c.reporting_year, null) is distinct from c.inputs_key then
      update pipeline.d74_proof_claims set state = 'superseded', finished_at = now() where id = c.id;
      continue;
    end if;
    if not (c.job_id = any (v_seen)) then
      select count(distinct p.evidence_id) into v_before from pipeline.d74_proof_checkpoints p
       where (p.job_id, p.kind, p.reporting_year, p.inputs_key) = (c.job_id, (security.d74_proof_kinds_v1(c.field))[1], c.reporting_year, c.inputs_key) and p.proved_at >= v_fresh;
      v_resumed := v_resumed + v_before; v_seen := v_seen || c.job_id;
    end if;
    v_c0 := clock_timestamp(); v_claim_rows := 0;
    foreach v_kind in array security.d74_proof_kinds_v1(c.field) loop
      -- CF-247 PR N: only the claim's pages the database proves for this kind
      v_kpages := array(select kp.evidence_id from security.d74_proof_kind_pages_v1(c.provider_id, c.job_id, v_kind, c.reporting_year) kp where kp.evidence_id = any (c.evidence_ids));
      continue when cardinality(v_kpages) = 0;
      insert into pipeline.d74_proof_checkpoints(job_id, field, kind, reporting_year, evidence_id, evidence_sha256, inputs_key, proof_rows, proved_at)
      select c.job_id, c.field, v_kind, c.reporting_year, pg.evidence_id, pg.sha, c.inputs_key, coalesce(s.proof_rows, '[]'::jsonb), now()
        from security.d74_proof_pages_v1(c.job_id) pg
        left join security.d74_proof_scoped_rows_v1(c.provider_id, c.job_id, c.reporting_year, v_kind, v_kpages) s on s.evidence_id = pg.evidence_id
       where pg.evidence_id = any (v_kpages)
      on conflict (job_id, kind, reporting_year, evidence_id, evidence_sha256, inputs_key) do update set proof_rows = excluded.proof_rows, proved_at = excluded.proved_at;
      select coalesce(sum(jsonb_array_length(p.proof_rows)), 0) into v_rows from pipeline.d74_proof_checkpoints p
       where (p.job_id, p.kind, p.reporting_year, p.inputs_key) = (c.job_id, v_kind, c.reporting_year, c.inputs_key) and p.evidence_id = any (v_kpages);
      v_claim_rows := v_claim_rows + v_rows;
    end loop;
    v_ms := round(extract(epoch from clock_timestamp() - v_c0) * 1000)::int;
    update pipeline.d74_proof_claims set state = 'done', finished_at = now(), ms = v_ms, rows_proved = v_claim_rows where id = c.id;
    v_done := v_done + 1; v_pages := v_pages + cardinality(c.evidence_ids); v_last := v_ms;
    v_detail := v_detail || jsonb_build_array(jsonb_build_object('claim', c.id, 'job_id', c.job_id, 'field', c.field, 'pages', cardinality(c.evidence_ids),
                                                                 'rows', v_claim_rows, 'ms', v_ms, 'attempts', c.attempts));
  end loop;
  -- a run that ends normally marks every claim it left open as seen, so the claim step does not count it as cut off
  update pipeline.d74_proof_claims set seen_at = now() where state = 'claimed';
  v_total_ms := round(extract(epoch from clock_timestamp() - v_t0) * 1000)::int;
  if v_done > 0 then
    insert into pipeline.d74_proof_runs(kind, claims, pages_proved, resumed_from, ms, ms_per_100_pages, detail)
    values ('prove', v_done, v_pages, v_resumed, v_total_ms, round(v_total_ms * 100.0 / greatest(v_pages, 1), 1), jsonb_build_object('claims', v_detail, 'isolated', v_iso));
  end if;
  return jsonb_build_object('claims', v_done, 'pages_proved', v_pages, 'resumed_from', v_resumed, 'ms', v_total_ms, 'isolated', v_iso);
end $fn$;

create or replace function security.d74_english_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text, components jsonb)
language plpgsql security definer set search_path = '' as $fn$
declare cp uuid[];
begin
  if security.d74_proof_source_v1(p_provider, p_job, 'english', p_year) = 'candidates' then
    return query select * from security.d74_english_proofs_from_candidates_v1(p_provider, p_job, p_year);
    return;
  end if;
  -- CF-247 PR N: one proof per page: the container's rows for the pages it proved, the database proof (PR L's stored chunks) for the others
  cp := security.d74_container_pages_v1(p_provider, p_job, 'english', p_year);
  if cardinality(cp) > 0 then
    return query select v.* from security.d74_english_proofs_from_candidates_v1(p_provider, p_job, p_year) v where v.evidence_id = any (cp);
  end if;
  if security.d74_proof_ready_v1(p_provider, p_job, 'english', p_year) then
    return query select v.* from security.d74_proof_rows_english_v1(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));
  else
    return query select v.* from security.d74_english_proofs_v2(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));
  end if;
end $fn$;

create or replace function security.d74_fee_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
language plpgsql security definer set search_path = '' as $fn$
declare cp uuid[];
begin
  if security.d74_proof_source_v1(p_provider, p_job, 'fees', p_year) = 'candidates' then
    return query select * from security.d74_fee_proofs_from_candidates_v1(p_provider, p_job, p_year);
    return;
  end if;
  -- CF-247 PR N: one proof per page: the container's rows for the pages it proved, the database proof (PR L's stored chunks) for the others
  cp := security.d74_container_pages_v1(p_provider, p_job, 'fees', p_year);
  if cardinality(cp) > 0 then
    return query select v.* from security.d74_fee_proofs_from_candidates_v1(p_provider, p_job, p_year) v where v.evidence_id = any (cp);
  end if;
  if security.d74_proof_ready_v1(p_provider, p_job, 'fees', p_year) then
    return query select v.* from security.d74_proof_rows_fees_v1(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));
  else
    return query select v.* from security.d74_fee_proofs_v2(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));
  end if;
end $fn$;

create or replace function security.d74_intake_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
language plpgsql security definer set search_path = '' as $fn$
declare cp uuid[];
begin
  if security.d74_proof_source_v1(p_provider, p_job, 'intakes', p_year) = 'candidates' then
    return query select * from security.d74_intake_proofs_from_candidates_v1(p_provider, p_job, p_year);
    return;
  end if;
  -- CF-247 PR N: one proof per page: the container's rows for the pages it proved, the database proof (PR L's stored chunks) for the others
  cp := security.d74_container_pages_v1(p_provider, p_job, 'intakes', p_year);
  if cardinality(cp) > 0 then
    return query select v.* from security.d74_intake_proofs_from_candidates_v1(p_provider, p_job, p_year) v where v.evidence_id = any (cp);
  end if;
  if security.d74_proof_ready_v1(p_provider, p_job, 'intakes', p_year) then
    return query select v.* from security.d74_proof_rows_intakes_v1(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));
  else
    return query select v.* from security.d74_intake_proofs_v1(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));
  end if;
end $fn$;

-- 4. the stop rule
create or replace function security.d74_write_stop_v1(p_provider uuid, p_field text, p_year integer)
returns text language sql stable security definer set search_path = '' as $fn$
  with o as (
    select (select v.state from pipeline.pilot_write_outcomes v where v.receipt_event_id = d.receipt_id order by v.id desc limit 1) st
      from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id and d.receipt_id is not null
     where (b.reporting_year, b.field, b.provider_id) = (p_year, p_field, p_provider)
       and b.created_at >= now() - make_interval(hours => security.pipeline_num_v1('d74.write_stop_window_hours', 24)::integer))
  select case when security.d74_batch_must_stop_v1(count(*)::integer, (count(*) filter (where o.st = 'invalid'))::integer) then 'INVALID_SHARE_STOP' end from o
$fn$;
comment on function security.d74_write_stop_v1(uuid, text, integer) is 'CF-247 PR N: INVALID_SHARE_STOP when a university''s invalid share of a field''s receipts written in d74.write_stop_window_hours passes d74.intake_max_invalid_pct (security.d74_batch_must_stop_v1); else null. Consumer not showing never stops.';

-- 2. a job's batches back to back
create or replace function security.d74_job_batches_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_limit integer, p_cutoff timestamptz)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare r jsonb; n int := 0; ids jsonb := '[]'::jsonb; v_max int := greatest(1, security.pipeline_num_v1('d74.batches_per_job_per_tick', 20)::int);
begin
  if p_field not in ('fees', 'english', 'intakes') then raise exception 'INVALID_INPUT: field %', p_field using errcode = '22023'; end if;
  loop
    r := case p_field when 'fees' then security.d74_fee_batch_v1(p_provider, p_job, p_year, p_limit)
                      when 'english' then security.d74_english_batch_v1(p_provider, p_job, p_year, p_limit)
                      else security.d74_intake_batch_v1(p_provider, p_job, p_year, p_limit) end;
    if r ? 'batch' then n := n + 1; ids := ids || jsonb_build_array(r->>'batch'); end if;
    exit when not (r ? 'batch') or coalesce(r->>'state', '') not in ('done', 'awaiting_readback') or n >= v_max or clock_timestamp() >= p_cutoff;
  end loop;
  return r || jsonb_build_object('batches', n, 'batch_ids', ids);
end $fn$;
comment on function security.d74_job_batches_v1(uuid, uuid, text, integer, integer, timestamptz) is 'CF-247 PR N: writes one job''s batches of a field back to back (each D74''s own batch, receipts and dispositions) until no rows are left, a batch is held or stopped, d74.batches_per_job_per_tick, or the tick''s time.';

-- 5. telemetry
create or replace function security.d74_write_run_record_v1(p_tick text, p_started timestamptz, p_admissions jsonb)
returns void language plpgsql security definer set search_path = '' as $fn$
declare
  v_ids uuid[]; v_rows int; v_ms int := round(extract(epoch from clock_timestamp() - p_started) * 1000)::int; v_lag numeric; v_share numeric; v_stops jsonb;
  v_year int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int;
  v_since timestamptz := now() - make_interval(hours => security.pipeline_num_v1('d74.write_stop_window_hours', 24)::int);
begin
  v_ids := array(select distinct x::uuid from jsonb_array_elements(coalesce(p_admissions, '[]'::jsonb)) a
                   cross join lateral jsonb_array_elements_text(case when jsonb_typeof(a->'batch_ids') = 'array' then a->'batch_ids' else '[]'::jsonb end) x
                  where pg_input_is_valid(x, 'uuid'));
  select coalesce(jsonb_agg(jsonb_build_object('provider_id', s.provider_id, 'field', s.field, 'reason', s.why)), '[]'::jsonb) into v_stops
    from (select b.provider_id, b.field, security.d74_write_stop_v1(b.provider_id, b.field, v_year) why
            from (select distinct b.provider_id, b.field from pipeline.d74_field_batches b where b.reporting_year = v_year and b.created_at >= v_since) b) s
   where s.why is not null;
  if cardinality(v_ids) = 0 and jsonb_array_length(v_stops) = 0 then return; end if;
  select count(*) into v_rows from pipeline.d74_row_dispositions d where d.batch_id = any (v_ids) and d.reason = 'ADMITTED';
  select round(100.0 * count(*) filter (where o.st = 'invalid') / nullif(count(*), 0), 2) into v_share
    from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id and d.receipt_id is not null
    left join lateral (select v.state st from pipeline.pilot_write_outcomes v where v.receipt_event_id = d.receipt_id order by v.id desc limit 1) o on true
   where b.reporting_year = v_year and b.created_at >= v_since;
  select extract(epoch from now() - min(b.created_at)) into v_lag
    from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id and d.receipt_id is not null
   where b.reporting_year = v_year and b.created_at >= v_since
     and not exists (select from pipeline.pilot_write_outcomes v where v.receipt_event_id = d.receipt_id);
  insert into pipeline.d74_write_runs(tick, started_at, ms, batches, rows_written, seconds_per_1000_rows, validator_lag_seconds, invalid_share_pct, stops, detail)
  values (p_tick, p_started, v_ms, cardinality(v_ids), v_rows, case when v_rows > 0 then round(v_ms / 1000.0 * 1000 / v_rows, 2) end, round(v_lag, 1), v_share, v_stops,
          jsonb_build_object('batch_ids', to_jsonb(v_ids)));
end $fn$;
comment on function security.d74_write_run_record_v1(text, timestamptz, jsonb) is 'CF-247 PR N: records one D74 tick''s writes in pipeline.d74_write_runs (only when it wrote or a university is stopped).';

revoke all on function security.d74_job_batches_v1(uuid, uuid, text, integer, integer, timestamptz) from public;
revoke all on function security.d74_write_run_record_v1(text, timestamptz, jsonb) from public;

-- 2 and 5: the guarded in-place edits
do $do$
declare
  v_def text; v_n int; ed jsonb; pr jsonb;
  edits jsonb := jsonb_build_array(
    jsonb_build_object('fn', 'security.d74_english_batch_v1(uuid,uuid,integer,integer)', 'md5', '902ca19a4f8ae8f7dad0144c62c57ad3', 'pairs', jsonb_build_array(
      jsonb_build_array($a$  if exists(select from pipeline.d74_field_batches b where b.provider_id=p_provider and b.field='english'
      and b.reporting_year=p_year and b.state='awaiting_readback') then
    return jsonb_build_object('state','held','reason','PRIOR_D57_BATCH_PENDING_OR_STOPPED');
  end if;$a$, $b$  -- CF-247 PR N: no prior-batch gate; a university's writes stop only by its invalid share (security.d74_write_stop_v1) or the row holds below
  if security.d74_write_stop_v1(p_provider,'english',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'english',p_year));
  end if;$b$),
      jsonb_build_array($a$  if security.d74_proof_source_v1(p_provider,p_job,'english',p_year) <> 'candidates' and not security.d74_proof_ready_v1(p_provider,p_job,'english',p_year) then$a$,
                        $b$  if not security.d74_proof_ready_v1(p_provider,p_job,'english',p_year) then  -- CF-247 PR N: the database pages of every kind (English tests on every page)$b$))),
    jsonb_build_object('fn', 'security.d74_fee_batch_v1(uuid,uuid,integer,integer)', 'md5', 'e0234df23c2b2fa453329c0784a71f1f', 'pairs', jsonb_build_array(
      jsonb_build_array($a$  if exists(select from pipeline.d74_field_batches b where b.provider_id=p_provider and b.field='fees'
    and b.reporting_year=p_year and b.state='awaiting_readback') then
    return jsonb_build_object('state','held','reason','PRIOR_D57_BATCH_PENDING_OR_STOPPED');
  end if;$a$, $b$  -- CF-247 PR N: no prior-batch gate; a university's writes stop only by its invalid share (security.d74_write_stop_v1) or the row holds below
  if security.d74_write_stop_v1(p_provider,'fees',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'fees',p_year));
  end if;$b$),
      jsonb_build_array($a$  if security.d74_proof_source_v1(p_provider,p_job,'fees',p_year) <> 'candidates' and not security.d74_proof_ready_v1(p_provider,p_job,'fees',p_year) then$a$,
                        $b$  if not security.d74_proof_ready_v1(p_provider,p_job,'fees',p_year) then  -- CF-247 PR N: the database pages only (container pages are not proved again)$b$))),
    jsonb_build_object('fn', 'security.d74_intake_batch_v1(uuid,uuid,integer,integer)', 'md5', '268c77f71eff2c59029e1adc5bc3e44e', 'pairs', jsonb_build_array(
      jsonb_build_array($a$  if exists(select from pipeline.d74_field_batches b where b.provider_id=p_provider and b.field='intakes'
    and b.reporting_year=p_year and b.state='awaiting_readback') then
    return jsonb_build_object('state','held','reason','PRIOR_D57_BATCH_PENDING_OR_STOPPED');
  end if;$a$, $b$  -- CF-247 PR N: no prior-batch gate; a university's writes stop only by its invalid share (security.d74_write_stop_v1) or the row holds below
  if security.d74_write_stop_v1(p_provider,'intakes',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'intakes',p_year));
  end if;$b$),
      jsonb_build_array($a$  if security.d74_proof_source_v1(p_provider,p_job,'intakes',p_year) <> 'candidates' and not security.d74_proof_ready_v1(p_provider,p_job,'intakes',p_year) then$a$,
                        $b$  if not security.d74_proof_ready_v1(p_provider,p_job,'intakes',p_year) then  -- CF-247 PR N: the database pages only (container pages are not proved again)$b$))),
    jsonb_build_object('fn', 'security.d74_deadline_batch_v1(uuid,uuid,integer,integer)', 'md5', '7ac730c8d4f4d22f990d7e34f26a6d46', 'pairs', jsonb_build_array(
      jsonb_build_array($a$  if exists(select from pipeline.d74_field_batches b where b.provider_id=p_provider and b.field='deadline'
    and b.reporting_year=p_year and b.state='awaiting_readback') then
    return jsonb_build_object('state','held','reason','PRIOR_D57_BATCH_PENDING_OR_STOPPED');
  end if;$a$, $b$  -- CF-247 PR N: no prior-batch gate; a university's writes stop only by its invalid share (security.d74_write_stop_v1) or the row holds below
  if security.d74_write_stop_v1(p_provider,'deadline',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'deadline',p_year));
  end if;$b$))),
    jsonb_build_object('fn', 'security.d74_duration_batch_v1(uuid,uuid,integer,integer)', 'md5', 'c62a9ac572d102be552b9046ca45d23c', 'pairs', jsonb_build_array(
      jsonb_build_array($a$  if exists(select from pipeline.d74_field_batches b where b.provider_id=p_provider and b.field='duration'
    and b.reporting_year=p_year and b.state='awaiting_readback') then
    return jsonb_build_object('state','held','reason','PRIOR_D57_BATCH_PENDING_OR_STOPPED');
  end if;$a$, $b$  -- CF-247 PR N: no prior-batch gate; a university's writes stop only by its invalid share (security.d74_write_stop_v1) or the row holds below
  if security.d74_write_stop_v1(p_provider,'duration',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'duration',p_year));
  end if;$b$))),
    jsonb_build_object('fn', 'security.d74_field_candidates_v1(integer,integer)', 'md5', '4c98437539ec313d112bbe79787ca7c1', 'pairs', jsonb_build_array(
      jsonb_build_array($a$       where not exists (select from pipeline.d74_field_batches b where b.provider_id = p.id and b.field = f.fld
                           and b.reporting_year = p_year and b.state = 'awaiting_readback')) x$a$,
                        $b$       where security.d74_write_stop_v1(p.id, f.fld, p_year) is null) x  -- CF-247 PR N: a pending read-back gates nothing; only the stop rule$b$))),
    jsonb_build_object('fn', 'security.d74_intake_candidates_v1(integer,integer)', 'md5', '9f1db0472543dc7f29b86c0f52cc5d7c', 'pairs', jsonb_build_array(
      jsonb_build_array($a$       where not exists (select from pipeline.d74_field_batches b where b.provider_id = p.id and b.field = 'intakes'
                           and b.reporting_year = p_year and b.state = 'awaiting_readback')) u$a$,
                        $b$       where security.d74_write_stop_v1(p.id, 'intakes', p_year) is null) u  -- CF-247 PR N: a pending read-back gates nothing; only the stop rule$b$))),
    jsonb_build_object('fn', 'security.d74_extra_candidates_v1(integer,integer)', 'md5', '2356a3e4281325e0033cb44b76859623', 'pairs', jsonb_build_array(
      jsonb_build_array($a$       and not exists (select from pipeline.d74_field_batches b where b.provider_id = p.id and b.field = f.field
                         and b.reporting_year = p_year and b.state = 'awaiting_readback')$a$,
                        $b$       and security.d74_write_stop_v1(p.id, f.field, p_year) is null  -- CF-247 PR N: a pending read-back gates nothing; only the stop rule$b$))),
    jsonb_build_object('fn', 'security.d74_promote_tick_v1()', 'md5', '2b9077bfbcd8ce6d168008fe75869812', 'pairs', jsonb_build_array(
      jsonb_build_array($a$     where not exists (select from pipeline.d74_field_batches b where b.provider_id = x.provider_id and b.field = x.field and b.reporting_year = y and b.state = 'awaiting_readback')$a$,
                        $b$     where security.d74_write_stop_v1(x.provider_id, x.field, y) is null  -- CF-247 PR N: a pending read-back gates nothing; only the stop rule$b$))),
    jsonb_build_object('fn', 'security.d74_fields_tick_v1()', 'md5', '0c167e28488eb8cbc6c1ce905e084eea', 'pairs', jsonb_build_array(
      jsonb_build_array($a$    result:=case work.field when 'fees' then security.d74_fee_batch_v1(work.provider_id,work.job_id,reporting_year,batch_size)
      else security.d74_english_batch_v1(work.provider_id,work.job_id,reporting_year,batch_size) end;$a$,
                        $b$    result:=security.d74_job_batches_v1(work.provider_id,work.job_id,work.field,reporting_year,batch_size,cutoff);  -- CF-247 PR N: the job's batches back to back$b$),
      jsonb_build_array($a$  return jsonb_build_object('admissions',admissions,'checked',checked);$a$,
                        $b$  perform security.d74_write_run_record_v1('d74-verified-fees-english',started,admissions);  -- CF-247 PR N: telemetry
  return jsonb_build_object('admissions',admissions,'checked',checked);$b$))),
    jsonb_build_object('fn', 'security.d74_intakes_tick_v1()', 'md5', '8c2597f23478326da5e1a98b9a1aa5c0', 'pairs', jsonb_build_array(
      jsonb_build_array($a$    result:=security.d74_intake_batch_v1(candidate.provider_id,candidate.job_id,reporting_year,
      security.pipeline_num_v1('d74.intake_rows_per_batch',40)::integer);$a$,
                        $b$    result:=security.d74_job_batches_v1(candidate.provider_id,candidate.job_id,'intakes',reporting_year,
      security.pipeline_num_v1('d74.intake_rows_per_batch',40)::integer,cutoff);  -- CF-247 PR N: the job's batches back to back$b$),
      jsonb_build_array($a$  return jsonb_build_object('admissions',admissions,'checked',checked);$a$,
                        $b$  perform security.d74_write_run_record_v1('d74-verified-intakes',started,admissions);  -- CF-247 PR N: telemetry
  return jsonb_build_object('admissions',admissions,'checked',checked);$b$)))
  );
begin
  for ed in select * from jsonb_array_elements(edits) loop
    if (select md5(prosrc) from pg_proc where oid = (ed->>'fn')::regprocedure) <> ed->>'md5' then
      raise exception 'PR N: % is not the expected live body', ed->>'fn';
    end if;
    v_def := pg_get_functiondef((ed->>'fn')::regprocedure);
    for pr in select * from jsonb_array_elements(ed->'pairs') loop
      v_n := (length(v_def) - length(replace(v_def, pr->>0, ''))) / length(pr->>0);
      if v_n <> 1 then raise exception 'PR N: an edit of % is found % times, not once', ed->>'fn', v_n; end if;
      v_def := replace(v_def, pr->>0, pr->>1);
    end loop;
    execute v_def;
    if position('CF-247 PR N' in (select prosrc from pg_proc where oid = (ed->>'fn')::regprocedure)) = 0 then
      raise exception 'PR N: % did not take the edit', ed->>'fn';
    end if;
  end loop;
  if exists (select from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security'
               and p.proname in ('d74_english_batch_v1', 'd74_fee_batch_v1', 'd74_intake_batch_v1', 'd74_deadline_batch_v1', 'd74_duration_batch_v1')
               and p.prosrc like '%PRIOR\_D57\_BATCH\_PENDING%') then
    raise exception 'PR N: a D74 function still holds the prior-batch gate';
  end if;
end
$do$;
