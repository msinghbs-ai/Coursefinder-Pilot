-- CF-247 s1939 (Engine-StoredEvidenceProgress; Platform Admin 13 Dec 2026, relay S1-Build.md at admin ef2b2348: "Approve
-- Engine-StoredEvidenceProgress for preparation and rehearsal"; fair queue selection, deduplication, stale-work recovery and accurate progress
-- tracking). CANDIDATE: prepared and rehearsed only; not released by this change.
-- Replaces: the fixed-priority pair selection of security.gap_controller_tick_v1 (unseen first, then title words, entry countries and tier, so the
--           same top pairs were taken every run) and its "queued" record written before the submit said what it did with the page
-- Retires: nothing
--
-- What changes (generic engine; no university, course, URL, word list or value is written here):
--  1. FAIR SELECTION. security.gap_controller_tick_v2 takes three classes of pairs each run, interleaved by weight (settings
--     gap.share_unseen_pct and gap.share_retry_pct; the rest goes to the recheck sweep), so every non-empty class is served:
--       unseen   pairs the controller has never decided;
--       retry    pairs marked to be decided again;
--       recheck  pairs last checked more than gap.recheck_hours ago.
--     Inside unseen and retry the business priority is kept (title words, entry countries, tier) and providers take turns; a busy provider is
--     capped per pass (gap.provider_cap_per_pass); the provider served last is kept (pipeline.gap_controller_cursor) so the next run starts after
--     it. The recheck sweep walks the stable tuple (provider, course, attribute) strictly beyond the last tuple it accounted for, and wraps; no
--     OFFSET, row number or update time is used. A pair that appears behind the cursor is unseen, so the next run reaches it. The cursor commits in
--     the same transaction as the outcomes, so a lost run is replayed from the last committed tuple.
--  2. ONE READ PER PAGE CONTRACT. A queue_read decision is keyed by its read contract: provider, stored page, its bytes (sha256), route, reporting
--     year, the effective mapping the submit will use (sha256) and the intended reader build. Pairs on the same contract share one read and
--     the read budget (gap.reads_per_run) is charged once per contract, before the submit. Every pair is kept as a target of its contract
--     (pipeline.gap_read_targets).
--  3. ACCURATE PROGRESS. A pair is recorded "queued" only when the submit attached its page to a reader job (or the page was already waiting in a
--     job in flight). The submit's answer is resolved per page into a receipt (pipeline.gap_read_receipts): attached, already_queued, reused
--     (an identical earlier read), skipped_filled (the page owner passed the configured skip test only), or not_attached.
--  4. SETTLEMENT AND STALE-WORK RECOVERY. security.gap_read_settle_v1 (run at the start of each tick, bounded by gap.settle_per_run) reads each
--     open receipt's OWN job: a successful result on the same bytes is done (its pairs are decided again at once); a failed item, a failed or
--     refused job, a lost dispatch or a job waiting past gap.read_wait_hours is a failure: backed off (gap.read_backoff_minutes, doubled per
--     attempt) and tried again at most gap.read_max_attempts times, then parked with its reason (decided again only when the contract changes). A
--     result of any other job is never counted (a stale callback). A receipt whose mapping, intended build or bytes moved while it was in flight
--     is superseded and its pairs are decided again; a late result for it is not counted. Each receipt is settled in its own block, so one fault
--     does not stop the others. Nothing is reset in bulk.
-- Unchanged: every decision and action (security.gap_decide_v1 is not touched), the advisory lock, the time budget, the existing submit and
-- reader services, admission and proof (no d74_ function: the D74 build key does not move), the maintenance gate, manual locks and spend
-- settings. No new job: security.gap_controller_tick_v1 (called by the existing rollup target) now calls tick_v2 with its settings.
-- Nothing dropped or deleted. No consumer API object.

do $$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.gap_controller_tick_v1()'::regprocedure) <> 'a8772364d9054bd19e37b384ac47cb08' then
    raise exception 's1939: security.gap_controller_tick_v1 is not the version this change was written against'; end if;
end $$;

-- 1. Receipts, targets and the cursor -------------------------------------------------------------------------------------------------------

create table if not exists pipeline.gap_read_receipts (
  contract_key text primary key,
  provider_id uuid not null,
  evidence_id uuid not null,
  evidence_sha256 text,
  route text not null default 'fields_v1',
  reporting_year integer not null,
  mapping_sha256 text,
  reader_build text,
  state text not null check (state in ('attached', 'already_queued', 'reused', 'skipped_filled', 'not_attached', 'done',
                                       'failed_backoff', 'due', 'parked', 'superseded')),
  token bigint not null default 1,
  job_id uuid,
  attempts integer not null default 0,
  next_eligible_at timestamptz,
  reason text,
  detail jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  settled_at timestamptz,
  -- updated_at remains the attempt clock while attached. Polls only advance last_checked_at.
  last_checked_at timestamptz not null default clock_timestamp()
);
create index if not exists gap_read_receipts_open_idx on pipeline.gap_read_receipts (last_checked_at, contract_key)
  where state in ('attached', 'already_queued', 'failed_backoff', 'not_attached');
create index if not exists gap_read_receipts_evidence_idx on pipeline.gap_read_receipts (evidence_id);
comment on table pipeline.gap_read_receipts is 'CF-247 s1939: one row per gap-controller read contract (provider, stored page, its bytes, route, reporting year, effective mapping sha256, intended reader build): what the submit did with the page and what its own reader job returned. Written by security.gap_controller_tick_v2 and security.gap_read_settle_v1 only.';

create table if not exists pipeline.gap_read_targets (
  contract_key text not null,
  course_id uuid not null,
  attribute text not null,
  reporting_year integer not null,
  outcome text not null default 'pending' check (outcome in ('pending', 'read', 'skipped_unresolved', 'parked', 'superseded')),
  updated_at timestamptz not null default now(),
  primary key (contract_key, course_id, attribute, reporting_year)
);
create index if not exists gap_read_targets_pair_idx on pipeline.gap_read_targets (course_id, attribute, reporting_year);
comment on table pipeline.gap_read_targets is 'CF-247 s1939: every course and attribute a gap-controller read contract serves, each accounted for individually (pending, read, skipped_unresolved, parked, superseded). Written by security.gap_controller_tick_v2 and security.gap_read_settle_v1 only.';

create table if not exists pipeline.gap_controller_cursor (
  name text primary key check (name in ('recheck', 'rotation')),
  provider_id uuid,
  course_id uuid,
  attribute text,
  passes integer not null default 0,
  updated_at timestamptz not null default now()
);
comment on table pipeline.gap_controller_cursor is 'CF-247 s1939: the gap controller''s durable position: recheck = the last (provider, course, attribute) tuple the recheck sweep accounted for; rotation = the provider served last in the unseen and retry classes. Committed with the run''s outcomes.';

alter table pipeline.gap_controller_runs add column if not exists progress jsonb;
comment on column pipeline.gap_controller_runs.progress is 'CF-247 s1939: pairs taken per class, read contracts planned and charged, targets, receipts by state, settlement counts and the cursor after the run.';

-- 2. Settings (G2) --------------------------------------------------------------------------------------------------------------------------

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
  ('pipeline', 'gap.share_unseen_pct', 'Gap controller: share of a run for pairs never decided',
   'Weight of the unseen class in each run. Classes are interleaved by weight, so every class with work is served; an empty class gives its share to the others.',
   'number', to_jsonb(50), 0, 90, 'percent', 'Gap controller', 'security.gap_controller_tick_v2', 3982,
   'CF-247 s1939 (Engine-StoredEvidenceProgress: fair queue selection)'),
  ('pipeline', 'gap.share_retry_pct', 'Gap controller: share of a run for pairs marked to be decided again',
   'Weight of the retry class in each run. The recheck sweep takes what unseen and retry leave (at least 1 percent).',
   'number', to_jsonb(20), 0, 90, 'percent', 'Gap controller', 'security.gap_controller_tick_v2', 3983,
   'CF-247 s1939 (Engine-StoredEvidenceProgress: fair queue selection)'),
  ('pipeline', 'gap.provider_cap_per_pass', 'Gap controller: most pairs of one university in the unseen or retry class a run',
   'A busy university cannot take a whole run: in the unseen and retry classes at most this many of its pairs are taken in one run; the rest wait for the next.',
   'number', to_jsonb(300), 10, 1500, 'pairs', 'Gap controller', 'security.gap_controller_tick_v2', 3984,
   'CF-247 s1939 (Engine-StoredEvidenceProgress: fair queue selection)'),
  ('pipeline', 'gap.settle_per_run', 'Gap controller: read receipts settled a run',
   'At the start of each run the controller checks at most this many open read receipts against their own reader jobs.',
   'number', to_jsonb(500), 10, 5000, 'receipts', 'Gap controller', 'security.gap_read_settle_v1', 3985,
   'CF-247 s1939 (Engine-StoredEvidenceProgress: stale-work recovery)'),
  ('pipeline', 'gap.read_max_attempts', 'Gap controller: attempts for one read contract',
   'A read that failed this many times is parked with its reason and is not submitted again until its contract changes (new page bytes, mapping or reader build).',
   'number', to_jsonb(3), 1, 10, 'attempts', 'Gap controller', 'security.gap_read_settle_v1', 3986,
   'CF-247 s1939 (Engine-StoredEvidenceProgress: stale-work recovery)'),
  ('pipeline', 'gap.read_backoff_minutes', 'Gap controller: wait before a failed read is tried again',
   'The first wait after a failed read; it doubles with each further attempt.',
   'number', to_jsonb(60), 5, 1440, 'minutes', 'Gap controller', 'security.gap_read_settle_v1', 3987,
   'CF-247 s1939 (Engine-StoredEvidenceProgress: stale-work recovery)'),
  ('pipeline', 'gap.read_wait_hours', 'Gap controller: longest wait for a read job',
   'A read job that has not returned its result after this many hours is treated as a failed attempt.',
   'number', to_jsonb(6), 1, 72, 'hours', 'Gap controller', 'security.gap_read_settle_v1', 3988,
   'CF-247 s1939 (Engine-StoredEvidenceProgress: stale-work recovery)')
on conflict (toolset_key, key) do nothing;

-- 3. Contract helpers -----------------------------------------------------------------------------------------------------------------------

-- the mapping the submit will use for this provider when none is given (svc_ondemand_submit_v1: qualified or active first, then the newest)
create or replace function security.gap_read_mapping_sha_v1(p_provider uuid)
returns text language sql stable security definer set search_path to '' as $$
  select encode(sha256(convert_to(m.mapping::text, 'UTF8')), 'hex')
    from pipeline.uni_adapter_mapping_versions m
   where m.provider_id = p_provider
   order by (m.state in ('qualified', 'active')) desc, m.version desc
   limit 1
$$;
comment on function security.gap_read_mapping_sha_v1(uuid) is 'CF-247 s1939: sha256 of the mapping svc_ondemand_submit_v1 uses for the provider when none is given (qualified or active first, then the newest version).';

-- the build the submit compares earlier reads with (svc_ondemand_submit_v1: the newest real reader job of the route)
create or replace function security.gap_read_intended_build_v1(p_route text)
returns text language sql stable security definer set search_path to '' as $$
  select j.reader_build from pipeline.reader_jobs j
   where j.route = p_route and j.slot <> '-' and nullif(j.reader_build, 'unknown') is not null and j.items_done > j.items_reused
   order by j.created_at desc limit 1
$$;
comment on function security.gap_read_intended_build_v1(text) is 'CF-247 s1939: the reader build svc_ondemand_submit_v1 compares earlier reads with (the newest real reader job of the route).';

create or replace function security.gap_read_contract_v1(p_provider uuid, p_evidence uuid, p_sha text, p_route text, p_year integer,
                                                         p_mapping_sha text, p_build text)
returns text language sql immutable set search_path to '' as $$
  select md5(jsonb_build_array(p_provider, p_evidence, p_sha, p_route, p_year, p_mapping_sha, p_build)::text)
$$;
comment on function security.gap_read_contract_v1(uuid, uuid, text, text, integer, text, text) is 'CF-247 s1939: the key of one read contract (provider, stored page, its bytes, route, reporting year, effective mapping sha256, intended reader build).';

-- 4. Settlement. A submission without a job and a failed job use the same capped transition.
-- The receipt is already locked by settlement or the submit upsert. Only its current pairs may change.
create or replace function security.gap_read_failure_v1(p_key text, p_failure text, p_reason text, p_max integer, p_minutes numeric)
returns text language plpgsql security definer set search_path to '' as $failure$
declare v_state text; v_until timestamptz;
begin
  if p_failure is null or p_failure not in ('failed_backoff', 'not_attached') or p_max is null or p_minutes is null or p_max < 1 or p_minutes <= 0 then
    raise exception 'Invalid gap controller failure transition';
  end if;
  update pipeline.gap_read_receipts as r
     set attempts = r.attempts + 1, reason = p_reason, updated_at = now(), last_checked_at = clock_timestamp(),
         state = case when r.attempts + 1 >= p_max then 'parked' else p_failure end,
         settled_at = case when r.attempts + 1 >= p_max then now() end,
         next_eligible_at = case when r.attempts + 1 < p_max then
            now() + make_interval(secs => (p_minutes * 60 * power(2, r.attempts))::integer) end
   where r.contract_key = p_key
   returning r.state, r.next_eligible_at into strict v_state, v_until;
  update pipeline.gap_controller_state g
     set fingerprint = case when v_state = 'parked' then 'parked' else 'backoff' end,
         executed = jsonb_build_object('receipt', p_key, 'receipt_state', v_state, 'reason', p_reason, 'until', v_until)
    from pipeline.gap_read_targets t
   where t.contract_key = p_key and t.outcome = 'pending' and g.executed->>'receipt' = p_key
     and (g.course_id, g.attribute, g.reporting_year) = (t.course_id, t.attribute, t.reporting_year);
  if v_state = 'parked' then
    update pipeline.gap_read_targets set outcome = 'parked', updated_at = now()
     where contract_key = p_key and outcome = 'pending';
  end if;
  return v_state;
end $failure$;
revoke all on function security.gap_read_failure_v1(text,text,text,integer,numeric) from public, anon, authenticated;

create or replace function security.gap_read_settle_v1(p_limit integer default null)
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare
  v_limit integer := coalesce(p_limit, security.pipeline_num_v1('gap.settle_per_run', 500)::integer);
  v_max integer := security.pipeline_num_v1('gap.read_max_attempts', 3)::integer;
  v_backoff numeric := security.pipeline_num_v1('gap.read_backoff_minutes', 60);
  v_wait numeric := security.pipeline_num_v1('gap.read_wait_hours', 6);
  v_build text := security.gap_read_intended_build_v1('fields_v1');
  v_maps jsonb := '{}'::jsonb;
  v_n jsonb := jsonb_build_object('checked', 0, 'done', 0, 'waiting', 0, 'backoff', 0, 'parked', 0, 'superseded', 0, 'due', 0, 'errors', 0);
  v_errors jsonb := '[]'::jsonb;
  rc record; i record; j record; q record; v_fail text; v_sha text; v_map text; v_moved text;
begin
  for rc in
    select r.* from pipeline.gap_read_receipts r
     where r.state in ('attached', 'already_queued')
        or (r.state in ('failed_backoff', 'not_attached') and r.next_eligible_at <= now())
     order by r.last_checked_at, r.contract_key
     limit v_limit
     for update skip locked
  loop
    v_n := jsonb_set(v_n, '{checked}', to_jsonb((v_n->>'checked')::int + 1));
    -- Advance outside the exception block, including for waiting and malformed receipts.
    update pipeline.gap_read_receipts set last_checked_at = clock_timestamp() where contract_key = rc.contract_key;
    begin
      -- a failed read whose wait is over: its pairs are decided again (a new attempt of the same contract, or a new contract)
      if rc.state in ('failed_backoff', 'not_attached') then
        update pipeline.gap_read_receipts set state = 'due', updated_at = now() where contract_key = rc.contract_key;
        update pipeline.gap_controller_state g set fingerprint = 'retry'
          from pipeline.gap_read_targets t
         where t.contract_key = rc.contract_key and t.outcome = 'pending' and g.executed->>'receipt' = rc.contract_key
           and (g.course_id, g.attribute, g.reporting_year) = (t.course_id, t.attribute, t.reporting_year) and g.fingerprint = 'backoff';
        v_n := jsonb_set(v_n, '{due}', to_jsonb((v_n->>'due')::int + 1));
        continue;
      end if;
      -- the contract's inputs moved while it was in flight: superseded; a late result for it is not counted
      if not v_maps ? rc.provider_id::text then
        v_maps := v_maps || jsonb_build_object(rc.provider_id::text, coalesce(security.gap_read_mapping_sha_v1(rc.provider_id), ''));
      end if;
      v_map := nullif(v_maps->>(rc.provider_id::text), '');
      select e.content_hash into v_sha from pipeline.evidence_artifacts e where e.id = rc.evidence_id;
      v_moved := case when v_sha is distinct from rc.evidence_sha256 then 'bytes'
                      when v_map is distinct from rc.mapping_sha256 then 'mapping'
                      when v_build is distinct from rc.reader_build then 'build' end;
      if v_moved is not null then
        update pipeline.gap_read_receipts set state = 'superseded', reason = 'INPUT_CHANGED_IN_FLIGHT:' || v_moved, updated_at = now(), settled_at = now(),
               detail = detail || jsonb_build_object('superseded_job', rc.job_id, 'token', rc.token)
         where contract_key = rc.contract_key;
        update pipeline.gap_read_targets set outcome = 'superseded', updated_at = now() where contract_key = rc.contract_key and outcome = 'pending';
        update pipeline.gap_controller_state g set fingerprint = 'retry'
          from pipeline.gap_read_targets t
         where t.contract_key = rc.contract_key and g.executed->>'receipt' = rc.contract_key and (g.course_id, g.attribute, g.reporting_year) = (t.course_id, t.attribute, t.reporting_year);
        v_n := jsonb_set(v_n, '{superseded}', to_jsonb((v_n->>'superseded')::int + 1));
        continue;
      end if;
      -- the receipt's OWN job only (a result from any other job is a stale callback and is never counted here)
      v_fail := null;
      select it.* into i from pipeline.reader_job_items it where it.job_id = rc.job_id and it.evidence_id = rc.evidence_id;
      if i.job_id is not null then
        if i.status = 'ok' and i.receipt = 'result' and exists (
             select 1 from pipeline.reader_job_results r
              where r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version
                and r.status = 'ok' and r.evidence_sha256 is not distinct from rc.evidence_sha256) then
          update pipeline.gap_read_receipts set state = 'done', reason = null, updated_at = now(), settled_at = now(),
                 detail = detail || jsonb_build_object('result_reader_version', i.result_reader_version, 'item_outcome', i.outcome)
           where contract_key = rc.contract_key;
          update pipeline.gap_read_targets set outcome = 'read', updated_at = now() where contract_key = rc.contract_key and outcome = 'pending';
          update pipeline.gap_controller_state g set fingerprint = 'retry'
            from pipeline.gap_read_targets t
           where t.contract_key = rc.contract_key and t.outcome = 'read' and g.executed->>'receipt' = rc.contract_key
             and (g.course_id, g.attribute, g.reporting_year) = (t.course_id, t.attribute, t.reporting_year);
          v_n := jsonb_set(v_n, '{done}', to_jsonb((v_n->>'done')::int + 1));
          continue;
        elsif i.status = 'ok' then
          select jb.state into j from pipeline.reader_jobs jb where jb.id = rc.job_id;
          if j.state in ('done', 'failed', 'refused') then v_fail := 'RESULT_NOT_PROVEN'; end if;  -- the job ended without a result on these bytes
        else
          v_fail := 'READ_FAILED:' || coalesce(nullif(i.refused, ''), i.receipt, i.status);
        end if;
      else
        select jb.state, jb.created_at into j from pipeline.reader_jobs jb where jb.id = rc.job_id;
        select dq.state into q from pipeline.reader_dispatch_queue dq where dq.job_id = rc.job_id;
        v_fail := case
          when j.state in ('failed', 'refused') then 'JOB_' || upper(j.state)
          when j.state = 'done' then 'ITEM_MISSING'
          when j.state is null and q.state is null then 'DISPATCH_LOST'
          when j.state is null and q.state in ('failed', 'refused') then 'DISPATCH_' || upper(q.state)

        end;
      end if;
      if v_fail is null and rc.updated_at < now() - make_interval(secs => (v_wait * 3600)::integer) then
        v_fail := 'JOB_STALE';
      end if;
      if v_fail is null then
        v_n := jsonb_set(v_n, '{waiting}', to_jsonb((v_n->>'waiting')::int + 1));
        continue;
      end if;
      if security.gap_read_failure_v1(rc.contract_key, 'failed_backoff', v_fail, v_max, v_backoff) = 'parked' then
        v_n := jsonb_set(v_n, '{parked}', to_jsonb((v_n->>'parked')::int + 1));
      else
        v_n := jsonb_set(v_n, '{backoff}', to_jsonb((v_n->>'backoff')::int + 1));
      end if;
    exception when others then
      v_n := jsonb_set(v_n, '{errors}', to_jsonb((v_n->>'errors')::int + 1));
      if jsonb_array_length(v_errors) < 10 then
        v_errors := v_errors || jsonb_build_array(jsonb_build_object('contract_key', rc.contract_key, 'error', left(sqlerrm, 200)));
      end if;
    end;
  end loop;
  return v_n || jsonb_build_object('error_samples', v_errors, 'intended_build', v_build);
end $function$;
comment on function security.gap_read_settle_v1(integer) is 'CF-247 s1939: settles open gap-controller read receipts against their own reader job only (done, waiting, backed off, parked, superseded when inputs moved in flight); one block per receipt.';

-- 5. The tick ---------------------------------------------------------------------------------------------------------------------------

create or replace function security.gap_controller_tick_v2(p_pairs integer default null, p_seconds numeric default null, p_provider_cap integer default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  v_year integer := security.d74_reporting_year_v1();
  v_t0 timestamptz := clock_timestamp();
  v_cutoff timestamptz := clock_timestamp() + make_interval(secs => coalesce(p_seconds, security.pipeline_num_v1('gap.run_seconds', 45)));
  v_limit integer := coalesce(p_pairs, security.pipeline_num_v1('gap.pairs_per_run', 1500)::integer);
  v_cap integer := coalesce(p_provider_cap, security.pipeline_num_v1('gap.provider_cap_per_pass', 300)::integer);
  v_w_unseen numeric := greatest(security.pipeline_num_v1('gap.share_unseen_pct', 50), 1);
  v_w_retry numeric := greatest(security.pipeline_num_v1('gap.share_retry_pct', 20), 1);
  v_w_recheck numeric;
  v_recheck interval := make_interval(hours => security.pipeline_num_v1('gap.recheck_hours', 24)::integer);  -- read once, not per row
  v_backoff numeric := security.pipeline_num_v1('gap.read_backoff_minutes', 60);
  v_max integer := security.pipeline_num_v1('gap.read_max_attempts', 3)::integer;
  v_slot text; v_reason text; v_target text;
  v_reads_left integer := security.pipeline_num_v1('gap.reads_per_run', 200)::integer;
  v_l4_left integer := security.pipeline_num_v1('gap.layer4_per_run', 40)::integer;
  v_words jsonb := coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'gap.priority_title_words'), '[]'::jsonb);
  v_countries jsonb := coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'gap.priority_entry_countries'), '[]'::jsonb);
  v_tiers text[] := array(select jsonb_array_elements_text(coalesce((select s.value from pipeline.platform_toolset_settings s
                       where s.toolset_key = 'pipeline' and s.key = 'gap.priority_tiers'), '[]'::jsonb)));
  v_build text := security.gap_read_intended_build_v1('fields_v1');
  v_lists jsonb := '{}'::jsonb; v_done_providers uuid[] := '{}'; v_cal_providers uuid[] := '{}';
  v_reads jsonb := '{}'::jsonb; v_keys jsonb := '{}'::jsonb; v_mapsha jsonb := '{}'::jsonb; v_subs jsonb := '[]'::jsonb; v_counts jsonb := '{}'::jsonb;
  v_classes jsonb := jsonb_build_object('unseen', 0, 'retry', 0, 'recheck', 0);
  v_receipts jsonb := '{}'::jsonb; v_settle jsonb; v_pairs_by_key jsonb := '{}'::jsonb; v_prov jsonb := '{}'::jsonb;
  v_contracts integer := 0; v_targets integer := 0; v_shared integer := 0; v_waiting integer := 0; v_already integer := 0; v_held_back integer := 0;
  v_considered integer := 0; v_skipped integer := 0; v_closed integer := 0; v_resolved integer := 0;
  v_cur_p uuid; v_cur_c uuid; v_cur_a text; v_rot uuid; v_last_p uuid; v_last_c uuid; v_last_a text; v_last_rot uuid;
  p record; d jsonb; s record; v_pl jsonb; v_flag record; v_exec jsonb; r record; v_res jsonb; v_ids uuid[];
  v_ev uuid; v_sha text; v_key text; v_rc record; v_job uuid; v_state text; v_rn jsonb; e uuid; v_sel_ms integer;
begin
  if not pg_try_advisory_xact_lock(hashtext('gap-controller-tick')) then return jsonb_build_object('busy', true); end if;
  v_w_recheck := greatest(100 - v_w_unseen - v_w_retry, 1);
  -- stale-work recovery first: each open read receipt against its own reader job
  v_settle := security.gap_read_settle_v1(null);
  select c.provider_id, c.course_id, c.attribute into v_cur_p, v_cur_c, v_cur_a from pipeline.gap_controller_cursor c where c.name = 'recheck';
  select c.provider_id into v_rot from pipeline.gap_controller_cursor c where c.name = 'rotation';
  for p in
    with pairs as (
      select cc.course_id, cc.provider_id, cc.tier, a.attribute
        from pipeline.course_completeness cc
        join catalogue.courses co on co.id = cc.course_id and co.lifecycle_status = 'active' and co.open_to_international
        cross join lateral unnest(cc.missing) a(attribute)
        join pipeline.closure_fields f on f.attribute = a.attribute and f.active
      union
      select cc.course_id, cc.provider_id, cc.tier, f.attribute
        from pipeline.course_completeness cc
        join catalogue.courses co on co.id = cc.course_id and co.lifecycle_status = 'active' and co.open_to_international
        join pipeline.closure_fields f on f.active and f.year_list and not (f.attribute = any (cc.missing))
       where not security.field_closure_admitted_v1(cc.course_id, f.field, v_year)
    ), cand as materialized (
      select x.course_id, x.provider_id, x.attribute, st.fingerprint, st.action prior_action,
             case when st.course_id is null then 1 when st.fingerprint = 'retry' then 2 else 3 end cls,
             exists (select from jsonb_array_elements_text(v_words) w
                      where co.canonical_title ~* ('\m' || regexp_replace(w, '([^[:alnum:] ])', '\\\1', 'g') || '\M')) w,
             (x.attribute = 'academic_entry' and exists (select from jsonb_array_elements_text(v_countries) cn
                where not exists (select from catalogue.course_entry_requirements ce join ref.countries rc on rc.id = ce.country_id
                                   where ce.course_id = x.course_id and ce.status = 'active' and rc.iso_alpha2 = upper(cn)))) cn,
             coalesce(array_position(v_tiers, x.tier), cardinality(v_tiers) + 1) tp
        from pairs x
        join catalogue.courses co on co.id = x.course_id
        left join pipeline.gap_controller_state st on (st.course_id, st.attribute, st.reporting_year) = (x.course_id, x.attribute, v_year)
       where st.course_id is null or st.fingerprint = 'retry' or st.checked_at < now() - v_recheck
    ), ranked as materialized (
      -- Cap applies separately to unseen and retry. The recheck cursor must never jump over a capped tuple.
      select c.*, row_number() over (partition by c.cls, c.provider_id order by c.w desc, c.cn desc, c.tp, c.course_id, c.attribute) prov_rank
        from cand c
    ), ordered as (
      select o.*, row_number() over (partition by o.cls order by
               case when o.cls = 3 then 0 when o.w then 0 else 1 end,
               case when o.cls = 3 then 0 when o.cn then 0 else 1 end,
               case when o.cls = 3 then 0 else o.tp end,
               case when o.cls = 3 then 0 else o.prov_rank end,
               case when o.cls = 3 then coalesce((o.provider_id, o.course_id, o.attribute) <= (v_cur_p, v_cur_c, v_cur_a), false)
                    else coalesce(o.provider_id <= v_rot, false) end,
               o.provider_id, o.course_id, o.attribute) class_rank
        from ranked o
       where o.cls = 3 or o.prov_rank <= v_cap
    )
    select o.course_id, o.provider_id, o.attribute, o.fingerprint, o.prior_action, o.cls
      from ordered o
     order by o.class_rank::numeric / case o.cls when 1 then v_w_unseen when 2 then v_w_retry else v_w_recheck end, o.cls
     limit v_limit
  loop
    v_sel_ms := coalesce(v_sel_ms, (extract(epoch from clock_timestamp() - v_t0) * 1000)::integer);  -- settle + selection time
    exit when clock_timestamp() >= v_cutoff;
    v_considered := v_considered + 1;
    v_classes := jsonb_set(v_classes, array[case p.cls when 1 then 'unseen' when 2 then 'retry' else 'recheck' end],
                           to_jsonb((v_classes->>(case p.cls when 1 then 'unseen' when 2 then 'retry' else 'recheck' end))::int + 1));
    if p.cls = 3 then v_last_p := p.provider_id; v_last_c := p.course_id; v_last_a := p.attribute;
    else
      v_last_rot := p.provider_id;
      v_prov := jsonb_set(v_prov, array[p.provider_id::text], to_jsonb(coalesce((v_prov->>(p.provider_id::text))::int, 0) + 1));
    end if;
    if not v_lists ? p.provider_id::text then
      v_lists := v_lists || jsonb_build_object(p.provider_id::text, security.gap_provider_lists_v1(p.provider_id, v_year));
    end if;
    v_pl := v_lists->(p.provider_id::text);
    d := security.gap_decide_v1(p.course_id, p.attribute, v_year, v_pl);
    continue when d is null;
    -- A previously full page can become eligible again without a content or mapping change.
    -- Check only the affected pair on its scheduled revisit.
    if p.fingerprint is not distinct from d->>'fingerprint' and not exists (
      select 1 from pipeline.gap_controller_state prev
       where (prev.course_id, prev.attribute, prev.reporting_year) = (p.course_id, p.attribute, v_year)
         and prev.executed->>'receipt_state' = 'skipped_filled'
         and d->>'action' = 'queue_read' and nullif(d->>'page_evidence_id','') is not null
    ) then
      update pipeline.gap_controller_state set checked_at = now() where (course_id, attribute, reporting_year) = (p.course_id, p.attribute, v_year);
      v_skipped := v_skipped + 1;
      continue;
    end if;
    v_exec := null;
    -- the one action
    if d->>'action' = 'resolve' then
      update pipeline.course_field_absence a set resolved_at = now() where a.course_id = p.course_id and a.field = d->>'field' and a.resolved_at is null;
      v_resolved := v_resolved + 1;
    elsif d->>'action' = 'queue_read' then
      v_ev := nullif(d->>'page_evidence_id', '')::uuid;
      if v_ev is null then
        d := jsonb_set(d, '{fingerprint}', '"retry"');
      else
        -- s1939: the read contract (stored page, its bytes, route, year, effective mapping, intended build); one read and one charge per contract
        if not v_mapsha ? p.provider_id::text then
          v_mapsha := v_mapsha || jsonb_build_object(p.provider_id::text, coalesce(security.gap_read_mapping_sha_v1(p.provider_id), ''));
        end if;
        select ea.content_hash into v_sha from pipeline.evidence_artifacts ea where ea.id = v_ev;
        v_key := security.gap_read_contract_v1(p.provider_id, v_ev, v_sha, 'fields_v1', v_year, nullif(v_mapsha->>(p.provider_id::text), ''), v_build);
        select rr.state, rr.job_id, rr.next_eligible_at, rr.reason into v_rc from pipeline.gap_read_receipts rr where rr.contract_key = v_key;
        v_slot := p.provider_id::text || '/' || v_ev::text;
        -- A skip is not a completed read. Reopen it if the page needs work again.
        if v_rc.state = 'skipped_filled' and (security.read_needed_v1(v_ev, 'fields_v1')->>'decision') is distinct from 'already_filled_skip' then
          v_rc.state := 'due';
        end if;
        if v_rc.state in ('attached', 'already_queued') then
          v_exec := jsonb_build_object('queued', v_ev, 'receipt', v_key, 'job', v_rc.job_id, 'waiting_on_job', true);
          v_waiting := v_waiting + 1;
        elsif v_rc.state in ('done', 'reused', 'skipped_filled') then
          v_exec := jsonb_build_object('receipt', v_key, 'receipt_state', v_rc.state)
                    || case when v_rc.state = 'skipped_filled' then jsonb_build_object('page_skipped', v_ev, 'target_outcome', 'skipped_unresolved', 'reason', 'PAGE_SKIP_DOES_NOT_PROVE_TARGET')
                            else jsonb_build_object('already_read', v_key) end;
          v_already := v_already + 1;
        elsif v_rc.state = 'parked' then
          v_exec := jsonb_build_object('receipt', v_key, 'parked', v_key, 'reason', v_rc.reason);
          v_already := v_already + 1;
        elsif v_rc.state in ('failed_backoff', 'not_attached') then
          d := jsonb_set(d, '{fingerprint}', '"backoff"');
          v_exec := jsonb_build_object('receipt', v_key, 'backoff', v_key, 'until', v_rc.next_eligible_at, 'reason', v_rc.reason);
          v_held_back := v_held_back + 1;
        elsif v_keys ? v_slot then
          v_exec := jsonb_build_object('planned', v_ev, 'receipt', v_key, 'shared', true);  -- another pair of this run already planned the page
          v_shared := v_shared + 1;
        elsif v_reads_left > 0 then
          v_reads := jsonb_set(v_reads, array[p.provider_id::text], coalesce(v_reads->(p.provider_id::text), '[]'::jsonb) || jsonb_build_array(v_ev));
          v_keys := v_keys || jsonb_build_object(v_slot, jsonb_build_object('key', v_key, 'sha', v_sha));
          v_reads_left := v_reads_left - 1;
          v_contracts := v_contracts + 1;
          v_exec := jsonb_build_object('planned', v_ev, 'receipt', v_key);  -- "queued" only once the submit attached it
        else
          v_key := null;
          d := jsonb_set(d, '{fingerprint}', '"retry"');  -- no read left this run: decided again next run
        end if;
        if v_key is not null then
          v_target := case when v_rc.state in ('done', 'reused') then 'read'
                           when v_rc.state = 'skipped_filled' then 'skipped_unresolved'
                           when v_rc.state = 'parked' then 'parked' else 'pending' end;
          insert into pipeline.gap_read_targets(contract_key, course_id, attribute, reporting_year, outcome, updated_at)
          values (v_key, p.course_id, p.attribute, v_year, v_target, now())
          on conflict (contract_key, course_id, attribute, reporting_year) do update set outcome = excluded.outcome, updated_at = now()
           where pipeline.gap_read_targets.outcome is distinct from excluded.outcome;
          v_targets := v_targets + 1;
          if v_keys ? v_slot then  -- this run's own pairs of the contract (their record is completed after the submit)
            v_pairs_by_key := jsonb_set(v_pairs_by_key, array[v_key],
                                        coalesce(v_pairs_by_key->v_key, '[]'::jsonb) || jsonb_build_array(jsonb_build_array(p.course_id, p.attribute)));
          end if;
        end if;
      end if;
    elsif d->>'action' = 'recapture_declared_view' then
      -- v7.2 close item 2: re-capture through the declared international view; page text and fields reads follow the stored copy
      v_exec := security.declared_view_capture_v1(p.provider_id, p.course_id, d->>'link_url', v_year, 'gap-controller');
      if v_exec->>'skipped' = 'daily_cap' then d := jsonb_set(d, '{fingerprint}', '"capped"'); end if;  -- decided again at its next check
    elsif d->>'action' = 'calendar_decision' and not (p.provider_id = any (v_cal_providers)) and v_l4_left > 0 then
      v_cal_providers := v_cal_providers || p.provider_id;
      select x.state into v_flag from pipeline.enrichment_flags x
       where x.entity = 'provider' and x.entity_key = p.provider_id::text and x.field = 'intakes' and x.reason_code = 'calendar_decision_needed';
      if v_flag.state is distinct from 'raised' then
        v_exec := security.flag_raise_v1('provider', p.provider_id::text, p.provider_id, 'intakes', 'calendar_decision_needed',
          'Intakes for ' || v_year || ' are refused for their calendar (' || coalesce(d->'inputs'->>'d74', '') || '): an approved calendar decision for the year is needed.',
          'hard', 'gap-controller', 'auto', jsonb_build_object('by', 'gap-controller (PR-A A10)', 'reporting_year', v_year, 'reason', d->'inputs'->>'d74', 'course_id', p.course_id),
          md5(p.provider_id::text || '|' || v_year || '|' || coalesce(d->'inputs'->>'d74', '')), null);
        v_l4_left := v_l4_left - 1;
      end if;
    elsif d->>'action' = 'layer4' and v_l4_left > 0 then
      v_exec := security.flag_raise_v1('course', p.course_id::text, p.provider_id, d->>'field', 'd74_refused',
        coalesce(d->>'reason', 'D74 refusal') || ': a person decides.', 'hard', 'gap-controller', 'auto',
        jsonb_build_object('by', 'gap-controller (PR-A A10)', 'reporting_year', v_year, 'inputs', d->'inputs'), d->>'fingerprint', null);
      v_l4_left := v_l4_left - 1;
    end if;
    -- not offered: missing from both the checked year lists and the checked course finder; Layer 4 decides
    if (d->>'in_list')::boolean is false and (d->>'in_finder')::boolean is false and d->>'link_url' is not null and v_l4_left > 0 then
      select x.state, x.input_mark into v_flag from pipeline.enrichment_flags x
       where x.entity = 'course' and x.entity_key = p.course_id::text and x.field = 'official_url' and x.reason_code = 'not_offered';
      if not coalesce(v_flag.state = 'raised' or (v_flag.state is not null and v_flag.input_mark is not distinct from v_pl->>'fingerprint'), false) then
        perform security.flag_raise_v1('course', p.course_id::text, p.provider_id, 'official_url', 'not_offered',
          'Not in the university''s own ' || v_year || ' list (' || coalesce(v_pl->>'list_keys', '') || ') and not in its course finder (read '
            || to_char((v_pl->>'finder_read_at')::timestamptz at time zone 'Australia/Melbourne', 'DD Mon YYYY') || '). Raised for Layer 4: approval retires the course.',
          'hard', 'gap-controller', 'auto',
          jsonb_build_object('by', 'gap-controller (PR-A A10)', 'reporting_year', v_year, 'lists', v_pl->'lists', 'course_finder_read_at', v_pl->'finder_read_at',
                             'checked', d->>'link_url', 'finding', 'not in the year lists and not in the course finder'),
          v_pl->>'fingerprint', null);
        v_l4_left := v_l4_left - 1;
        v_exec := coalesce(v_exec, '{}'::jsonb) || jsonb_build_object('not_offered_raised', true);
      end if;
    end if;
    -- the recorded outcome: one absence row (a reader's verified verdict is never overwritten)
    if d->>'action' not in ('resolve', 'held', 'layer4') and d->>'class' is not null then
      insert into pipeline.course_field_absence as a (course_id, field, absence_class, evidence_id, content_hash, reader_version, confidence, reason,
                                                      next_eligible_at, reeval_trigger, item_id, classified_at, resolved_at, reporting_year)
      select p.course_id, d->>'field', d->>'class', nullif(d->>'evidence_id', '')::uuid,
             (select e2.content_hash from pipeline.evidence_artifacts e2 where e2.id = nullif(d->>'evidence_id', '')::uuid),
             'gap-controller-v1', null, left(coalesce(d->>'reason', ''), 300), null, k.reeval_trigger, null, now(), null, v_year
        from pipeline.field_absence_classes k where k.code = d->>'class'
      on conflict (course_id, field) do update
         set absence_class = excluded.absence_class, evidence_id = excluded.evidence_id, content_hash = excluded.content_hash,
             reader_version = excluded.reader_version, reason = excluded.reason, reeval_trigger = excluded.reeval_trigger, item_id = null,
             classified_at = now(), resolved_at = null, reporting_year = excluded.reporting_year
       where a.resolved_at is not null or a.reader_version = 'gap-controller-v1'
          or not coalesce((select k2.verified_negative from pipeline.field_absence_classes k2 where k2.code = a.absence_class), false);
      v_closed := v_closed + case when d->>'action' = 'closed' then 1 else 0 end;
    end if;
    insert into pipeline.gap_controller_state(course_id, attribute, reporting_year, provider_id, action, outcome_class, reason, fingerprint, inputs, executed,
                                              decided_at, checked_at, resolved_at)
    values (p.course_id, p.attribute, v_year, p.provider_id, d->>'action', d->>'class', d->>'reason', d->>'fingerprint', d->'inputs', v_exec, now(), now(),
            case when d->>'action' = 'resolve' then now() end)
    on conflict (course_id, attribute, reporting_year) do update
       set provider_id = excluded.provider_id, action = excluded.action, outcome_class = excluded.outcome_class, reason = excluded.reason,
           fingerprint = excluded.fingerprint, inputs = excluded.inputs, executed = excluded.executed, decided_at = now(), checked_at = now(),
           resolved_at = excluded.resolved_at;
    v_counts := jsonb_set(v_counts, array[d->>'action'], to_jsonb(coalesce((v_counts->>(d->>'action'))::integer, 0) + 1));

    -- online only on its own page (once per university a run): a Layer 4 proposal naming the governed correction, never set here
    if not (p.provider_id = any (v_done_providers)) then
      v_done_providers := v_done_providers || p.provider_id;
      for r in
        select c.id course_id, rr.evidence_id, rr.sha, rr.url, rr.delivery
          from catalogue.courses c
          join lateral (
            select r2.evidence_id, ea.content_hash sha, ea.source_url url, r2.output->'delivery' delivery
              from catalogue.course_links l
              join pipeline.evidence_artifacts ea on ea.id = l.evidence_id and ea.storage_path is not null
              join pipeline.reader_job_results r2 on r2.evidence_id = ea.id and r2.route = 'fields_v1' and r2.status = 'ok'
               and r2.evidence_sha256 is not distinct from ea.content_hash
             where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active'
             order by r2.recorded_at desc limit 1) rr on true
         where c.provider_id = p.provider_id and c.lifecycle_status = 'active' and c.open_to_international
           and jsonb_typeof(rr.delivery) = 'array' and jsonb_array_length(rr.delivery) = 1 and rr.delivery->>0 = 'online'
           and not exists (select from pipeline.enrichment_flags x where x.entity = 'course' and x.entity_key = c.id::text and x.field = 'international'
                             and x.reason_code = 'online_only_own_page' and (x.state = 'raised' or x.input_mark is not distinct from rr.sha))
         order by c.id
      loop
        exit when v_l4_left <= 0;
        perform security.flag_raise_v1('course', r.course_id::text, p.provider_id, 'international', 'online_only_own_page',
          'The course''s own page offers it online only. Proposed for the Platform Admin: record it not for international students through the governed correction.',
          'hard', 'gap-controller', 'auto',
          jsonb_build_object('by', 'gap-controller (PR-A A10)', 'evidence_id', r.evidence_id, 'sha256', r.sha, 'checked', r.url, 'delivery', r.delivery,
                             'proposed', jsonb_build_object('route', 'security.course_fact_correct_v1', 'kind', 'open_to_international', 'value', false,
                                                            'evidence_id', r.evidence_id, 'approved_ref', 'the Layer 4 decision on this item')),
          r.sha, null);
        v_l4_left := v_l4_left - 1;
        v_counts := jsonb_set(v_counts, '{online_only_proposed}', to_jsonb(coalesce((v_counts->>'online_only_proposed')::integer, 0) + 1));
      end loop;
    end if;
  end loop;

  -- one stored-copy read submission per university ($0: the stored copies, the university's qualified or active mapping); s1939: every page's
  -- answer is resolved into its receipt, and its pairs are "queued" only when a job holds it
  for s in select key provider_id, value ids from jsonb_each(v_reads) loop
    v_ids := array(select distinct x::uuid from jsonb_array_elements_text(s.ids) x);
    v_res := null;
    begin
      v_res := public.svc_ondemand_submit_v1(s.provider_id::uuid, 'fields_v1', v_ids, null, null, v_year,
                 format('PR-A A10 gap controller: %s stored own page(s) not read on the intended build and mapping for %s', cardinality(v_ids), v_year));
      v_subs := v_subs || jsonb_build_array(jsonb_build_object('provider_id', s.provider_id, 'items', cardinality(v_ids), 'jobs', v_res->'jobs',
                                                               'read', v_res->'read', 'reused', v_res->'reused', 'already_queued', v_res->'already_queued',
                                                               'already_filled_skip', v_res->'already_filled_skip'));
    exception when others then
      v_subs := v_subs || jsonb_build_array(jsonb_build_object('provider_id', s.provider_id, 'items', cardinality(v_ids), 'refused', left(sqlerrm, 300)));
    end;
    foreach e in array v_ids loop
      v_slot := s.provider_id || '/' || e::text;
      v_key := v_keys->v_slot->>'key';
      v_job := null; v_state := null; v_rn := null;
      if v_res is null then
        v_state := 'failed_backoff';
      else
        select m.job_id into v_job from pipeline.reader_job_manifests m
         where m.job_id in (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(v_res->'jobs', '[]'::jsonb)) x)
           and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', e)) limit 1;
        if v_job is not null then
          v_state := case when coalesce(v_res->'reuse_jobs', '[]'::jsonb) @> jsonb_build_array(v_job) then 'reused' else 'attached' end;
        else
          select m.job_id into v_job from pipeline.reader_job_manifests m
           where m.job_id in (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(v_res->'already_queued_jobs', '[]'::jsonb)) x)
             and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', e)) limit 1;
          if v_job is not null then v_state := 'already_queued';
          else
            v_rn := security.read_needed_v1(e, 'fields_v1');
            v_state := case when v_rn->>'decision' = 'already_filled_skip' then 'skipped_filled' else 'not_attached' end;
          end if;
        end if;
      end if;
      insert into pipeline.gap_read_receipts as g (contract_key, provider_id, evidence_id, evidence_sha256, route, reporting_year, mapping_sha256, reader_build,
                                                   state, token, job_id, attempts, next_eligible_at, reason, detail, settled_at)
      values (v_key, s.provider_id::uuid, e, v_keys->v_slot->>'sha', 'fields_v1', v_year, nullif(v_mapsha->>(s.provider_id), ''), v_build,
              v_state, 1, v_job, 0, null,
              case when v_state = 'failed_backoff' then 'SUBMIT_REFUSED' when v_state = 'not_attached' then 'NOT_ATTACHED:' || coalesce(v_rn->>'decision', '') end,
              jsonb_build_object('submitted_at', now()) || case when v_rn is not null then jsonb_build_object('read_needed', v_rn) else '{}'::jsonb end,
              case when v_state in ('reused', 'skipped_filled') then now() end)
      on conflict (contract_key) do update
         set state = excluded.state, token = g.token + 1, job_id = excluded.job_id,
              last_checked_at = clock_timestamp(), next_eligible_at = null,
             reason = excluded.reason, detail = g.detail || excluded.detail || jsonb_build_object('previous_job', g.job_id, 'previous_state', g.state),
             updated_at = now(), settled_at = excluded.settled_at
       returning g.reason into v_reason;
      if v_state in ('failed_backoff', 'not_attached') then
        v_state := security.gap_read_failure_v1(v_key, v_state, v_reason, v_max, v_backoff);
        v_receipts := jsonb_set(v_receipts, array[v_state], to_jsonb(coalesce((v_receipts->>v_state)::int, 0) + 1));
        continue;
      end if;
      v_receipts := jsonb_set(v_receipts, array[v_state], to_jsonb(coalesce((v_receipts->>v_state)::integer, 0) + 1));
      -- the pairs of this contract: queued only when a job holds the page; reused reads are decided again at once and skipped targets remain open until their next check; failures wait
      update pipeline.gap_read_targets t set outcome = case v_state when 'reused' then 'read' when 'skipped_filled' then 'skipped_unresolved' else t.outcome end,
             updated_at = now()
       where t.contract_key = v_key and t.outcome = 'pending';
      update pipeline.gap_controller_state g
         set executed = coalesce(g.executed, '{}'::jsonb) - 'planned' - 'shared'
                        || case when v_state in ('attached', 'already_queued') then jsonb_build_object('queued', e, 'job', v_job) else '{}'::jsonb end
                        || jsonb_build_object('receipt', v_key, 'receipt_state', v_state)
                        || case when v_state = 'skipped_filled'
                                then jsonb_build_object('page_skipped', e, 'target_outcome', 'skipped_unresolved', 'reason', 'PAGE_SKIP_DOES_NOT_PROVE_TARGET')
                                else '{}'::jsonb end,
              fingerprint = case when v_state = 'reused' then 'retry' else g.fingerprint end
        from jsonb_array_elements(coalesce(v_pairs_by_key->v_key, '[]'::jsonb)) x
       where g.executed->>'receipt' = v_key and g.course_id = (x->>0)::uuid and g.attribute = x->>1 and g.reporting_year = v_year;
    end loop;
  end loop;

  -- the cursor commits with the outcomes: a lost run is replayed from the last committed tuple
  if v_last_p is not null then
    insert into pipeline.gap_controller_cursor(name, provider_id, course_id, attribute, passes, updated_at) values ('recheck', v_last_p, v_last_c, v_last_a, 1, now())
    on conflict (name) do update set provider_id = excluded.provider_id, course_id = excluded.course_id, attribute = excluded.attribute,
       passes = pipeline.gap_controller_cursor.passes
                + case when (excluded.provider_id, excluded.course_id, excluded.attribute)
                            < (pipeline.gap_controller_cursor.provider_id, pipeline.gap_controller_cursor.course_id, pipeline.gap_controller_cursor.attribute) then 1 else 0 end,
       updated_at = now();
  end if;
  if v_last_rot is not null then
    insert into pipeline.gap_controller_cursor(name, provider_id, updated_at) values ('rotation', v_last_rot, now())
    on conflict (name) do update set provider_id = excluded.provider_id, updated_at = now();
  end if;

  insert into pipeline.gap_controller_runs(reporting_year, considered, skipped_unchanged, closed, resolved, actions, submissions, ms, progress)
  values (v_year, v_considered, v_skipped, v_closed, v_resolved, v_counts, v_subs, (extract(epoch from clock_timestamp() - v_t0) * 1000)::integer,
          jsonb_build_object('classes', v_classes, 'contracts_charged', v_contracts, 'targets', v_targets, 'shared_in_run', v_shared,
                             'providers_served', (select count(*) from jsonb_object_keys(v_prov)),
                             'max_pairs_one_provider', (select max(v::int) from jsonb_each_text(v_prov) z(k, v)), 'selection_ms', v_sel_ms,
                             'waiting_on_job', v_waiting, 'already_read_or_parked', v_already, 'backing_off', v_held_back,
                             'receipts', v_receipts, 'settle', v_settle, 'reads_left', v_reads_left, 'intended_build', v_build,
                             'cursor', jsonb_build_object('recheck', jsonb_build_array(v_last_p, v_last_c, v_last_a), 'rotation', v_last_rot)));
  return jsonb_build_object('reporting_year', v_year, 'considered', v_considered, 'skipped_unchanged', v_skipped, 'closed', v_closed,
                            'resolved', v_resolved, 'actions', v_counts, 'submissions', v_subs,
                            'progress', jsonb_build_object('classes', v_classes, 'contracts_charged', v_contracts, 'targets', v_targets,
                                                           'shared_in_run', v_shared, 'waiting_on_job', v_waiting, 'already_read_or_parked', v_already,
                                                           'backing_off', v_held_back, 'reads_left', v_reads_left,
                                                           'providers_served', (select count(*) from jsonb_object_keys(v_prov)),
                                                           'max_pairs_one_provider', (select max(v::int) from jsonb_each_text(v_prov) z(k, v)),
                                                           'selection_ms', v_sel_ms,
                                                           'receipts', v_receipts, 'settle', v_settle));
end $function$;
comment on function security.gap_controller_tick_v2(integer, numeric, integer) is 'CF-247 s1939: the gap controller run: settles open read receipts, takes unseen, retry and recheck pairs by weight with provider turns and a keyset recheck cursor, decides each pair (security.gap_decide_v1, unchanged), charges one read per read contract and records what the submit did with each page. Arguments bound one run (null = settings).';

-- the rollup target keeps calling v1: it runs v2 with its settings
create or replace function security.gap_controller_tick_v1()
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
begin
  return security.gap_controller_tick_v2(null, null, null);  -- CF-247 s1939: fair selection, read contracts and receipts
end $function$;

revoke all on function security.gap_controller_tick_v2(integer, numeric, integer) from public;
revoke all on function security.gap_read_settle_v1(integer) from public;
revoke all on function security.gap_read_mapping_sha_v1(uuid) from public;
revoke all on function security.gap_read_intended_build_v1(text) from public;
