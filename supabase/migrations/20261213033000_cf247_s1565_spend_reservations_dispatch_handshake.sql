-- CF-247 s1565 (S1-Build, 3 Dec 2026). v7.1 item 3, wire the affected callers together (Platform Admin direction 13:15 AEDT, Stage 2, part B).
-- Replaces: public.svc_fc_spend(numeric, text, uuid, text) (live md5 d4669913ff1a3ca1f22e3866dbe1156e), replaced only on that definition: every spend
--           decision now takes one shared root lock first, so actual plus outstanding reservations plus the proposed spend is checked against each cap
--           in one order (C10).
-- Retires: an on-demand fetch that is not metered against the platform budget (lesson L39: about 1,800 AU5 pilot credits bypassed it on 3 Dec);
--          a governed dispatch with no prepared/confirmed receipt (design §4: a remote worker uses an idempotent prepared/confirmed handshake).
--
--   1. pipeline.spend_reservations: one row per logical paid request. security.spend_reserve_v1 reserves the worst case before the call, through the existing
--      spend rules (public.svc_fc_spend: month plan, directory sites, cost breakers, daily shares for scheduled work) and, for on-demand work, the request's
--      own credit cap and the daily on-demand allowance (firecrawl ondemand_credits_per_day), counting outstanding reservations; the reservation is the
--      usage row at the worst case, so every existing budget reading counts it. A repeat with the same key decides nothing twice (C09). security.spend_settle_v1
--      settles it once at the actual charge; an unknown charge stays reserved as uncertain and settles later, once (C10, C23).
--   2. pipeline.mdg_dispatch_receipts: the existing dispatcher's handshake for governed remote work. security.mdg_dispatch_prepare_v1 records a prepared
--      receipt with a one-time token (only its hash is kept) and refuses a second launch while one is prepared or confirmed and not yet stale (C15);
--      the worker confirms (public.svc_mdg_dispatch_confirm_v1) within the lease and finishes (public.svc_mdg_dispatch_finish_v1); a receipt not confirmed
--      within the lease, or confirmed and not finished within the maximum lifetime, is marked unconfirmed by the next prepare of that job (no extra scheduler).
-- Ad-hoc on-demand requests a person or a Claude session opens keep their 12 Nov 2026 rule (held only by account limits) on the existing path; the new
-- reservation path is what the OnDemand engine and other governed work use. No cron, job, dispatcher route or setting is switched on. Nothing dropped or deleted.

do $pre$
begin
  if position('s1565' in pg_get_functiondef('public.svc_fc_spend(numeric,text,uuid,text)'::regprocedure)) = 0
     and md5(pg_get_functiondef('public.svc_fc_spend(numeric,text,uuid,text)'::regprocedure)) <> 'd4669913ff1a3ca1f22e3866dbe1156e' then
    raise exception 's1565 pre-check: svc_fc_spend is not the expected definition (md5 %)', md5(pg_get_functiondef('public.svc_fc_spend(numeric,text,uuid,text)'::regprocedure));
  end if;
end $pre$;

-- 1. reservations
create table if not exists pipeline.spend_reservations (
  logical_key text primary key check (length(logical_key) between 8 and 300),
  vendor text not null default 'firecrawl' check (vendor = 'firecrawl'),
  purpose text not null,
  purpose_group text,
  provider_id uuid,
  url text,
  on_demand_request uuid,
  owner text,
  units_reserved numeric not null check (units_reserved >= 0),
  units_actual numeric check (units_actual >= 0),
  usage_id bigint,
  state text not null check (state in ('reserved', 'uncertain', 'settled', 'refused')),
  refusal text,
  day date not null default ((now() at time zone 'Australia/Melbourne')::date),  -- fixed: the platform day is Melbourne's
  reserved_at timestamptz not null default now(),
  settled_at timestamptz,
  outcome text
);
comment on table pipeline.spend_reservations is 'CF-247 s1565 (C10, L39): one row per logical paid request: the worst case reserved before the call (as the usage row), settled once at the actual charge; an unknown charge stays reserved as uncertain.';
create index if not exists spend_reservations_request_idx on pipeline.spend_reservations (on_demand_request) where on_demand_request is not null;
create index if not exists spend_reservations_open_idx on pipeline.spend_reservations (day) where state in ('reserved', 'uncertain');
alter table pipeline.spend_reservations enable row level security;

create or replace function security.spend_reserve_v1(p_key text, p_units numeric, p_purpose text, p_provider_id uuid, p_url text,
                                                    p_on_demand_request uuid default null, p_owner text default null)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare x pipeline.spend_reservations%rowtype; q pipeline.on_demand_requests%rowtype; v_today date := (now() at time zone 'Australia/Melbourne')::date;  -- fixed: the platform day
        v_used numeric; v_cap numeric; v_why text; v_ok boolean; v_usage bigint; v_before bigint;
begin
  if coalesce(p_units, -1) < 0 or coalesce(btrim(p_key), '') = '' or coalesce(btrim(p_purpose), '') = '' then
    raise exception 'INVALID_INPUT: key, purpose and units are required' using errcode = '22023';
  end if;
  select * into x from pipeline.spend_reservations r where r.logical_key = p_key;
  if found then  -- C09: the same logical request decides nothing twice
    return jsonb_build_object('reserved', x.state in ('reserved', 'uncertain', 'settled'), 'repeat', true, 'state', x.state, 'refusal', x.refusal, 'units', x.units_reserved);
  end if;
  perform pg_advisory_xact_lock(hashtext('fc_spend:root'));  -- C10: one order for every cap check (root, then the group lock inside svc_fc_spend)
  if p_on_demand_request is not null then
    select * into q from pipeline.on_demand_requests r where r.id = p_on_demand_request;
    if q.id is null or q.state is distinct from 'open' or q.expires_at <= now() then v_why := 'request_closed';
    else
      select coalesce(sum(coalesce(r.units_actual, r.units_reserved)), 0) into v_used from pipeline.spend_reservations r
       where r.on_demand_request = p_on_demand_request and r.state in ('reserved', 'uncertain', 'settled');
      v_cap := nullif(q.estimate->>'credit_cap', '')::numeric;
      if v_cap is not null and v_used + p_units > v_cap then v_why := 'request_cap'; end if;
      if v_why is null then
        select coalesce(sum(coalesce(r.units_actual, r.units_reserved)), 0) into v_used from pipeline.spend_reservations r
         where r.on_demand_request is not null and r.day = v_today and r.state in ('reserved', 'uncertain', 'settled');
        if v_used + p_units > security.fc_setting_num_v1('ondemand_credits_per_day', 4000) then v_why := 'ondemand_allowance'; end if;
      end if;
    end if;
  end if;
  if v_why is null then
    select max(u.id) into v_before from pipeline.coverage_vendor_usage u;  -- every spender holds the root lock, so a row above this one is ours
    v_ok := public.svc_fc_spend(p_units, p_purpose, p_provider_id, p_url);  -- every existing rule; records the worst case as the usage row
    if v_ok then
      select max(u.id) into v_usage from pipeline.coverage_vendor_usage u where u.id > coalesce(v_before, 0) and u.purpose = p_purpose
         and u.provider_id is not distinct from p_provider_id and u.url is not distinct from left(p_url, 500);
    else v_why := 'spend_rule'; end if;
  end if;
  insert into pipeline.spend_reservations (logical_key, purpose, purpose_group, provider_id, url, on_demand_request, owner, units_reserved, usage_id, state, refusal)
  values (p_key, p_purpose, security.fc_purpose_group_v1(p_purpose), p_provider_id, left(p_url, 500), p_on_demand_request, left(p_owner, 120), p_units, v_usage,
          case when v_why is null then 'reserved' else 'refused' end, v_why);
  return jsonb_build_object('reserved', v_why is null, 'repeat', false, 'state', case when v_why is null then 'reserved' else 'refused' end, 'refusal', v_why, 'units', p_units);
end $fn$;
revoke all on function security.spend_reserve_v1(text, numeric, text, uuid, text, uuid, text) from public, anon, authenticated;
comment on function security.spend_reserve_v1(text, numeric, text, uuid, text, uuid, text) is
  'CF-247 s1565 (C10, L39): reserve the worst case of one logical paid request before the call: existing spend rules, and for on-demand work the request cap and the daily on-demand allowance, all counting outstanding reservations.';

create or replace function security.spend_settle_v1(p_key text, p_actual numeric, p_outcome text) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
-- s1565: settle once at the actual charge; null actual = unknown (stays reserved as uncertain, C23); a second settle changes nothing
declare x pipeline.spend_reservations%rowtype;
begin
  select * into x from pipeline.spend_reservations r where r.logical_key = p_key for update;
  if x.logical_key is null then return jsonb_build_object('ok', false, 'code', 'NOT_FOUND'); end if;
  if x.state = 'settled' then return jsonb_build_object('ok', false, 'code', 'ALREADY_SETTLED', 'units_actual', x.units_actual); end if;
  if x.state = 'refused' then return jsonb_build_object('ok', false, 'code', 'REFUSED'); end if;
  if p_actual is null then
    update pipeline.spend_reservations set state = 'uncertain', outcome = left(p_outcome, 200) where logical_key = p_key;
    return jsonb_build_object('ok', true, 'state', 'uncertain', 'units_reserved', x.units_reserved);
  end if;
  if p_actual < 0 then raise exception 'INVALID_INPUT: actual units are not negative' using errcode = '22023'; end if;
  update pipeline.coverage_vendor_usage set units = p_actual where id = x.usage_id;
  update pipeline.spend_reservations set state = 'settled', units_actual = p_actual, settled_at = now(), outcome = left(p_outcome, 200) where logical_key = p_key;
  return jsonb_build_object('ok', true, 'state', 'settled', 'units_reserved', x.units_reserved, 'units_actual', p_actual);
end $fn$;
revoke all on function security.spend_settle_v1(text, numeric, text) from public, anon, authenticated;
comment on function security.spend_settle_v1(text, numeric, text) is 'CF-247 s1565 (C10, C23): settle a reservation once at the actual charge; an unknown charge stays reserved as uncertain until it is settled once.';

create or replace function public.svc_spend_reserve_v1(p_key text, p_units numeric, p_purpose text, p_provider_id uuid, p_url text,
                                                     p_on_demand_request uuid default null, p_owner text default null)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return security.spend_reserve_v1(p_key, p_units, p_purpose, p_provider_id, p_url, p_on_demand_request, p_owner);
end $fn$;
revoke all on function public.svc_spend_reserve_v1(text, numeric, text, uuid, text, uuid, text) from public, anon, authenticated;
grant execute on function public.svc_spend_reserve_v1(text, numeric, text, uuid, text, uuid, text) to service_role;
comment on function public.svc_spend_reserve_v1(text, numeric, text, uuid, text, uuid, text) is 'CF-247 s1565: worker entry point to security.spend_reserve_v1 (service role only).';

create or replace function public.svc_spend_settle_v1(p_key text, p_actual numeric, p_outcome text) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return security.spend_settle_v1(p_key, p_actual, p_outcome);
end $fn$;
revoke all on function public.svc_spend_settle_v1(text, numeric, text) from public, anon, authenticated;
grant execute on function public.svc_spend_settle_v1(text, numeric, text) to service_role;
comment on function public.svc_spend_settle_v1(text, numeric, text) is 'CF-247 s1565: worker entry point to security.spend_settle_v1 (service role only).';

-- the existing gate takes the same root lock first
do $sfs$
declare d text := pg_get_functiondef('public.svc_fc_spend(numeric,text,uuid,text)'::regprocedure); v text;
  o text := $o$  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;$o$;
begin
  if position('s1565' in d) > 0 then return; end if;
  if position(o in d) = 0 then raise exception 's1565: svc_fc_spend role check not found'; end if;
  v := replace(d, o, o || E'\n  perform pg_advisory_xact_lock(hashtext(''fc_spend:root''));  -- s1565 (C10): one root lock before any cap is read, then the group lock');
  execute v;
end $sfs$;

-- 2. dispatch handshake
create table if not exists pipeline.mdg_dispatch_receipts (
  id uuid primary key default gen_random_uuid(),
  job text not null,
  owner text not null,
  token_hash text not null,
  state text not null check (state in ('prepared', 'confirmed', 'done', 'failed', 'unconfirmed')),
  payload jsonb not null default '{}'::jsonb,
  prepared_at timestamptz not null default now(),
  confirmed_at timestamptz,
  finished_at timestamptz,
  outcome jsonb
);
comment on table pipeline.mdg_dispatch_receipts is 'CF-247 s1565: prepared/confirmed handshake of the existing dispatcher with a governed remote worker (one live launch per job; unconfirmed receipts are reconciled, never relaunched blindly).';
create index if not exists mdg_dispatch_receipts_open_idx on pipeline.mdg_dispatch_receipts (job, prepared_at) where state in ('prepared', 'confirmed');
alter table pipeline.mdg_dispatch_receipts enable row level security;

create or replace function security.mdg_dispatch_prepare_v1(p_job text, p_owner text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare v_token text := encode(extensions.gen_random_bytes(24), 'hex'); v_id uuid; v_open pipeline.mdg_dispatch_receipts%rowtype;
        v_lease int := security.pipeline_num_v1('mdg.lease_seconds', 120)::int; v_life int := security.pipeline_num_v1('mdg.lease_max_lifetime_seconds', 1800)::int;
begin
  if coalesce(btrim(p_job), '') = '' or coalesce(btrim(p_owner), '') = '' then raise exception 'INVALID_INPUT: job and owner are required' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtext('mdg:dispatch:' || p_job));
  -- reconcile this job's stale receipts first (no extra scheduler): not confirmed within the lease, or not finished within the maximum lifetime
  update pipeline.mdg_dispatch_receipts r set state = 'unconfirmed', finished_at = now(), outcome = jsonb_build_object('reconciled', r.state)
   where r.job = p_job and ((r.state = 'prepared' and r.prepared_at < now() - make_interval(secs => v_lease))
                         or (r.state = 'confirmed' and r.confirmed_at < now() - make_interval(secs => v_life)));
  select * into v_open from pipeline.mdg_dispatch_receipts r where r.job = p_job and r.state in ('prepared', 'confirmed') order by r.prepared_at desc limit 1;
  if v_open.id is not null then  -- C15: one live launch per job
    return jsonb_build_object('prepared', false, 'reason', 'in_flight', 'receipt_id', v_open.id, 'state', v_open.state);
  end if;
  insert into pipeline.mdg_dispatch_receipts (job, owner, token_hash, state, payload)
  values (p_job, left(p_owner, 120), encode(extensions.digest(v_token, 'sha256'), 'hex'), 'prepared', coalesce(p_payload, '{}'::jsonb))
  returning id into v_id;
  return jsonb_build_object('prepared', true, 'receipt_id', v_id, 'token', v_token, 'confirm_within_seconds', v_lease);
end $fn$;
revoke all on function security.mdg_dispatch_prepare_v1(text, text, jsonb) from public, anon, authenticated;
comment on function security.mdg_dispatch_prepare_v1(text, text, jsonb) is 'CF-247 s1565: prepare one governed remote launch (one-time token, hash kept); refuses a second launch of the same job while one is live (C15).';

create or replace function public.svc_mdg_dispatch_confirm_v1(p_receipt uuid, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare r pipeline.mdg_dispatch_receipts%rowtype;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into r from pipeline.mdg_dispatch_receipts x where x.id = p_receipt for update;
  if r.id is null or r.token_hash <> encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex') then return jsonb_build_object('ok', false, 'code', 'BAD_RECEIPT'); end if;
  if r.state <> 'prepared' or r.prepared_at < now() - make_interval(secs => security.pipeline_num_v1('mdg.lease_seconds', 120)::int) then
    return jsonb_build_object('ok', false, 'code', 'STALE_RECEIPT', 'state', r.state);
  end if;
  update pipeline.mdg_dispatch_receipts set state = 'confirmed', confirmed_at = now() where id = p_receipt;
  return jsonb_build_object('ok', true, 'job', r.job, 'owner', r.owner, 'payload', r.payload);
end $fn$;
revoke all on function public.svc_mdg_dispatch_confirm_v1(uuid, text) from public, anon, authenticated;
grant execute on function public.svc_mdg_dispatch_confirm_v1(uuid, text) to service_role;
comment on function public.svc_mdg_dispatch_confirm_v1(uuid, text) is 'CF-247 s1565: a governed worker confirms its launch within the lease (service role only).';

create or replace function public.svc_mdg_dispatch_finish_v1(p_receipt uuid, p_token text, p_ok boolean, p_outcome jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare r pipeline.mdg_dispatch_receipts%rowtype;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into r from pipeline.mdg_dispatch_receipts x where x.id = p_receipt for update;
  if r.id is null or r.token_hash <> encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex') then return jsonb_build_object('ok', false, 'code', 'BAD_RECEIPT'); end if;
  if r.state <> 'confirmed' then return jsonb_build_object('ok', false, 'code', 'STALE_RECEIPT', 'state', r.state); end if;
  update pipeline.mdg_dispatch_receipts set state = case when coalesce(p_ok, false) then 'done' else 'failed' end, finished_at = now(), outcome = p_outcome where id = p_receipt;
  return jsonb_build_object('ok', true, 'state', case when coalesce(p_ok, false) then 'done' else 'failed' end);
end $fn$;
revoke all on function public.svc_mdg_dispatch_finish_v1(uuid, text, boolean, jsonb) from public, anon, authenticated;
grant execute on function public.svc_mdg_dispatch_finish_v1(uuid, text, boolean, jsonb) to service_role;
comment on function public.svc_mdg_dispatch_finish_v1(uuid, text, boolean, jsonb) is 'CF-247 s1565: a governed worker finishes its confirmed launch once (service role only).';

do $post$
begin
  if position('s1565' in pg_get_functiondef('public.svc_fc_spend(numeric,text,uuid,text)'::regprocedure)) = 0 then raise exception 's1565 post-check: svc_fc_spend not replaced'; end if;
  if to_regclass('pipeline.spend_reservations') is null or to_regclass('pipeline.mdg_dispatch_receipts') is null then raise exception 's1565 post-check: tables missing'; end if;
  raise notice 's1565 post-check: svc_fc_spend md5 %', md5(pg_get_functiondef('public.svc_fc_spend(numeric,text,uuid,text)'::regprocedure));
end $post$;
