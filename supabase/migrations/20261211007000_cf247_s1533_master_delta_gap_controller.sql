-- CF-247 s1533 (S1-Build; Platform Admin 2 Dec 2026 14:00 AEDT S1-Build consolidated execution prompt §2.2, "Both in one release";
-- design admin docs/platform/globaled-pim/MASTER-DELTA-GAP-CONTROLLER-DESIGN.md v1.1, Admin #1519, reservation s1533 / 20261211007000).
-- Master Delta & Gap Controller, first governed implementation: the additive internal contract the design names, live on deploy.
--   1. pipeline.entity_completeness (typed entity x domain x exact scope; masks with their subset rules; revision CAS) with its dirty, ready and
--      freshness due indexes (no now() in a partial-index predicate), and pipeline.mdg_field_bits (immutable bit ordinals per domain).
--   2. pipeline.country_lane_capability (certificate rows; a table insert grants nothing: every mode other than OFF needs its qualification and
--      approval references), pipeline.country_lane_runtime (token buckets), pipeline.controller_cohorts (finite bursts),
--      pipeline.work_resource_claims (one fenced owner per canonical resource; generations only increase).
--   3. pipeline.work_items gains the Controller columns (additive; legacy rows untouched; (lane, entity, work_kind) stays unique) and the due index.
--   4. Functions: scope key, completeness upsert and revision-checked settle, capability check (FOR SHARE), atomic token admission, fenced claim,
--      heartbeat and settle (STALE_CLAIM for a superseded holder), the bounded reaper slice, security.work_queue_v1 (bounded keyset envelope with an
--      HMAC cursor bound to country, lane, tier, schema generation and expiry), the entity mutex and the manual-lock check.
--   5. Every manual lock insert, update or delete takes the same entity mutex (trigger), so a Controller writer that holds it serialises with lock
--      changes (design section 8). No lock row is changed.
--   6. Intakes event capture: a change to catalogue.course_intakes marks that course's intakes ledger row dirty (bounded to the key); the ledger is
--      backfilled for active courses after capture is on (keyset-free single insert at this size; it never replaces a newer revision).
--   7. G2 settings for the reaper batch, queue page and examined caps, cursor life, token defaults, lease lengths and the worker soft stop
--      (reading.worker_soft_stop_ms, 55,000 ms, read by coverage-sweep fee_ai, provider_description and enrich_ai), and the measured rollup tick
--      chunking for IQ-00609 (rollup.tick_budget_seconds 60 -> 45, rollup.tick_finish_by_seconds 100 -> 75: ticks ran 85 to 100 s against the
--      120 s statement limit; one target overrunning its estimate cancelled the whole tick on 30 Nov, 1 Dec and 2 Dec).
-- No country capability is switched on (no scope is qualified yet; the design forbids auto-enable). No cron job, no vendor call, no plan write,
-- no consumer object (G3 75/48 checked). Locks and cron checked before and after. Nothing dropped or deleted.
-- Replaces: security.manual_lock_set (md5 8ff47a1c3cd09b0f02f3b2d61113ed54): same upsert, after the entity mutex.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the additive DDL

create temp table s1533_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows, (select count(*) from cron.job where active) cron_active,
       (select count(*) from pipeline.work_items) work_items;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if md5(pg_get_functiondef('security.manual_lock_set(text,uuid,text,text)'::regprocedure)) <> '8ff47a1c3cd09b0f02f3b2d61113ed54' then
    raise exception 'pre-check: security.manual_lock_set is not the definition read on 2 Dec 2026';
  end if;
  if to_regprocedure('security.work_queue_v1(uuid,text,smallint,jsonb,integer)') is not null or to_regclass('pipeline.entity_completeness') is not null then
    raise exception 'pre-check: a Controller object already exists';
  end if;
end $pre$;

-- 7. settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'mdg.reaper_batch', 'Controller: expired leases reaped in one slice', 'How many expired resource claims one reaper slice takes (SKIP LOCKED, generation advanced). The slice is called inside a 10 ms statement budget.', 'number', to_jsonb(16), 1, 256, 'claims', 2501, 'Master Delta & Gap Controller', 'security.mdg_reap_slice_v1', 'CF-247 s1533 (design section 7.2: qualification starts at 16)'),
  ('pipeline', 'mdg.queue_page_max', 'Controller: most items one queue page returns', 'The largest page security.work_queue_v1 returns.', 'number', to_jsonb(100), 1, 500, 'items', 2502, 'Master Delta & Gap Controller', 'security.work_queue_v1', 'CF-247 s1533 (design section 4.2)'),
  ('pipeline', 'mdg.queue_examine_max', 'Controller: most candidates one queue page examines', 'The examined-candidate limit R: a page stops after this many rows and returns its cursor, even when it found nothing executable.', 'number', to_jsonb(500), 10, 5000, 'rows', 2503, 'Master Delta & Gap Controller', 'security.work_queue_v1', 'CF-247 s1533 (design section 3.2)'),
  ('pipeline', 'mdg.cursor_ttl_seconds', 'Controller: queue cursor life', 'How long a queue cursor stays valid.', 'number', to_jsonb(900), 60, 86400, 'seconds', 2504, 'Master Delta & Gap Controller', 'security.work_queue_v1', 'CF-247 s1533 (design section 4.2)'),
  ('pipeline', 'mdg.token_capacity', 'Controller: queue tokens per country and lane (new buckets)', 'The capacity a new country and lane bucket starts with.', 'number', to_jsonb(15), 0, 1000, 'admissions', 2505, 'Master Delta & Gap Controller', 'security.mdg_token_admit_v1', 'CF-247 s1533 (design section 5.3 profile)'),
  ('pipeline', 'mdg.token_refill_per_minute', 'Controller: queue token refill per minute (new buckets)', 'The refill rate a new bucket starts with.', 'number', to_jsonb(15), 0, 1000, 'admissions a minute', 2506, 'Master Delta & Gap Controller', 'security.mdg_token_admit_v1', 'CF-247 s1533 (design section 5.3 profile)'),
  ('pipeline', 'mdg.queue_high_water', 'Controller: ready backlog limit per country and lane (new buckets)', 'Admission stops while this many Controller items of the country and lane are ready or queued.', 'number', to_jsonb(30), 0, 10000, 'items', 2507, 'Master Delta & Gap Controller', 'security.mdg_token_admit_v1', 'CF-247 s1533 (design section 5.3 profile)'),
  ('pipeline', 'mdg.lease_seconds', 'Controller: claim lease length', 'A claim lasts this long unless its holder heartbeats.', 'number', to_jsonb(120), 10, 3600, 'seconds', 2508, 'Master Delta & Gap Controller', 'security.mdg_resource_claim_v1', 'CF-247 s1533 (design section 13.1)'),
  ('pipeline', 'mdg.lease_max_lifetime_seconds', 'Controller: longest a claim may live with heartbeats', 'A heartbeat never extends a claim past this from its claim time.', 'number', to_jsonb(1800), 60, 86400, 'seconds', 2509, 'Master Delta & Gap Controller', 'security.mdg_resource_heartbeat_v1', 'CF-247 s1533 (design section 7.3)'),
  ('pipeline', 'reading.worker_soft_stop_ms', 'Workers: stop starting new items after', 'A fee, provider description or course description call starts no new item after this many milliseconds, so it settles well inside the 120 s limits.', 'number', to_jsonb(55000), 20000, 110000, 'ms', 2510, 'Master Delta & Gap Controller', 'coverage-sweep fee_ai, provider_description, enrich_ai (v1.0.84)', 'CF-247 s1533 (design section 7.3: 55,000 ms soft stop-claim target)')
on conflict do nothing;

update pipeline.platform_toolset_settings set value = to_jsonb(45), reason = 'CF-247 s1533 (IQ-00609): ticks ran 85 to 100 s against the 120 s statement limit; a target overrunning its estimate cancelled the whole tick on 30 Nov, 1 Dec and 2 Dec', updated_at = now()
 where toolset_key = 'pipeline' and key = 'rollup.tick_budget_seconds';
update pipeline.platform_toolset_settings set value = to_jsonb(75), reason = 'CF-247 s1533 (IQ-00609): a tick starts no target it cannot finish by 75 s, leaving 45 s before the 120 s statement limit for an estimate overrun', updated_at = now()
 where toolset_key = 'pipeline' and key = 'rollup.tick_finish_by_seconds';

-- 1. completeness ledger
create table if not exists pipeline.mdg_field_bits (
  domain text not null, field text not null, bit smallint not null check (bit between 0 and 62), introduced_generation integer not null default 1 check (introduced_generation > 0),
  retired_at timestamptz, created_at timestamptz not null default now(),
  primary key (domain, field), unique (domain, bit));
comment on table pipeline.mdg_field_bits is 'CF-247 s1533 Master Delta & Gap Controller: immutable bit ordinal of each field in a completeness domain; a retired bit is never reassigned.';
insert into pipeline.mdg_field_bits (domain, field, bit) values ('intakes', 'intake_label', 0), ('intakes', 'start_date', 1) on conflict do nothing;

create table if not exists pipeline.entity_completeness (
  entity_type text not null check (entity_type in ('course', 'provider', 'scholarship', 'source')),
  entity_id uuid not null,
  domain text not null check (length(domain) between 1 and 60),
  scope_key text not null check (scope_key ~ '^sc1:[0-9a-f]{64}$'),
  scope_version integer not null default 1 check (scope_version > 0),
  scope_payload jsonb not null,
  country_id uuid references ref.countries(id),
  mask_version integer not null default 1 check (mask_version > 0),
  target_mask bigint not null check (target_mask > 0),
  applicability_known_mask bigint not null default 0, applicable_mask bigint not null default 0,
  verified_mask bigint not null default 0, partial_mask bigint not null default 0, fresh_mask bigint not null default 0,
  absence_verified_mask bigint not null default 0, dirty_mask bigint not null default 0, ready_mask bigint not null default 0,
  locked_mask bigint not null default 0, l4_pending_mask bigint not null default 0,
  source_blocked_mask bigint not null default 0, changes_unavailable_mask bigint not null default 0,
  revision bigint not null default 1 check (revision > 0), input_generation bigint not null default 1, last_evaluated_revision bigint not null default 0,
  next_evaluate_at timestamptz, next_freshness_at timestamptz,
  last_event_ref text, provenance_ref text,
  updated_at timestamptz not null default now(),
  primary key (entity_type, entity_id, domain, scope_key),
  check (applicability_known_mask & ~target_mask = 0 and applicable_mask & ~applicability_known_mask = 0
         and verified_mask & ~target_mask = 0 and partial_mask & ~target_mask = 0 and fresh_mask & ~verified_mask = 0
         and absence_verified_mask & ~target_mask = 0 and dirty_mask & ~target_mask = 0 and ready_mask & ~target_mask = 0
         and locked_mask & ~target_mask = 0 and l4_pending_mask & ~target_mask = 0
         and source_blocked_mask & ~target_mask = 0 and changes_unavailable_mask & ~target_mask = 0),
  check (partial_mask & verified_mask = 0 and absence_verified_mask & verified_mask = 0 and absence_verified_mask & partial_mask = 0),
  check (ready_mask & (locked_mask | l4_pending_mask | source_blocked_mask | changes_unavailable_mask) = 0));
comment on table pipeline.entity_completeness is 'CF-247 s1533 Master Delta & Gap Controller: completeness ledger, one row per typed entity, semantic domain and exact scope; masks are selection hints, writers recheck locks, fences and capability.';
create index if not exists entity_completeness_dirty_due_idx on pipeline.entity_completeness (country_id, domain, next_evaluate_at, entity_type, entity_id, scope_key) where dirty_mask <> 0;
create index if not exists entity_completeness_ready_due_idx on pipeline.entity_completeness (country_id, domain, next_evaluate_at, entity_type, entity_id, scope_key) where ready_mask <> 0;
create index if not exists entity_completeness_freshness_due_idx on pipeline.entity_completeness (next_freshness_at, country_id, domain, entity_type, entity_id, scope_key) where next_freshness_at is not null;

-- 2. capability, runtime, cohorts, resource claims
create table if not exists pipeline.country_lane_capability (
  country_id uuid not null references ref.countries(id), semantic_lane text not null, adapter_key text not null, scope_key text not null,
  mode text not null default 'OFF' check (mode in ('OFF', 'DETERMINISTIC_ONLY', 'SHADOW_ONLY', 'FULL_ADMISSION')),
  qualification_state text not null default 'OFF' check (qualification_state in ('OFF', 'QUALIFYING', 'QUALIFIED', 'DRIFT_HOLD', 'EXPIRED', 'REVOKED')),
  adapter_version text, source_profile_hash text, schema_contract_hash text, qualification_ref text, approval_ref text,
  allowed_source_classes text[] not null default '{}', allowed_actions text[] not null default '{}',
  valid_from timestamptz, valid_until timestamptz, revoked_at timestamptz,
  revision bigint not null default 1, updated_at timestamptz not null default now(),
  primary key (country_id, semantic_lane, adapter_key, scope_key),
  check (mode = 'OFF' or (qualification_state = 'QUALIFIED' and qualification_ref is not null and adapter_version is not null
                          and (mode <> 'FULL_ADMISSION' or approval_ref is not null))));
comment on table pipeline.country_lane_capability is 'CF-247 s1533 Master Delta & Gap Controller: country and lane capability certificates; a mode other than OFF needs a qualified exact-version certificate (and a scoped approval for FULL_ADMISSION); a row never grants authority by itself.';

create table if not exists pipeline.country_lane_runtime (
  country_id uuid not null references ref.countries(id), semantic_lane text not null, priority_tier smallint not null check (priority_tier between 0 and 3),
  policy_version integer not null default 1, token_capacity numeric not null check (token_capacity >= 0), token_balance numeric not null,
  refill_per_second numeric not null check (refill_per_second >= 0), last_refill_at timestamptz not null default now(),
  queue_high_water integer not null check (queue_high_water >= 0), concurrency_cap integer not null default 1 check (concurrency_cap >= 0),
  budget_scope_refs jsonb not null default '[]'::jsonb, revision bigint not null default 1, updated_at timestamptz not null default now(),
  primary key (country_id, semantic_lane, priority_tier),
  check (token_balance >= 0 and token_balance <= token_capacity));
comment on table pipeline.country_lane_runtime is 'CF-247 s1533 Master Delta & Gap Controller: queue-intake token bucket per country, lane and tier, shared by all adapters and cohorts; allocator state, not a ledger.';

create table if not exists pipeline.controller_cohorts (
  id uuid primary key default gen_random_uuid(), country_id uuid not null references ref.countries(id),
  semantic_lane text not null, adapter_key text not null, scope_key text not null, registry_edition text not null,
  phase text not null default 'REGISTERED' check (phase in ('REGISTERED', 'QUALIFIED', 'RESERVED', 'RUNNING', 'PAUSED', 'DRAINING', 'PHYSICALLY_STOPPED', 'STEADY', 'FAILED', 'RESOURCE_EXHAUSTED')),
  cost_state text not null default 'SETTLED' check (cost_state in ('RESERVED', 'UNCERTAIN', 'SETTLED')),
  registry_watermark jsonb, member_cursor jsonb, settlement_cursor jsonb,
  target_count bigint not null default 0 check (target_count >= 0), settled_count bigint not null default 0 check (settled_count >= 0),
  held_count bigint not null default 0 check (held_count >= 0), revision bigint not null default 1, policy_version integer not null default 1, runtime_key text,
  started_at timestamptz, deadline_at timestamptz, drained_at timestamptz, physical_stopped_at timestamptz, finished_at timestamptz,
  stop_reason text, stop_proof_ref text, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  check (settled_count <= target_count));
comment on table pipeline.controller_cohorts is 'CF-247 s1533 Master Delta & Gap Controller: finite onboarding cohorts (burst lifecycle and cost state); members stay in the native work rows by cohort_ref.';

create table if not exists pipeline.work_resource_claims (
  resource_key text primary key check (length(resource_key) between 3 and 400),
  resource_kind text not null check (resource_kind in ('canonical_field', 'physical_slot', 'call_concurrency', 'provider_probe')),
  state text not null default 'idle' check (state in ('idle', 'active', 'settled', 'expired')),
  claim_id uuid, generation bigint not null default 0 check (generation >= 0), owner text, work_item_id bigint references pipeline.work_items(id),
  country_id uuid references ref.countries(id), semantic_lane text, cohort_ref uuid references pipeline.controller_cohorts(id),
  claimed_at timestamptz, lease_until timestamptz, physical_state text not null default 'none' check (physical_state in ('none', 'ACTIVE', 'UNKNOWN_RUNNING', 'STOPPED')),
  stop_proof_ref text, last_outcome text, updated_at timestamptz not null default now());
comment on table pipeline.work_resource_claims is 'CF-247 s1533 Master Delta & Gap Controller: one fenced owner per canonical resource; the generation only increases; a stale holder gets STALE_CLAIM.';
create index if not exists work_resource_claims_expiry_idx on pipeline.work_resource_claims (lease_until, resource_key) where state = 'active';

create table if not exists private.mdg_cursor_secret (id smallint primary key check (id = 1), secret bytea not null, created_at timestamptz not null default now());
comment on table private.mdg_cursor_secret is 'CF-247 s1533 Master Delta & Gap Controller: the server key that signs work_queue_v1 cursors (never returned).';
insert into private.mdg_cursor_secret (id, secret) values (1, extensions.gen_random_bytes(32)) on conflict do nothing;

-- 3. work_items: Controller columns (additive)
alter table pipeline.work_items
  add column if not exists governor_contract text, add column if not exists country_id uuid references ref.countries(id),
  add column if not exists scope_key text, add column if not exists canonical_resource_key text,
  add column if not exists priority_tier smallint check (priority_tier between 0 and 3), add column if not exists ready_at timestamptz,
  add column if not exists cohort_ref uuid references pipeline.controller_cohorts(id), add column if not exists claim_id uuid,
  add column if not exists lease_generation bigint, add column if not exists capability_revision bigint, add column if not exists entity_revision bigint;
create index if not exists work_items_mdg_due_idx on pipeline.work_items (country_id, lane, priority_tier, ready_at, id)
  where governor_contract = 'mdg-v1' and stage in ('eligible', 'retry_wait', 'deferred') and ready_at is not null;

-- 4. functions
create or replace function security.mdg_scope_key_v1(p_payload jsonb)
returns text language sql immutable set search_path = '' as $function$
  select 'sc1:' || encode(extensions.digest(convert_to(p_payload::text, 'UTF8'), 'sha256'), 'hex');  -- jsonb text is key-ordered: one payload, one key
$function$;

create or replace function security.mdg_entity_mutex_v1(p_entity text, p_entity_id uuid)
returns void language plpgsql volatile security definer set search_path = '' as $function$
begin
  perform pg_advisory_xact_lock(hashtextextended('mdg:entity:' || coalesce(p_entity, '') || ':' || coalesce(p_entity_id::text, ''), 0));
end $function$;

create or replace function security.mdg_field_locked_v1(p_entity text, p_entity_id uuid, p_field text)
returns boolean language plpgsql volatile security definer set search_path = '' as $function$
begin
  perform security.mdg_entity_mutex_v1(p_entity, p_entity_id);  -- design section 8: lock changes and this read serialise on the entity
  return exists (select 1 from pipeline.manual_locks m where m.entity = p_entity and m.entity_id = p_entity_id and m.field in (p_field, 'all'));
end $function$;

create or replace function security.manual_locks_mutex_trg_v1()
returns trigger language plpgsql security definer set search_path = '' as $function$
begin
  if tg_op in ('INSERT', 'UPDATE') then perform security.mdg_entity_mutex_v1(new.entity, new.entity_id); end if;
  if tg_op in ('UPDATE', 'DELETE') then perform security.mdg_entity_mutex_v1(old.entity, old.entity_id); end if;
  return case when tg_op = 'DELETE' then old else new end;
end $function$;
create or replace trigger manual_locks_mdg_mutex before insert or update or delete on pipeline.manual_locks
  for each row execute function security.manual_locks_mutex_trg_v1();

CREATE OR REPLACE FUNCTION security.manual_lock_set(p_entity text, p_id uuid, p_field text, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform security.mdg_entity_mutex_v1(p_entity, p_id);  -- s1533: the same entity mutex every Controller writer takes
  insert into pipeline.manual_locks(entity, entity_id, field, mode, set_by) values (p_entity, p_id, p_field, p_mode, auth.uid())
  on conflict (entity, entity_id, field) do update set mode = excluded.mode, set_by = excluded.set_by, set_at = now();
end $function$;

-- completeness: an event ORs dirty bits and advances the revision; a settle clears only the bits it evaluated at that revision
create or replace function security.mdg_completeness_mark_v1(p_entity_type text, p_entity_id uuid, p_domain text, p_scope jsonb, p_country uuid,
                                                            p_target bigint, p_dirty bigint, p_event_ref text default null)
returns bigint language plpgsql volatile security definer set search_path = '' as $function$
declare v_key text := security.mdg_scope_key_v1(p_scope); v_rev bigint; v_payload jsonb;
begin
  if p_target is null or p_target <= 0 or p_dirty is null or p_dirty & ~p_target <> 0 then raise exception 'INVALID_INPUT: target and dirty bits' using errcode = '22023'; end if;
  select e.scope_payload into v_payload from pipeline.entity_completeness e
   where e.entity_type = p_entity_type and e.entity_id = p_entity_id and e.domain = p_domain and e.scope_key = v_key;
  if v_payload is not null and v_payload <> p_scope then raise exception 'INVALID_INPUT: scope key collision' using errcode = '22023'; end if;
  insert into pipeline.entity_completeness as e (entity_type, entity_id, domain, scope_key, scope_payload, country_id, target_mask, dirty_mask, next_evaluate_at, last_event_ref)
  values (p_entity_type, p_entity_id, p_domain, v_key, p_scope, p_country, p_target, p_dirty, clock_timestamp(), p_event_ref)
  on conflict (entity_type, entity_id, domain, scope_key) do update
     set dirty_mask = e.dirty_mask | excluded.dirty_mask,
         revision = e.revision + case when excluded.dirty_mask & ~e.dirty_mask <> 0 or excluded.dirty_mask <> 0 then 1 else 0 end,
         input_generation = e.input_generation + case when excluded.dirty_mask <> 0 then 1 else 0 end,
         ready_mask = e.ready_mask & ~excluded.dirty_mask,
         next_evaluate_at = least(coalesce(e.next_evaluate_at, excluded.next_evaluate_at), excluded.next_evaluate_at),
         last_event_ref = coalesce(excluded.last_event_ref, e.last_event_ref), updated_at = now()
  returning e.revision into v_rev;
  return v_rev;
end $function$;

create or replace function security.mdg_completeness_settle_v1(p_entity_type text, p_entity_id uuid, p_domain text, p_scope_key text, p_revision bigint,
                                                              p_evaluated bigint, p_known bigint, p_applicable bigint, p_verified bigint, p_fresh bigint,
                                                              p_next_freshness_at timestamptz)
returns boolean language plpgsql volatile security definer set search_path = '' as $function$
declare v_n int;
begin
  update pipeline.entity_completeness e
     set applicability_known_mask = (e.applicability_known_mask & ~p_evaluated) | (p_known & p_evaluated),
         applicable_mask = (e.applicable_mask & ~p_evaluated) | (p_applicable & p_known & p_evaluated),
         verified_mask = (e.verified_mask & ~p_evaluated) | (p_verified & p_evaluated),
         partial_mask = e.partial_mask & ~(p_verified & p_evaluated),
         absence_verified_mask = e.absence_verified_mask & ~(p_verified & p_evaluated),
         fresh_mask = (e.fresh_mask & ~p_evaluated) | (p_fresh & p_verified & p_evaluated),
         dirty_mask = e.dirty_mask & ~p_evaluated,
         last_evaluated_revision = p_revision,
         next_evaluate_at = case when e.dirty_mask & ~p_evaluated = 0 then null else e.next_evaluate_at end,
         next_freshness_at = p_next_freshness_at, updated_at = now()
   where e.entity_type = p_entity_type and e.entity_id = p_entity_id and e.domain = p_domain and e.scope_key = p_scope_key
     and e.revision = p_revision;  -- C04: a newer event keeps its dirty bits
  get diagnostics v_n = row_count;
  return v_n = 1;
end $function$;

-- freshness: a clean complete row whose freshness lapsed becomes dirty for its verified fields only (C03); bounded by the index and a limit
create or replace function security.mdg_freshness_due_v1(p_limit integer default 200)
returns integer language plpgsql volatile security definer set search_path = '' as $function$
declare v_n int;
begin
  with due as (
    select e.entity_type, e.entity_id, e.domain, e.scope_key from pipeline.entity_completeness e
     where e.next_freshness_at is not null and e.next_freshness_at <= clock_timestamp()
     order by e.next_freshness_at, e.country_id, e.domain, e.entity_type, e.entity_id, e.scope_key
     limit greatest(1, least(coalesce(p_limit, 200), 1000)) for update skip locked)  -- fixed: one call's ceiling
  update pipeline.entity_completeness e
     set dirty_mask = e.dirty_mask | (e.verified_mask & ~e.fresh_mask) | e.verified_mask, fresh_mask = 0, ready_mask = e.ready_mask & ~e.verified_mask,
         revision = e.revision + 1, next_evaluate_at = clock_timestamp(), next_freshness_at = null, updated_at = now()
    from due where e.entity_type = due.entity_type and e.entity_id = due.entity_id and e.domain = due.domain and e.scope_key = due.scope_key;
  get diagnostics v_n = row_count;
  return v_n;
end $function$;

-- capability: the exact certificate row, read FOR SHARE so a revocation and an admission serialise (design section 4.1)
create or replace function security.mdg_capability_check_v1(p_country uuid, p_lane text, p_adapter text, p_scope_key text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $function$
declare c pipeline.country_lane_capability%rowtype;
begin
  select * into c from pipeline.country_lane_capability x
   where x.country_id = p_country and x.semantic_lane = p_lane and x.adapter_key = p_adapter and x.scope_key = p_scope_key for share;
  if c.country_id is null then return jsonb_build_object('mode', 'OFF', 'reason', 'no_certificate', 'revision', null); end if;
  if c.revoked_at is not null or c.qualification_state <> 'QUALIFIED'
     or (c.valid_until is not null and c.valid_until <= clock_timestamp()) or (c.valid_from is not null and c.valid_from > clock_timestamp()) then
    return jsonb_build_object('mode', 'OFF', 'reason', lower(case when c.revoked_at is not null then 'REVOKED' when c.valid_until <= clock_timestamp() then 'EXPIRED' else c.qualification_state end), 'revision', c.revision);
  end if;
  return jsonb_build_object('mode', c.mode, 'reason', null, 'revision', c.revision, 'allowed_actions', to_jsonb(c.allowed_actions));
end $function$;

-- token bucket: admit n new native work identities when the refilled balance and the high-water mark allow (C09)
create or replace function security.mdg_token_admit_v1(p_country uuid, p_lane text, p_tier smallint, p_n integer)
returns jsonb language plpgsql volatile security definer set search_path = '' as $function$
declare r pipeline.country_lane_runtime%rowtype; v_now timestamptz; v_b numeric; v_backlog bigint;
begin
  if p_n is null or p_n < 0 then raise exception 'INVALID_INPUT: n' using errcode = '22023'; end if;
  insert into pipeline.country_lane_runtime (country_id, semantic_lane, priority_tier, token_capacity, token_balance, refill_per_second, queue_high_water)
  values (p_country, p_lane, p_tier, security.pipeline_num_v1('mdg.token_capacity', 15), security.pipeline_num_v1('mdg.token_capacity', 15),
          security.pipeline_num_v1('mdg.token_refill_per_minute', 15) / 60.0, security.pipeline_num_v1('mdg.queue_high_water', 30)::int)
  on conflict do nothing;
  select * into r from pipeline.country_lane_runtime x where x.country_id = p_country and x.semantic_lane = p_lane and x.priority_tier = p_tier for update;
  v_now := clock_timestamp();  -- read after the row lock: a waiter never uses an older time
  v_b := least(r.token_capacity, r.token_balance + r.refill_per_second * greatest(0, extract(epoch from v_now - r.last_refill_at)));  -- a clock moving back refills nothing
  select count(*) into v_backlog from pipeline.work_items w
   where w.governor_contract = 'mdg-v1' and w.country_id = p_country and w.lane = p_lane and w.priority_tier = p_tier
     and w.stage in ('eligible', 'retry_wait', 'deferred') and w.ready_at is not null;
  if p_n > v_b or v_backlog + p_n > r.queue_high_water then
    update pipeline.country_lane_runtime set token_balance = v_b, last_refill_at = greatest(r.last_refill_at, v_now), revision = revision + 1, updated_at = now()
     where country_id = p_country and semantic_lane = p_lane and priority_tier = p_tier;
    return jsonb_build_object('admitted', 0, 'balance', v_b, 'backlog', v_backlog, 'reason', case when p_n > v_b then 'tokens' else 'high_water' end);
  end if;
  update pipeline.country_lane_runtime set token_balance = v_b - p_n, last_refill_at = greatest(r.last_refill_at, v_now), revision = revision + 1, updated_at = now()
   where country_id = p_country and semantic_lane = p_lane and priority_tier = p_tier;
  return jsonb_build_object('admitted', p_n, 'balance', v_b - p_n, 'backlog', v_backlog, 'reason', null);
end $function$;

-- fenced claims (C06, C14): one active owner per resource; claim and reap advance the generation; a stale holder gets STALE_CLAIM
create or replace function security.mdg_resource_claim_v1(p_resource_key text, p_kind text, p_owner text, p_work_item_id bigint default null,
                                                         p_country uuid default null, p_lane text default null, p_lease_seconds integer default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $function$
declare r pipeline.work_resource_claims%rowtype; v_now timestamptz; v_lease int := coalesce(p_lease_seconds, security.pipeline_num_v1('mdg.lease_seconds', 120)::int);
begin
  insert into pipeline.work_resource_claims (resource_key, resource_kind) values (p_resource_key, p_kind) on conflict do nothing;
  select * into r from pipeline.work_resource_claims x where x.resource_key = p_resource_key for update;
  v_now := clock_timestamp();
  if r.state = 'active' and r.lease_until > v_now then
    return jsonb_build_object('claimed', false, 'reason', 'held', 'generation', r.generation, 'lease_until', r.lease_until);
  end if;
  if r.physical_state = 'UNKNOWN_RUNNING' then  -- C15: a physical worker that may still run keeps its slot
    return jsonb_build_object('claimed', false, 'reason', 'unknown_running', 'generation', r.generation);
  end if;
  update pipeline.work_resource_claims x
     set state = 'active', claim_id = gen_random_uuid(), generation = x.generation + 1, owner = left(p_owner, 120), work_item_id = p_work_item_id,
         country_id = p_country, semantic_lane = p_lane, claimed_at = v_now, lease_until = v_now + make_interval(secs => v_lease),
         physical_state = case when p_kind = 'physical_slot' then 'ACTIVE' else 'none' end, updated_at = now()
   where x.resource_key = p_resource_key
  returning * into r;
  return jsonb_build_object('claimed', true, 'claim_id', r.claim_id, 'generation', r.generation, 'lease_until', r.lease_until, 'resource_key', r.resource_key, 'work_item_id', r.work_item_id);
end $function$;

create or replace function security.mdg_resource_heartbeat_v1(p_resource_key text, p_claim_id uuid, p_generation bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $function$
declare r pipeline.work_resource_claims%rowtype; v_now timestamptz;
begin
  select * into r from pipeline.work_resource_claims x where x.resource_key = p_resource_key for update;
  v_now := clock_timestamp();
  if r.resource_key is null or r.state <> 'active' or r.claim_id is distinct from p_claim_id or r.generation <> p_generation or r.lease_until <= v_now then
    return jsonb_build_object('ok', false, 'code', 'STALE_CLAIM');
  end if;
  update pipeline.work_resource_claims x
     set lease_until = least(v_now + make_interval(secs => security.pipeline_num_v1('mdg.lease_seconds', 120)::int),
                             x.claimed_at + make_interval(secs => security.pipeline_num_v1('mdg.lease_max_lifetime_seconds', 1800)::int)), updated_at = now()
   where x.resource_key = p_resource_key returning * into r;
  return jsonb_build_object('ok', true, 'lease_until', r.lease_until);
end $function$;

create or replace function security.mdg_resource_settle_v1(p_resource_key text, p_claim_id uuid, p_generation bigint, p_outcome text, p_physical_stopped boolean default true)
returns jsonb language plpgsql volatile security definer set search_path = '' as $function$
declare r pipeline.work_resource_claims%rowtype; v_now timestamptz;
begin
  select * into r from pipeline.work_resource_claims x where x.resource_key = p_resource_key for update;
  v_now := clock_timestamp();
  if r.resource_key is null or r.state <> 'active' or r.claim_id is distinct from p_claim_id or r.generation <> p_generation or r.lease_until <= v_now then
    return jsonb_build_object('ok', false, 'code', 'STALE_CLAIM');
  end if;
  update pipeline.work_resource_claims x
     set state = 'settled', lease_until = null, last_outcome = left(p_outcome, 200),
         physical_state = case when x.resource_kind = 'physical_slot' and not coalesce(p_physical_stopped, true) then 'UNKNOWN_RUNNING'
                               when x.resource_kind = 'physical_slot' then 'STOPPED' else 'none' end, updated_at = now()
   where x.resource_key = p_resource_key;
  return jsonb_build_object('ok', true, 'generation', p_generation);
end $function$;

-- the bounded reaper slice (C13): call it as its own statement after SET LOCAL statement_timeout = '10ms' and lock_timeout = '1ms'
create or replace function security.mdg_reap_slice_v1(p_batch integer default null)
returns integer language plpgsql volatile security definer set search_path = '' as $function$
declare v_n int;
begin
  with x as (
    select c.resource_key from pipeline.work_resource_claims c
     where c.state = 'active' and c.lease_until < clock_timestamp()
     order by c.lease_until, c.resource_key
     limit greatest(1, least(coalesce(p_batch, security.pipeline_num_v1('mdg.reaper_batch', 16)::int), 256)) for update skip locked)  -- fixed: the setting's maximum
  update pipeline.work_resource_claims c
     set state = 'expired', generation = c.generation + 1, lease_until = null,
         physical_state = case when c.physical_state = 'ACTIVE' then 'UNKNOWN_RUNNING' else c.physical_state end,  -- expiry does not prove a stop
         last_outcome = 'lease_expired', updated_at = now()
    from x where c.resource_key = x.resource_key;
  get diagnostics v_n = row_count;
  return v_n;
end $function$;

create or replace function public.svc_mdg_reap_slice_v1(p_batch integer default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $function$
declare v_t timestamptz := clock_timestamp(); v_n int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  v_n := security.mdg_reap_slice_v1(p_batch);
  return jsonb_build_object('reaped', v_n, 'db_ms', round(extract(epoch from clock_timestamp() - v_t) * 1000, 3));
end $function$;

-- security.work_queue_v1: a bounded, private logical projection of Controller work rows (design section 4.2); never a queue of its own
create or replace function security.mdg_cursor_sign_v1(p_body jsonb)
returns text language sql stable security definer set search_path = '' as $function$
  select encode(convert_to(p_body::text, 'UTF8'), 'base64') || '.' ||
         encode(extensions.hmac(convert_to(p_body::text, 'UTF8'), (select s.secret from private.mdg_cursor_secret s where s.id = 1), 'sha256'), 'hex');
$function$;

create or replace function security.work_queue_v1(p_country_id uuid, p_semantic_lane text, p_tier smallint, p_after jsonb, p_limit integer)
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare
  v_limit int := least(greatest(coalesce(p_limit, 50), 1), security.pipeline_num_v1('mdg.queue_page_max', 100)::int);
  v_examine int := security.pipeline_num_v1('mdg.queue_examine_max', 500)::int;
  v_ttl int := security.pipeline_num_v1('mdg.cursor_ttl_seconds', 900)::int;
  v_after_ready timestamptz; v_after_id bigint; v_body jsonb; v_sig text; v_parts text[];
  v_items jsonb := '[]'::jsonb; v_examined int := 0; v_returned int := 0; r record; v_last_ready timestamptz; v_last_id bigint; v_more boolean := false;
begin
  if p_country_id is null or not exists (select 1 from ref.countries k where k.id = p_country_id) then raise exception 'INVALID_INPUT: unknown country' using errcode = '22023'; end if;
  if coalesce(btrim(p_semantic_lane), '') = '' or p_tier is null or p_tier not between 0 and 3 then raise exception 'INVALID_INPUT: lane and tier' using errcode = '22023'; end if;
  if p_limit is not null and p_limit > security.pipeline_num_v1('mdg.queue_page_max', 100)::int then raise exception 'INVALID_INPUT: limit above the page maximum' using errcode = '22023'; end if;
  if p_after is not null and p_after ? 'cursor' then
    v_parts := string_to_array(p_after->>'cursor', '.');
    if array_length(v_parts, 1) <> 2 then raise exception 'INVALID_INPUT: cursor' using errcode = '22023'; end if;
    begin v_body := convert_from(decode(v_parts[1], 'base64'), 'UTF8')::jsonb; exception when others then raise exception 'INVALID_INPUT: cursor' using errcode = '22023'; end;
    if security.mdg_cursor_sign_v1(v_body) <> p_after->>'cursor' then raise exception 'INVALID_INPUT: cursor signature' using errcode = '22023'; end if;
    if (v_body->>'c')::uuid <> p_country_id or v_body->>'l' <> p_semantic_lane or (v_body->>'t')::smallint <> p_tier or (v_body->>'g')::int <> 1 then
      raise exception 'INVALID_INPUT: cursor scope' using errcode = '22023';
    end if;
    if (v_body->>'x')::timestamptz < clock_timestamp() then raise exception 'INVALID_INPUT: cursor expired' using errcode = '22023'; end if;
    v_after_ready := (v_body->>'r')::timestamptz; v_after_id := (v_body->>'i')::bigint;
  end if;
  for r in
    select w.id, w.lane, w.entity, w.work_kind, w.provider_id, w.field, w.stage, w.ready_at, w.scope_key, w.canonical_resource_key, w.cohort_ref,
           w.claim_id, w.lease_generation, w.lease_until, w.owner, w.capability_revision, w.entity_revision, w.failure_class, w.evidence_version
      from pipeline.work_items w
     where w.governor_contract = 'mdg-v1' and w.stage in ('eligible', 'retry_wait', 'deferred') and w.ready_at is not null
       and w.country_id = p_country_id and w.lane = p_semantic_lane and w.priority_tier = p_tier
       and (v_after_ready is null or (w.ready_at, w.id) > (v_after_ready, v_after_id))
     order by w.ready_at, w.id
     limit v_examine + 1
  loop
    if v_examined >= v_examine then v_more := true; exit; end if;
    v_examined := v_examined + 1; v_last_ready := r.ready_at; v_last_id := r.id;
    if r.ready_at <= clock_timestamp() then
      v_items := v_items || jsonb_build_array(jsonb_build_object(
        'native_queue', 'work_items', 'native_item_id', r.id, 'work_item_id', r.id, 'entity', r.entity, 'provider_id', r.provider_id,
        'canonical_field', r.field, 'scope_key', r.scope_key, 'country_id', p_country_id, 'semantic_lane', r.lane, 'tier', p_tier,
        'due_at', r.ready_at, 'projection_state', r.stage, 'hold_codes', case when r.failure_class is null then '[]'::jsonb else jsonb_build_array(r.failure_class) end,
        'evidence_version', r.evidence_version, 'entity_revision', r.entity_revision, 'capability_revision', r.capability_revision,
        'owner', r.owner, 'claim_id', r.claim_id, 'generation', r.lease_generation, 'lease_until', r.lease_until, 'cohort_ref', r.cohort_ref));
      v_returned := v_returned + 1;
      if v_returned >= v_limit then
        v_more := exists (select 1 from pipeline.work_items w2 where w2.governor_contract = 'mdg-v1' and w2.stage in ('eligible', 'retry_wait', 'deferred')
                            and w2.ready_at is not null and w2.country_id = p_country_id and w2.lane = p_semantic_lane and w2.priority_tier = p_tier
                            and (w2.ready_at, w2.id) > (v_last_ready, v_last_id));
        exit;
      end if;
    else
      v_more := false; exit;  -- ordered by due time: nothing later is due yet
    end if;
  end loop;
  return jsonb_build_object('items', v_items, 'examined_count', v_examined, 'returned_count', v_returned, 'has_more', v_more,
    'next_cursor', case when v_last_id is null then null else security.mdg_cursor_sign_v1(jsonb_build_object('c', p_country_id, 'l', p_semantic_lane, 't', p_tier, 'g', 1,
                        'r', v_last_ready, 'i', v_last_id, 'x', clock_timestamp() + make_interval(secs => v_ttl))) end,
    'deferred_reason', case when v_returned = 0 and v_more then 'examined_limit' when v_returned = 0 then 'nothing_due' end,
    'observed_at', clock_timestamp());
end $function$;

-- 6. intakes event capture and backfill
create or replace function security.mdg_intakes_capture_trg_v1()
returns trigger language plpgsql security definer set search_path = '' as $function$
declare v_course uuid := coalesce(new.course_id, old.course_id); v_country uuid;
begin
  select p.country_id into v_country from catalogue.courses c join catalogue.providers p on p.id = c.provider_id where c.id = v_course;
  perform security.mdg_completeness_mark_v1('course', v_course, 'intakes', jsonb_build_object('v', 1, 'audience', 'international'), v_country, 3, 3,
                                            'course_intakes:' || tg_op || ':' || coalesce(new.id, old.id)::text);
  return null;
end $function$;
create or replace trigger course_intakes_mdg_capture after insert or update or delete on catalogue.course_intakes
  for each row execute function security.mdg_intakes_capture_trg_v1();

insert into pipeline.entity_completeness (entity_type, entity_id, domain, scope_key, scope_payload, country_id, target_mask, applicability_known_mask, applicable_mask,
                                          verified_mask, fresh_mask, dirty_mask, ready_mask, locked_mask, revision, last_evaluated_revision, next_evaluate_at, next_freshness_at, provenance_ref)
select 'course', c.id, 'intakes', security.mdg_scope_key_v1(jsonb_build_object('v', 1, 'audience', 'international')), jsonb_build_object('v', 1, 'audience', 'international'),
       p.country_id, 3, 3, 3, v.vm, v.vm, 0,
       case when l.locked then 0 else 3 & ~v.vm end,
       case when l.locked then 3 else 0 end,
       1, 1,
       case when l.locked or v.vm = 3 then null else now() end,
       case when v.vm > 0 then now() + interval '30 days' end,  -- fixed: the 30-day source obligation (design section 6)
       'backfill:s1533'
  from catalogue.courses c join catalogue.providers p on p.id = c.provider_id
  cross join lateral (select count(*) n, count(*) filter (where x.start_date is not null) dated from catalogue.course_intakes x where x.course_id = c.id and x.status = 'active') i
  cross join lateral (select (case when i.n > 0 then 1 else 0 end) | (case when i.n > 0 and i.dated = i.n then 2 else 0 end) vm) v
  cross join lateral (select exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = c.id and m.field in ('intakes', 'all')) locked) l
 where c.lifecycle_status = 'active'
on conflict do nothing;  -- a row the capture trigger already wrote is newer and is kept

-- grants: internal only
revoke execute on function security.mdg_scope_key_v1(jsonb), security.mdg_entity_mutex_v1(text, uuid), security.mdg_field_locked_v1(text, uuid, text),
  security.manual_locks_mutex_trg_v1(), security.mdg_completeness_mark_v1(text, uuid, text, jsonb, uuid, bigint, bigint, text),
  security.mdg_completeness_settle_v1(text, uuid, text, text, bigint, bigint, bigint, bigint, bigint, bigint, timestamptz), security.mdg_freshness_due_v1(integer),
  security.mdg_capability_check_v1(uuid, text, text, text), security.mdg_token_admit_v1(uuid, text, smallint, integer),
  security.mdg_resource_claim_v1(text, text, text, bigint, uuid, text, integer), security.mdg_resource_heartbeat_v1(text, uuid, bigint),
  security.mdg_resource_settle_v1(text, uuid, bigint, text, boolean), security.mdg_reap_slice_v1(integer), security.mdg_cursor_sign_v1(jsonb),
  security.work_queue_v1(uuid, text, smallint, jsonb, integer), security.mdg_intakes_capture_trg_v1() from public, anon, authenticated;
revoke execute on function public.svc_mdg_reap_slice_v1(integer) from public, anon, authenticated;
grant execute on function public.svc_mdg_reap_slice_v1(integer) to service_role;
alter table pipeline.mdg_field_bits enable row level security;
alter table pipeline.entity_completeness enable row level security;
alter table pipeline.country_lane_capability enable row level security;
alter table pipeline.country_lane_runtime enable row level security;
alter table pipeline.controller_cohorts enable row level security;
alter table pipeline.work_resource_claims enable row level security;
alter table private.mdg_cursor_secret enable row level security;
revoke all on pipeline.mdg_field_bits, pipeline.entity_completeness, pipeline.country_lane_capability, pipeline.country_lane_runtime,
  pipeline.controller_cohorts, pipeline.work_resource_claims, private.mdg_cursor_secret from anon, authenticated;

do $post$
declare v jsonb := security.consumer_api_check_v1(); b record; v_ledger bigint; v_active bigint; c jsonb; c2 jsonb; s jsonb; q jsonb; v_rev bigint; v_ok boolean;
begin
  select * into b from s1533_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then raise exception 'post-check: consumer API changed: %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks then raise exception 'post-check: manual locks changed'; end if;
  if (select count(*) from cron.job) <> b.cron_rows or (select count(*) from cron.job where active) <> b.cron_active then raise exception 'post-check: cron changed'; end if;
  if (select count(*) from pipeline.work_items) <> b.work_items then raise exception 'post-check: work items changed'; end if;
  select count(*) into v_ledger from pipeline.entity_completeness where domain = 'intakes';
  select count(*) into v_active from catalogue.courses where lifecycle_status = 'active';
  if v_ledger <> v_active then raise exception 'post-check: intakes ledger % rows for % active courses', v_ledger, v_active; end if;
  if exists (select 1 from pipeline.country_lane_capability where mode <> 'OFF') then raise exception 'post-check: a capability is on'; end if;
  -- self-tests run in a sub-transaction that is rolled back, so they leave no rows
  begin
  -- C06/C14: a second claimant is refused while the lease runs; a stale generation cannot settle
  c := security.mdg_resource_claim_v1('s1533:selftest', 'canonical_field', 'selftest-a', null, null, null, 60);
  c2 := security.mdg_resource_claim_v1('s1533:selftest', 'canonical_field', 'selftest-b', null, null, null, 60);
  if not (c->>'claimed')::boolean or (c2->>'claimed')::boolean then raise exception 'post-check: claim fencing %, %', c, c2; end if;
  s := security.mdg_resource_settle_v1('s1533:selftest', (c->>'claim_id')::uuid, (c->>'generation')::bigint - 1, 'stale');
  if (s->>'code') is distinct from 'STALE_CLAIM' then raise exception 'post-check: stale settle accepted %', s; end if;
  s := security.mdg_resource_settle_v1('s1533:selftest', (c->>'claim_id')::uuid, (c->>'generation')::bigint, 'ok');
  if not (s->>'ok')::boolean then raise exception 'post-check: current settle refused %', s; end if;
  -- C04: an event during settlement keeps its bits
  v_rev := security.mdg_completeness_mark_v1('source', '00000000-0000-0000-0000-000000001533', 'intakes', '{"v":1,"selftest":true}', null, 3, 1, 'selftest');
  perform security.mdg_completeness_mark_v1('source', '00000000-0000-0000-0000-000000001533', 'intakes', '{"v":1,"selftest":true}', null, 3, 2, 'selftest');
  v_ok := security.mdg_completeness_settle_v1('source', '00000000-0000-0000-0000-000000001533', 'intakes', security.mdg_scope_key_v1('{"v":1,"selftest":true}'), v_rev, 1, 3, 3, 1, 1, null);
  if v_ok then raise exception 'post-check: a settle of an old revision cleared bits'; end if;
  -- the queue envelope answers with no rows
  q := security.work_queue_v1((select id from ref.countries where iso_alpha2 = 'AU'), 'intakes', 1::smallint, null, 10);
  if not (q ? 'items' and q ? 'next_cursor' and q ? 'examined_count' and q ? 'has_more' and q ? 'deferred_reason' and q ? 'observed_at') then raise exception 'post-check: queue envelope %', q; end if;
    raise exception 's1533_selftest_ok';
  exception when others then
    if sqlerrm <> 's1533_selftest_ok' then raise; end if;
  end;
  if security.pipeline_num_v1('rollup.tick_finish_by_seconds', 100) <> 75 or security.pipeline_num_v1('reading.worker_soft_stop_ms', 0) <> 55000 then raise exception 'post-check: settings'; end if;
  raise notice 's1533: intakes ledger % rows; dirty or ready % ; locked %', v_ledger,
    (select count(*) from pipeline.entity_completeness where domain = 'intakes' and ready_mask <> 0), (select count(*) from pipeline.entity_completeness where domain = 'intakes' and locked_mask <> 0);
end $post$;
