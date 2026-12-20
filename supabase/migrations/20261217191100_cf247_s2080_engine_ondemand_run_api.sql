-- CF-247 s2080 Engine-OnDemandRunAPI (named by the Platform Admin, 20 Dec 2026 12:48 AEDT: "there should be route in calling the OnDemand, it can be used
-- by chats without opening the browser"; COORD-S1 releases 65 and 66 item 5; design 2026-12-20/V743-ONDEMAND-RUN-DESIGN-AMENDMENT.md, Amendment A).
--   * pipeline.api_versions: the on-demand run API is registered as its own (platform, version): ondemand v1 at edge function ondemand-run, keys in
--     private.api_keys (s935: one key per consumer and version; a new version's key starts Not issued).
--   * pipeline.ondemand_api_actors (new): for each lane key, the lane, the actor the key names (a Pipeline Operator account, so only stored-only steps
--     run) and the name of the Supabase Vault secret that keeps the key for the GitHub request route. The key's value is never stored here.
--   * security.ondemand_api_key_issue_v1(lane, actor) (new): issues a lane's key: a random token, its sha-256 in private.api_keys, the token itself in
--     Supabase Vault under ondemand_api_key_<lane>; returns where it is kept, never the value. Platform Admin or the database owner only.
--   * security.ondemand_api_v1(key, action, body) and its service-role entry point public.ondemand_api_v1 (new): run, preview and status for a signed
--     key. It acts as the key's actor and calls the same server functions as the Run now screen (public.admin_ondemand_run_v1 and
--     public.admin_ondemand_requests_v1), so the gates are the same: stored-only steps only, no reason, per-field results (s2078). A key sees only its
--     own requests.
-- Generic: no catalogue value. G3 untouched (a new version beside the frozen ones). No setting changed. Nothing dropped or deleted. Spend: none.
-- The key's platform needs the private.api_keys platform check widened by 'ondemand': a constraint replace is a paste file (admin docs/paste/
-- PASTE-S2080-ONDEMAND-KEY-PLATFORM.sql); until it has run, issuing a key stops with that reason and the API answers 401 to every call.
-- Replaces: nothing (on demand had no API route)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2080-engine-ondemand-run-api-contract.spec.mjs. Rolled-back proof: supabase/tests/s2080_engine_ondemand_run_api.sql.

set local lock_timeout = '5s';  -- fixed: lock wait for the table and the register row

insert into pipeline.api_versions (platform, api_version, endpoint, key_store, frozen, status, label, note, sort)
values ('ondemand', 'v1', 'ondemand-run', 'private.api_keys', false, 'active', 'On-demand run API v1',
        'Chats start and read stored-only on-demand runs; one key per lane (Engine-OnDemandRunAPI).', 70)
on conflict (platform, api_version, endpoint) do nothing;

create table if not exists pipeline.ondemand_api_actors (
  key_name text primary key,
  lane text not null unique check (lane ~ '^[a-z][a-z0-9_]{1,40}$'),
  actor_user_id uuid not null,
  vault_secret_name text not null unique,
  enabled boolean not null default true,
  created_at timestamptz not null default now(),
  created_by text not null default current_user,
  note text
);
comment on table pipeline.ondemand_api_actors is
  'CF-247 s2080 Engine-OnDemandRunAPI: each on-demand API lane key, the lane, the actor it acts as (a Pipeline Operator account) and the Supabase Vault secret name that keeps the key for the GitHub request route. Never the key value.';
alter table pipeline.ondemand_api_actors enable row level security;
revoke all on table pipeline.ondemand_api_actors from public, anon, authenticated;

create or replace function security.ondemand_api_key_issue_v1(p_lane text, p_actor uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2080: issue one lane's on-demand API key; the value goes to Supabase Vault only and is never returned
declare v_lane text := lower(btrim(coalesce(p_lane, ''))); v_key text; v_secret text; v_token text; v_rank int;
begin
  if current_user <> 'postgres' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: Platform Admin or the database owner
    raise exception 'Platform Admin required' using errcode = '42501';
  end if;
  if v_lane !~ '^[a-z][a-z0-9_]{1,40}$' then raise exception 'INVALID_INPUT: lane must be lower-case letters, digits or underscore' using errcode = '22023'; end if;
  select coalesce(max(coalesce(r.access_rank, r.rank)), 0) into v_rank from security.user_roles ur join security.roles r on r.code = ur.role_code
   where ur.user_id = p_actor and r.status = 'active' and (ur.expires_at is null or ur.expires_at > now());
  if v_rank not between 4 and 5 then  -- fixed: a lane acts as a Pipeline Operator account, so only stored-only steps run (s2076)
    raise exception 'INVALID_INPUT: the actor must be a Pipeline Operator account (rank 4 or 5), found rank %', v_rank using errcode = '22023';
  end if;
  v_key := 'ondemand-v1-' || v_lane; v_secret := 'ondemand_api_key_' || v_lane;
  if exists (select 1 from private.api_keys k where k.key_name = v_key) or exists (select 1 from pipeline.ondemand_api_actors a where a.lane = v_lane) then
    raise exception 'INVALID_INPUT: lane % already has a key (rotate it instead)', v_lane using errcode = '22023';
  end if;
  if (select pg_get_constraintdef(c.oid) from pg_constraint c where c.conrelid = 'private.api_keys'::regclass and c.conname = 'api_keys_platform_check') !~ '''ondemand''' then
    raise exception 'INVALID_INPUT: the key platform check does not allow ondemand yet (admin docs/paste/PASTE-S2080-ONDEMAND-KEY-PLATFORM.sql)' using errcode = '22023';
  end if;
  v_token := encode(extensions.gen_random_bytes(32), 'hex');  -- fixed: 256-bit key
  insert into private.api_keys (key_name, platform, api_version, consumer, token_sha256, enabled, note)
  values (v_key, 'ondemand', 'v1', v_lane, encode(extensions.digest(v_token, 'sha256'), 'hex'), true, 'CF-247 s2080 on-demand lane key; value in Supabase Vault ' || v_secret);
  perform vault.create_secret(v_token, v_secret, 'CF-247 s2080 on-demand API key for lane ' || v_lane || ' (GitHub request route)', null);
  v_token := null;
  insert into pipeline.ondemand_api_actors (key_name, lane, actor_user_id, vault_secret_name) values (v_key, v_lane, p_actor, v_secret);
  return jsonb_build_object('key_name', v_key, 'lane', v_lane, 'actor', p_actor, 'kept_in', 'Supabase Vault secret ' || v_secret, 'platform', 'ondemand', 'api_version', 'v1');
end $function$;
comment on function security.ondemand_api_key_issue_v1(text, uuid) is
  'CF-247 s2080: issues one lane''s on-demand API key (sha-256 in private.api_keys, value in Supabase Vault ondemand_api_key_<lane>); returns where it is kept, never the value.';
revoke all on function security.ondemand_api_key_issue_v1(text, uuid) from public, anon, authenticated;

create or replace function security.ondemand_api_v1(p_key_name text, p_action text, p_body jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2080: the on-demand run API for a signed lane key: run, preview or status, as the key's actor, through the Run now server functions
declare a pipeline.ondemand_api_actors; v_ids uuid[]; v_steps text[]; v_bad text[]; v jsonb; r jsonb; v_req uuid;
        v_stored constant text[] := array['read', 'admit', 'validate', 'publish', 'report'];  -- fixed: the stored-pages-only steps (s2076)
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into a from pipeline.ondemand_api_actors x where x.key_name = split_part(coalesce(p_key_name, ''), '#', 1) and x.enabled;
  if a.key_name is null then raise exception 'not an on-demand lane key' using errcode = '42501'; end if;
  -- act as the key's actor for the rest of this transaction: the screen's own rank and actor checks apply
  perform set_config('request.jwt.claims', jsonb_build_object('sub', a.actor_user_id, 'role', 'authenticated', 'ondemand_lane', a.lane)::text, true);
  perform set_config('request.jwt.claim.sub', a.actor_user_id::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  if p_action in ('run', 'preview') then
    if jsonb_typeof(p_body->'universities') <> 'array' or jsonb_array_length(p_body->'universities') = 0 then
      raise exception 'INVALID_INPUT: universities must be a list of provider ids' using errcode = '22023'; end if;
    if exists (select 1 from jsonb_array_elements(p_body->'universities') x where jsonb_typeof(x) <> 'string' or not pg_input_is_valid(x #>> '{}', 'uuid')) then
      raise exception 'INVALID_INPUT: each university is a provider id (uuid)' using errcode = '22023'; end if;
    v_ids := array(select distinct (x #>> '{}')::uuid from jsonb_array_elements(p_body->'universities') x);
    if exists (select 1 from unnest(v_ids) i where not exists (select 1 from catalogue.providers p where p.id = i)) then
      raise exception 'INVALID_INPUT: a university is not a known provider' using errcode = '22023'; end if;
    if p_body ? 'steps' and jsonb_typeof(p_body->'steps') = 'array' and jsonb_array_length(p_body->'steps') > 0 then
      v_steps := array(select x #>> '{}' from jsonb_array_elements(p_body->'steps') x);
    else
      v_steps := array['read', 'admit', 'validate', 'publish'];  -- fixed: the default stored-only run (the server adds report)
    end if;
    v_bad := array(select s from unnest(v_steps) s where not s = any (v_stored));
    if cardinality(v_bad) > 0 then
      raise exception 'INVALID_INPUT: the API runs stored-only steps (read, admit, validate, publish, report); refused: %', array_to_string(v_bad, ', ') using errcode = '22023'; end if;
    v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', to_jsonb(v_ids)), v_steps, p_action);
    return jsonb_build_object('lane', a.lane, 'action', p_action) || v;
  elsif p_action = 'status' then
    if not pg_input_is_valid(p_body->>'request', 'uuid') then raise exception 'INVALID_INPUT: request must be a request id' using errcode = '22023'; end if;
    v_req := (p_body->>'request')::uuid;
    if not exists (select 1 from pipeline.ondemand_requests q where q.id = v_req and q.requested_by = a.actor_user_id) then
      return jsonb_build_object('lane', a.lane, 'action', 'status', 'request', v_req, 'found', false);
    end if;
    r := public.admin_ondemand_requests_v1(v_req)->'requests'->0;
    return jsonb_build_object('lane', a.lane, 'action', 'status', 'found', true, 'request', r->'request', 'state', r->'state',
      'requested_at', r->'requested_at', 'closed_at', r->'closed_at', 'steps', r->'steps', 'route', r->'route',
      'universities', case when jsonb_typeof(r->'result'->'universities') = 'array' then r->'result'->'universities' else r->'by_university' end,
      'runs', (select coalesce(jsonb_agg(jsonb_build_object('run_id', x->'run_id', 'provider_id', x->'provider_id', 'state', x->'state', 'stage', x->'stage', 'last_step', x->'last_step')), '[]'::jsonb)
                 from jsonb_array_elements(case when jsonb_typeof(r->'runs') = 'array' then r->'runs' else '[]'::jsonb end) x),
      'settled', r->'result' is not null and jsonb_typeof(r->'result') = 'object');
  end if;
  raise exception 'INVALID_INPUT: action must be run, preview or status' using errcode = '22023';
end $function$;
comment on function security.ondemand_api_v1(text, text, jsonb) is
  'CF-247 s2080 Engine-OnDemandRunAPI: run, preview or status for a signed lane key, as the key''s actor, through public.admin_ondemand_run_v1 and public.admin_ondemand_requests_v1; stored-only steps only.';
revoke all on function security.ondemand_api_v1(text, text, jsonb) from public, anon, authenticated;

create or replace function public.ondemand_api_v1(p_key_name text, p_action text, p_body jsonb)
returns jsonb
language sql
security definer
set search_path to ''
as $function$ select security.ondemand_api_v1(p_key_name, p_action, p_body) $function$;
comment on function public.ondemand_api_v1(text, text, jsonb) is
  'CF-247 s2080: the exposed entry point for security.ondemand_api_v1, so the ondemand-run edge function reaches it through the API gateway (s951). Service role only.';
revoke all on function public.ondemand_api_v1(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.ondemand_api_v1(text, text, jsonb) to service_role;
