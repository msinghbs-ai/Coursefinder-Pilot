-- CF-247 s1594 (S1-Build, 4 Dec 2026; overnight brief WP5.1 to 5.4; v7.1 + GDAM Stage 5, MASTER-DELTA-GAP-CONTROLLER-DESIGN §6, §5.4, §9, §10):
-- the three Stage 5 cases not yet built, and the 30-day scoped re-probe C19 needs.
--   C21 source routing: security.mdg_source_outcome_v1 routes one actual source check (changed, unchanged, recovered, soft_404, challenge, blocked,
--       redirect, no_url) for one completeness key to READY, UNCHANGED_EVIDENCE, SOURCE_BLOCKED, CHANGES_UNAVAILABLE or NO_URL_CRAWL_REQ, and
--       records an immutable proof row (pipeline.source_check_outcomes). An unchanged claim needs a comparable baseline with the same hash (no
--       false unchanged); a soft-404, challenge or redirect is never fingerprinted as the provider's content; a missing URL is a discovery
--       obligation, never a substitute binding. It never touches a canonical (catalogue) row: no automatic withdrawal.
--   C19 re-probe: each held route opens one obligation (pipeline.source_probe_obligations) due after mdg.source_reprobe_days; it is claimed once
--       (security.mdg_source_probe_due_v1, clock injectable for proof) and closed only by the key's next actual outcome. A skipped probe leaves it due.
--   C22 finite burst: security.mdg_burst_start_v1 closes a cohort at a watermark; security.mdg_burst_step_v1 counts delivered and held keys of that
--       cohort only (new deltas after the watermark never join it), and stops the burst when the cohort drains or mdg.burst_max_minutes passes,
--       handing what is left to steady state with a checkpoint. Held keys are never counted as delivered.
--   C24 refresh revisions: per (course, projection, scope) each input revision keeps its own pending or acknowledged state; an acknowledgement
--       names exactly its revision and an immutable manifest; the head advances only forward under a generation compare-and-set, so a late older
--       acknowledgement cannot regress it and earlier holes stay pending; a withdrawal is a new revision with its own manifest, and
--       security.refresh_public_head_v1 is the server's authority.
--   C07 planner cap under concurrency: security.enrich_plan_auto_v1 now locks its control row before it counts open plans, so two creators that
--       start together run one after the other and the second counts the first one's plans (pre-check md5 5f2209dd).
-- Replaces: security.enrich_plan_auto_v1 in place (one line: the control row is read for update). Otherwise new tables and functions only.
-- Retires: nothing.
-- No cron, job or switch: these are callable contracts. Nothing admitted, dropped or deleted; consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('security.enrich_plan_auto_v1()'::regprocedure)) <> '5f2209dde1fa963a69f398b0f46d88e0' then
    raise exception 's1594 pre-check: enrich_plan_auto_v1'; end if;
end $pre$;

do $c07$
declare d text := pg_get_functiondef('security.enrich_plan_auto_v1()'::regprocedure);
        o text := $o$  select * into c from pipeline.enrich_plan_control where id = 1;$o$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1594: planner control read does not occur exactly once'; end if;
  execute replace(d, o, $n$  select * into c from pipeline.enrich_plan_control where id = 1 for update;  -- s1594 (GDAM C07): concurrent creators serialise here, so the open count below is never stale$n$);
end $c07$;

-- G2 settings
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'mdg.source_reprobe_days', 'Delta controller: re-probe a blocked or unavailable source after',
        'Days after an actual source refusal, soft-404, challenge, redirect or missing change basis before one scoped re-probe of that source is due.',
        'number', to_jsonb(30), 1, 365, 'days', 3490, 'Job sizes', 'security.mdg_source_outcome_v1 (s1594)', 'CF-247 s1594 (GDAM C19, C21): the 30-day scoped re-probe')
on conflict (toolset_key, key) do nothing;
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'mdg.burst_max_minutes', 'Delta controller: longest burst',
        'A burst stops after this many minutes even while new changes keep arriving; what is left of its cohort is handed to steady state.',
        'number', to_jsonb(240), 5, 1440, 'minutes', 3491, 'Job sizes', 'security.mdg_burst_start_v1 (s1594)', 'CF-247 s1594 (GDAM C22): a finite burst')
on conflict (toolset_key, key) do nothing;
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'mdg.burst_cohort_max', 'Delta controller: keys in one burst',
        'Most completeness keys one burst cohort takes when it starts.',
        'number', to_jsonb(5000), 1, 100000, 'keys', 3492, 'Job sizes', 'security.mdg_burst_start_v1 (s1594)', 'CF-247 s1594 (GDAM C22): a finite burst')
on conflict (toolset_key, key) do nothing;

-- immutable rows
create or replace function security.mdg_immutable_trg_v1() returns trigger language plpgsql set search_path to '' as $f$
begin
  raise exception 'IMMUTABLE: % rows are never changed or removed', tg_table_name using errcode = '42501';
end $f$;
revoke all on function security.mdg_immutable_trg_v1() from public, anon, authenticated;

-- C21 proof rows
create table if not exists pipeline.source_check_outcomes (
  id bigint generated always as identity primary key,
  entity_type text not null, entity_id uuid not null, domain text not null, scope_key text not null,
  outcome text not null check (outcome in ('changed', 'unchanged', 'recovered', 'soft_404', 'challenge', 'blocked', 'redirect', 'no_url')),
  routed text not null check (routed in ('READY', 'UNCHANGED_EVIDENCE', 'SOURCE_BLOCKED', 'CHANGES_UNAVAILABLE', 'NO_URL_CRAWL_REQ')),
  reason text, field_mask bigint not null,
  source_url text, url_sha256 text, http_status integer, evidence_id uuid, content_sha256 text, baseline_sha256 text, target_url text,
  vendor_ref text, next_probe_at timestamptz, checked_at timestamptz not null, recorded_at timestamptz not null default now()
);
comment on table pipeline.source_check_outcomes is 'CF-247 s1594 (GDAM C21): immutable proof of each actual source check of one completeness key and where it was routed. Written only by security.mdg_source_outcome_v1; never updated or deleted.';
create index if not exists source_check_outcomes_key_idx on pipeline.source_check_outcomes (entity_type, entity_id, domain, scope_key, id desc);
alter table pipeline.source_check_outcomes enable row level security;
revoke all on pipeline.source_check_outcomes from public, anon, authenticated;
create or replace trigger source_check_outcomes_immutable before update or delete on pipeline.source_check_outcomes for each row execute function security.mdg_immutable_trg_v1();

create table if not exists pipeline.source_probe_obligations (
  outcome_id bigint primary key references pipeline.source_check_outcomes(id),
  entity_type text not null, entity_id uuid not null, domain text not null, scope_key text not null,
  routed text not null, due_at timestamptz not null, claimed_at timestamptz, claim_id uuid, completed_outcome_id bigint, completed_at timestamptz
);
comment on table pipeline.source_probe_obligations is 'CF-247 s1594 (GDAM C19): one scoped re-probe obligation per held source outcome; claimed once when due and closed only by the key''s next actual outcome.';
create index if not exists source_probe_obligations_due_idx on pipeline.source_probe_obligations (due_at) where completed_outcome_id is null;
alter table pipeline.source_probe_obligations enable row level security;
revoke all on pipeline.source_probe_obligations from public, anon, authenticated;

create or replace function security.mdg_source_outcome_v1(p_entity_type text, p_entity_id uuid, p_domain text, p_scope_key text, p_outcome text,
                                                          p_detail jsonb default '{}'::jsonb, p_now timestamptz default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare e record; v_now timestamptz := coalesce(p_now, clock_timestamp()); v_mask bigint; v_base text; v_sha text := nullif(p_detail->>'content_sha256', '');
        v_routed text; v_reason text; v_next timestamptz; v_id bigint; v_days numeric := security.pipeline_num_v1('mdg.source_reprobe_days', 30);
begin
  if p_outcome is null or p_outcome not in ('changed', 'unchanged', 'recovered', 'soft_404', 'challenge', 'blocked', 'redirect', 'no_url') then
    raise exception 'INVALID_INPUT: outcome' using errcode = '22023'; end if;
  select * into e from pipeline.entity_completeness c
   where c.entity_type = p_entity_type and c.entity_id = p_entity_id and c.domain = p_domain and c.scope_key = p_scope_key for update;
  if not found then raise exception 'INVALID_INPUT: no completeness key' using errcode = '22023'; end if;
  v_mask := coalesce((p_detail->>'field_mask')::bigint, e.target_mask) & e.target_mask;
  if v_mask = 0 then raise exception 'INVALID_INPUT: field mask outside the key''s target' using errcode = '22023'; end if;
  -- the comparable baseline: the last actual check that read the provider's own content
  select o.content_sha256 into v_base from pipeline.source_check_outcomes o
   where o.entity_type = p_entity_type and o.entity_id = p_entity_id and o.domain = p_domain and o.scope_key = p_scope_key
     and o.outcome in ('changed', 'unchanged', 'recovered') and o.content_sha256 is not null order by o.id desc limit 1;
  if p_outcome in ('changed', 'recovered') then
    if v_sha is null or nullif(p_detail->>'evidence_id', '') is null then raise exception 'INVALID_INPUT: a changed or recovered source needs its stored evidence and hash' using errcode = '22023'; end if;
    if v_sha = v_base then v_routed := 'UNCHANGED_EVIDENCE'; v_reason := 'same_hash_as_baseline';
    else v_routed := 'READY'; v_reason := p_outcome; end if;
  elsif p_outcome = 'unchanged' then
    if v_base is null then v_routed := 'CHANGES_UNAVAILABLE'; v_reason := 'no_comparable_baseline';
    elsif v_sha is distinct from v_base then v_routed := 'CHANGES_UNAVAILABLE'; v_reason := 'basis_mismatch';
    else v_routed := 'UNCHANGED_EVIDENCE'; v_reason := 'same_hash_as_baseline'; end if;
  elsif p_outcome in ('challenge', 'blocked') then v_routed := 'SOURCE_BLOCKED'; v_reason := p_outcome; v_sha := null;  -- never fingerprinted
  elsif p_outcome = 'soft_404' then v_routed := 'CHANGES_UNAVAILABLE'; v_reason := 'soft_404'; v_sha := null;
  elsif p_outcome = 'redirect' then v_routed := 'CHANGES_UNAVAILABLE'; v_reason := 'redirect_unverified'; v_sha := null;
  else v_routed := 'NO_URL_CRAWL_REQ'; v_reason := 'discovery_needed'; v_sha := null; end if;
  if v_routed in ('SOURCE_BLOCKED', 'CHANGES_UNAVAILABLE') then v_next := v_now + make_interval(days => v_days::int); end if;

  insert into pipeline.source_check_outcomes (entity_type, entity_id, domain, scope_key, outcome, routed, reason, field_mask, source_url, url_sha256, http_status,
                                              evidence_id, content_sha256, baseline_sha256, target_url, vendor_ref, next_probe_at, checked_at)
  values (p_entity_type, p_entity_id, p_domain, p_scope_key, p_outcome, v_routed, v_reason, v_mask, p_detail->>'source_url',
          case when p_detail ? 'source_url' then encode(sha256(convert_to(p_detail->>'source_url', 'UTF8')), 'hex') end,
          nullif(p_detail->>'http_status', '')::int, nullif(p_detail->>'evidence_id', '')::uuid, v_sha, v_base, p_detail->>'target_url',
          p_detail->>'vendor_ref', v_next, v_now)
  returning id into v_id;

  -- this actual outcome closes the key's open re-probe obligations (a late or duplicate completion changes nothing)
  update pipeline.source_probe_obligations o set completed_outcome_id = v_id, completed_at = v_now
   where o.entity_type = p_entity_type and o.entity_id = p_entity_id and o.domain = p_domain and o.scope_key = p_scope_key and o.completed_outcome_id is null;
  if v_next is not null then
    insert into pipeline.source_probe_obligations (outcome_id, entity_type, entity_id, domain, scope_key, routed, due_at)
    values (v_id, p_entity_type, p_entity_id, p_domain, p_scope_key, v_routed, v_next);
  end if;

  -- route the key's fields: held routes leave the ready set; READY clears the holds and marks the fields dirty for the existing evaluation
  if v_routed = 'SOURCE_BLOCKED' then
    update pipeline.entity_completeness c set source_blocked_mask = c.source_blocked_mask | v_mask, ready_mask = c.ready_mask & ~v_mask, updated_at = now()
     where c.entity_type = p_entity_type and c.entity_id = p_entity_id and c.domain = p_domain and c.scope_key = p_scope_key;
  elsif v_routed in ('CHANGES_UNAVAILABLE', 'NO_URL_CRAWL_REQ') then
    update pipeline.entity_completeness c set changes_unavailable_mask = c.changes_unavailable_mask | v_mask, ready_mask = c.ready_mask & ~v_mask, updated_at = now()
     where c.entity_type = p_entity_type and c.entity_id = p_entity_id and c.domain = p_domain and c.scope_key = p_scope_key;
  elsif v_routed = 'READY' then
    update pipeline.entity_completeness c set source_blocked_mask = c.source_blocked_mask & ~v_mask, changes_unavailable_mask = c.changes_unavailable_mask & ~v_mask, updated_at = now()
     where c.entity_type = p_entity_type and c.entity_id = p_entity_id and c.domain = p_domain and c.scope_key = p_scope_key;
    perform security.mdg_completeness_mark_v1(p_entity_type, p_entity_id, p_domain, e.scope_payload, e.country_id, e.target_mask, v_mask, 'source:' || p_outcome || ':' || v_id);
  else  -- UNCHANGED_EVIDENCE: an actual successful comparable check; the hold on these fields lifts, nothing is extracted
    update pipeline.entity_completeness c set source_blocked_mask = c.source_blocked_mask & ~v_mask, changes_unavailable_mask = c.changes_unavailable_mask & ~v_mask, updated_at = now()
     where c.entity_type = p_entity_type and c.entity_id = p_entity_id and c.domain = p_domain and c.scope_key = p_scope_key;
  end if;
  return jsonb_build_object('outcome_id', v_id, 'routed', v_routed, 'reason', v_reason, 'field_mask', v_mask, 'next_probe_at', v_next,
                            'discovery', v_routed = 'NO_URL_CRAWL_REQ', 'extract', v_routed = 'READY');
end $f$;
revoke all on function security.mdg_source_outcome_v1(text, uuid, text, text, text, jsonb, timestamptz) from public, anon, authenticated;

create or replace function security.mdg_source_probe_due_v1(p_limit integer default 50, p_now timestamptz default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_now timestamptz := coalesce(p_now, clock_timestamp()); v_claim uuid := gen_random_uuid(); v jsonb;
begin
  with due as (
    select o.outcome_id from pipeline.source_probe_obligations o
     where o.completed_outcome_id is null and o.due_at <= v_now
       and (o.claimed_at is null or o.claimed_at < v_now - interval '1 day')  -- fixed: a claimed probe that never reported is due again after a day
     order by o.due_at, o.outcome_id limit greatest(1, least(coalesce(p_limit, 50), 1000)) for update skip locked)  -- fixed: one call's ceiling
  update pipeline.source_probe_obligations o set claimed_at = v_now, claim_id = v_claim from due where o.outcome_id = due.outcome_id;
  select coalesce(jsonb_agg(jsonb_build_object('outcome_id', o.outcome_id, 'entity_type', o.entity_type, 'entity_id', o.entity_id, 'domain', o.domain,
                                               'scope_key', o.scope_key, 'routed', o.routed, 'due_at', o.due_at) order by o.due_at), '[]'::jsonb)
    into v from pipeline.source_probe_obligations o where o.claim_id = v_claim;
  return jsonb_build_object('claim_id', v_claim, 'items', v, 'observed_at', v_now);
end $f$;
revoke all on function security.mdg_source_probe_due_v1(integer, timestamptz) from public, anon, authenticated;

-- C22 finite burst
create table if not exists pipeline.mdg_bursts (
  id uuid primary key default gen_random_uuid(), domain text not null, country_id uuid,
  state text not null check (state in ('draining', 'steady')), watermark timestamptz not null, cohort_size integer not null,
  started_at timestamptz not null, max_until timestamptz not null, ended_at timestamptz, end_reason text, checkpoint jsonb, requested_by text
);
comment on table pipeline.mdg_bursts is 'CF-247 s1594 (GDAM C22): one finite burst over a cohort closed at its watermark; it ends drained or at mdg.burst_max_minutes and hands over to steady state with a checkpoint.';
create unique index if not exists mdg_bursts_one_draining on pipeline.mdg_bursts (domain, coalesce(country_id, '00000000-0000-0000-0000-000000000000'::uuid)) where state = 'draining';
alter table pipeline.mdg_bursts enable row level security;
revoke all on pipeline.mdg_bursts from public, anon, authenticated;

create table if not exists pipeline.mdg_burst_cohort (
  burst_id uuid not null references pipeline.mdg_bursts(id), entity_type text not null, entity_id uuid not null, domain text not null, scope_key text not null,
  start_revision bigint not null, state text not null default 'pending' check (state in ('pending', 'delivered', 'held', 'handed_over')),
  settled_at timestamptz, primary key (burst_id, entity_type, entity_id, domain, scope_key)
);
comment on table pipeline.mdg_burst_cohort is 'CF-247 s1594 (GDAM C22): the closed cohort of one burst; a key is delivered only when settled verified, held when locked, in Layer 4 or source-held, and handed over when the burst ends first.';
alter table pipeline.mdg_burst_cohort enable row level security;
revoke all on pipeline.mdg_burst_cohort from public, anon, authenticated;

create or replace function security.mdg_burst_start_v1(p_domain text, p_country uuid, p_requested_by text default null, p_now timestamptz default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_now timestamptz := coalesce(p_now, clock_timestamp()); v_id uuid := gen_random_uuid(); v_n int;
begin
  if exists (select 1 from pipeline.mdg_bursts b where b.domain = p_domain and b.country_id is not distinct from p_country and b.state = 'draining') then
    return jsonb_build_object('refused', 'a burst of this domain and country is draining');
  end if;
  insert into pipeline.mdg_bursts (id, domain, country_id, state, watermark, cohort_size, started_at, max_until, requested_by)
  values (v_id, p_domain, p_country, 'draining', v_now, 0, v_now, v_now + make_interval(mins => security.pipeline_num_v1('mdg.burst_max_minutes', 240)::int), p_requested_by);
  insert into pipeline.mdg_burst_cohort (burst_id, entity_type, entity_id, domain, scope_key, start_revision)
  select v_id, e.entity_type, e.entity_id, e.domain, e.scope_key, e.revision from pipeline.entity_completeness e
   where e.domain = p_domain and e.country_id is not distinct from p_country and (e.ready_mask <> 0 or e.dirty_mask <> 0) and e.updated_at <= v_now
   order by e.next_evaluate_at nulls last, e.entity_type, e.entity_id, e.scope_key
   limit security.pipeline_num_v1('mdg.burst_cohort_max', 5000)::int;
  get diagnostics v_n = row_count;
  update pipeline.mdg_bursts set cohort_size = v_n where id = v_id;
  return jsonb_build_object('burst_id', v_id, 'cohort', v_n, 'watermark', v_now);
end $f$;
revoke all on function security.mdg_burst_start_v1(text, uuid, text, timestamptz) from public, anon, authenticated;

create or replace function security.mdg_burst_step_v1(p_burst uuid, p_now timestamptz default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare b record; v_now timestamptz := coalesce(p_now, clock_timestamp()); v_left int; v_c jsonb;
begin
  select * into b from pipeline.mdg_bursts where id = p_burst for update;
  if not found then raise exception 'INVALID_INPUT: no burst' using errcode = '22023'; end if;
  if b.state = 'draining' then
    update pipeline.mdg_burst_cohort k set state = case when (e.locked_mask | e.l4_pending_mask | e.source_blocked_mask | e.changes_unavailable_mask) & e.target_mask <> 0 then 'held' else 'delivered' end,
                                           settled_at = v_now
      from pipeline.entity_completeness e
     where k.burst_id = p_burst and k.state = 'pending'
       and e.entity_type = k.entity_type and e.entity_id = k.entity_id and e.domain = k.domain and e.scope_key = k.scope_key
       and ((e.locked_mask | e.l4_pending_mask | e.source_blocked_mask | e.changes_unavailable_mask) & e.target_mask <> 0
            or (e.dirty_mask = 0 and e.ready_mask = 0 and e.verified_mask <> 0 and e.last_evaluated_revision >= k.start_revision));
    select count(*) into v_left from pipeline.mdg_burst_cohort where burst_id = p_burst and state = 'pending';
    if v_left = 0 or v_now >= b.max_until then
      update pipeline.mdg_burst_cohort set state = 'handed_over', settled_at = v_now where burst_id = p_burst and state = 'pending';
      select jsonb_build_object('watermark', b.watermark, 'cohort', b.cohort_size,
               'delivered', count(*) filter (where state = 'delivered'), 'held', count(*) filter (where state = 'held'),
               'handed_over', count(*) filter (where state = 'handed_over'),
               'arrived_after_watermark', (select count(*) from pipeline.entity_completeness e where e.domain = b.domain and e.country_id is not distinct from b.country_id
                                             and e.updated_at > b.watermark and (e.ready_mask <> 0 or e.dirty_mask <> 0)))
        into v_c from pipeline.mdg_burst_cohort where burst_id = p_burst;
      update pipeline.mdg_bursts set state = 'steady', ended_at = v_now, end_reason = case when v_left = 0 then 'drained' else 'max_minutes' end, checkpoint = v_c where id = p_burst;
    end if;
  end if;
  select jsonb_build_object('burst_id', b.id, 'state', x.state, 'end_reason', x.end_reason, 'checkpoint', x.checkpoint,
           'pending', (select count(*) from pipeline.mdg_burst_cohort where burst_id = p_burst and state = 'pending'),
           'delivered', (select count(*) from pipeline.mdg_burst_cohort where burst_id = p_burst and state = 'delivered'),
           'held', (select count(*) from pipeline.mdg_burst_cohort where burst_id = p_burst and state = 'held'))
    into v_c from pipeline.mdg_bursts x where x.id = p_burst;
  return v_c;
end $f$;
revoke all on function security.mdg_burst_step_v1(uuid, timestamptz) from public, anon, authenticated;

-- C24 per-revision refresh
create table if not exists pipeline.refresh_revisions (
  course_id uuid not null, projection_contract text not null, scope_key text not null, input_revision bigint not null,
  state text not null default 'pending' check (state in ('pending', 'acknowledged')), manifest_sha256 text,
  requested_at timestamptz not null default now(), acknowledged_at timestamptz,
  primary key (course_id, projection_contract, scope_key, input_revision)
);
comment on table pipeline.refresh_revisions is 'CF-247 s1594 (GDAM C24): each input revision of a (course, projection, scope) keeps its own pending or acknowledged state; no global highest-id acknowledgement.';
alter table pipeline.refresh_revisions enable row level security;
revoke all on pipeline.refresh_revisions from public, anon, authenticated;

create table if not exists pipeline.refresh_manifests (
  manifest_sha256 text primary key, course_id uuid not null, projection_contract text not null, scope_key text not null, input_revision bigint not null,
  body jsonb not null, withdrawn boolean not null default false, created_at timestamptz not null default now()
);
comment on table pipeline.refresh_manifests is 'CF-247 s1594 (GDAM C24): immutable manifests, one per acknowledged revision (a withdrawal has its own); never updated or deleted.';
alter table pipeline.refresh_manifests enable row level security;
revoke all on pipeline.refresh_manifests from public, anon, authenticated;
create or replace trigger refresh_manifests_immutable before update or delete on pipeline.refresh_manifests for each row execute function security.mdg_immutable_trg_v1();

create table if not exists pipeline.refresh_heads (
  course_id uuid not null, projection_contract text not null, scope_key text not null,
  head_revision bigint not null, generation bigint not null, manifest_sha256 text not null, withdrawn boolean not null default false, updated_at timestamptz not null default now(),
  primary key (course_id, projection_contract, scope_key)
);
comment on table pipeline.refresh_heads is 'CF-247 s1594 (GDAM C24): the authoritative publication head per (course, projection, scope); moves forward only under a generation compare-and-set.';
alter table pipeline.refresh_heads enable row level security;
revoke all on pipeline.refresh_heads from public, anon, authenticated;

create or replace function security.refresh_revision_request_v1(p_course uuid, p_contract text, p_scope text, p_revision bigint)
returns boolean language plpgsql security definer set search_path to '' as $f$
declare v_n int;
begin
  insert into pipeline.refresh_revisions (course_id, projection_contract, scope_key, input_revision) values (p_course, p_contract, p_scope, p_revision)
  on conflict do nothing;
  get diagnostics v_n = row_count;
  return v_n = 1;
end $f$;
revoke all on function security.refresh_revision_request_v1(uuid, text, text, bigint) from public, anon, authenticated;

create or replace function security.refresh_revision_ack_v1(p_course uuid, p_contract text, p_scope text, p_revision bigint, p_manifest jsonb, p_expected_generation bigint)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_sha text; r record; h record; v_head text;
begin
  select * into r from pipeline.refresh_revisions where course_id = p_course and projection_contract = p_contract and scope_key = p_scope and input_revision = p_revision for update;
  if not found then return jsonb_build_object('acknowledged', false, 'code', 'UNKNOWN_REVISION'); end if;
  if r.state = 'acknowledged' then return jsonb_build_object('acknowledged', false, 'code', 'ALREADY_ACKNOWLEDGED', 'manifest_sha256', r.manifest_sha256); end if;
  v_sha := encode(sha256(convert_to(jsonb_build_object('course', p_course, 'contract', p_contract, 'scope', p_scope, 'revision', p_revision, 'body', p_manifest)::text, 'UTF8')), 'hex');
  insert into pipeline.refresh_manifests (manifest_sha256, course_id, projection_contract, scope_key, input_revision, body)
  values (v_sha, p_course, p_contract, p_scope, p_revision, p_manifest) on conflict do nothing;
  update pipeline.refresh_revisions set state = 'acknowledged', manifest_sha256 = v_sha, acknowledged_at = now()
   where course_id = p_course and projection_contract = p_contract and scope_key = p_scope and input_revision = p_revision;
  select * into h from pipeline.refresh_heads where course_id = p_course and projection_contract = p_contract and scope_key = p_scope for update;
  if not found then
    insert into pipeline.refresh_heads (course_id, projection_contract, scope_key, head_revision, generation, manifest_sha256)
    values (p_course, p_contract, p_scope, p_revision, 1, v_sha);
    v_head := 'advanced';
  elsif p_revision > h.head_revision and h.generation = p_expected_generation and not h.withdrawn then
    update pipeline.refresh_heads set head_revision = p_revision, generation = h.generation + 1, manifest_sha256 = v_sha, updated_at = now()
     where course_id = p_course and projection_contract = p_contract and scope_key = p_scope;
    v_head := 'advanced';
  else
    v_head := case when h.withdrawn then 'held_withdrawn' when p_revision <= h.head_revision then 'late_kept_out' else 'generation_mismatch' end;
  end if;
  return jsonb_build_object('acknowledged', true, 'manifest_sha256', v_sha, 'head', v_head,
                            'pending_below', (select count(*) from pipeline.refresh_revisions where course_id = p_course and projection_contract = p_contract
                                                 and scope_key = p_scope and state = 'pending' and input_revision < p_revision));
end $f$;
revoke all on function security.refresh_revision_ack_v1(uuid, text, text, bigint, jsonb, bigint) from public, anon, authenticated;

create or replace function security.refresh_withdraw_v1(p_course uuid, p_contract text, p_scope text, p_reason text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare h record; v_rev bigint; v_sha text;
begin
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a withdrawal needs a reason' using errcode = '22023'; end if;
  select * into h from pipeline.refresh_heads where course_id = p_course and projection_contract = p_contract and scope_key = p_scope for update;
  v_rev := greatest(coalesce(h.head_revision, 0), coalesce((select max(input_revision) from pipeline.refresh_revisions where course_id = p_course
                     and projection_contract = p_contract and scope_key = p_scope), 0)) + 1;
  v_sha := encode(sha256(convert_to(jsonb_build_object('course', p_course, 'contract', p_contract, 'scope', p_scope, 'revision', v_rev, 'withdrawn', true, 'reason', p_reason)::text, 'UTF8')), 'hex');
  insert into pipeline.refresh_revisions (course_id, projection_contract, scope_key, input_revision, state, manifest_sha256, acknowledged_at)
  values (p_course, p_contract, p_scope, v_rev, 'acknowledged', v_sha, now());
  insert into pipeline.refresh_manifests (manifest_sha256, course_id, projection_contract, scope_key, input_revision, body, withdrawn)
  values (v_sha, p_course, p_contract, p_scope, v_rev, jsonb_build_object('withdrawn', true, 'reason', p_reason), true);
  insert into pipeline.refresh_heads as x (course_id, projection_contract, scope_key, head_revision, generation, manifest_sha256, withdrawn)
  values (p_course, p_contract, p_scope, v_rev, 1, v_sha, true)
  on conflict (course_id, projection_contract, scope_key) do update set head_revision = excluded.head_revision, generation = x.generation + 1,
     manifest_sha256 = excluded.manifest_sha256, withdrawn = true, updated_at = now();
  return jsonb_build_object('withdrawn', true, 'revision', v_rev, 'manifest_sha256', v_sha);
end $f$;
revoke all on function security.refresh_withdraw_v1(uuid, text, text, text) from public, anon, authenticated;

create or replace function security.refresh_public_head_v1(p_course uuid, p_contract text, p_scope text)
returns jsonb language sql stable security definer set search_path to '' as $f$
  select coalesce((select jsonb_build_object('authority', 'server', 'head_revision', h.head_revision, 'generation', h.generation,
                                             'manifest_sha256', case when h.withdrawn then null else h.manifest_sha256 end, 'withdrawn', h.withdrawn)
                     from pipeline.refresh_heads h where h.course_id = p_course and h.projection_contract = p_contract and h.scope_key = p_scope),
                  jsonb_build_object('authority', 'server', 'head_revision', null, 'withdrawn', false))
$f$;
revoke all on function security.refresh_public_head_v1(uuid, text, text) from public, anon, authenticated;
