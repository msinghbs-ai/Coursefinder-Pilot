-- CF-247 s1622 (S2-Dev-B, 5 Dec 2026, Chat B; COORD-20261204-120 PR-E; rulings C25, C45, D43): service identities behind C25, switched off.
--   C25: "Service identities allow unattended writes only after the validator has passed a live qualification." D43: one scoped identity per
--   pilot lane and one for Build, each limited to its own fields and functions, with independent validation. C45 (COORD-20261205-007): hashed-token
--   capabilities in s1622's own table, and a C25 gate inside the service entry.
--   (a) pipeline.service_capabilities: one row per issued token: its sha-256 only (the token is never stored), lane, kind (pilot_lane or build),
--       the operations and tables it may write, expiry, rotation and revocation. One current identity per lane (unique index).
--   (b) pipeline.service_operations: what an identity may ask the entry to do. Seeded with the validator's batch and recheck runs only, each with
--       the tables it writes; a lane write path joins later as its own row and wrapper, never by naming an arbitrary function.
--   (c) security.pilot_write_service_gate_v1: the C25 decision, pure and in this order: unknown identity, revoked, expired, unknown operation,
--       operation out of the identity's scope, tables out of scope, validator.unattended_writes off, no passed live qualification of the validator
--       as it is now (s1621's md5 of its functions, configuration and settings). Anything else is refused; only all eight pass is ALLOWED.
--   (d) security.pilot_write_service_entry_v1(token, operation, limit): finds the identity by the token's sha-256, applies the gate, and only then
--       starts the s1621 run; every call, allowed or refused, is logged in pipeline.service_entry_log (append-only, no token).
--   (e) security.service_capability_issue_v1 / _rotate_v1 / _revoke_v1: the Platform Admin's tools (a token is shown once, at issue or rotation).
--       Not called by this migration: no token is issued.
--   (f) security.pilot_write_service_selftest_v1(): the C45 test list against the live entry in a sub-transaction that is always rolled back.
--   Shipped off: validator.unattended_writes 0, no capability, no grant to any role (execute owner-only, so the s1620/s1621 functions and this entry
--   are reachable by no service role), no cron or job. Attended use (the owner calling s1620/s1621 directly) is unchanged. Deploying activates nothing.
-- Replaces: nothing (new objects only).
-- Retires: nothing.
-- No s1620/s1621 function is replaced (both checked against their rehearsed md5 first). security.mdg_capability_check_v1 (Chat A) is not used:
-- its certificates are per country and lane of the controller, not per write lane. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if to_regclass('pipeline.pilot_write_validator_qualifications') is null then raise exception 's1622 pre-check: s1621 is not deployed'; end if;
  if md5(pg_get_functiondef('security.pilot_write_validator_run_v1(text,integer)'::regprocedure)) <> '7571ceef75258a842878fa7bb2d7311b' then
    raise exception 's1622 pre-check: security.pilot_write_validator_run_v1 is not the s1621 definition'; end if;
  if md5(pg_get_functiondef('security.pilot_write_validator_md5_v1()'::regprocedure)) <> '7628fbe583d3a9e46311777cea008fb8' then
    raise exception 's1622 pre-check: security.pilot_write_validator_md5_v1 is not the s1621 definition'; end if;
  if to_regclass('pipeline.service_capabilities') is not null then raise exception 's1622 pre-check: pipeline.service_capabilities already exists'; end if;
end $pre$;

-- (b) operations
create table pipeline.service_operations (
  operation text primary key check (operation ~ '^[a-z_]+\.[a-z_]+$'),
  validator_kind text not null check (validator_kind in ('batch', 'recheck')),
  writes_tables text[] not null check (cardinality(writes_tables) > 0),
  note text
);
comment on table pipeline.service_operations is 'CF-247 s1622: operations a service identity may ask security.pilot_write_service_entry_v1 to do, each with the tables it writes. Seeded with the validator batch and recheck runs only.';
alter table pipeline.service_operations enable row level security;
insert into pipeline.service_operations (operation, validator_kind, writes_tables, note) values
  ('validator.batch', 'batch', '{pipeline.pilot_write_outcomes,pipeline.pilot_write_validator_runs}', 's1620 batch through the s1621 run'),
  ('validator.recheck', 'recheck', '{pipeline.pilot_write_outcomes,pipeline.pilot_write_validator_runs}', 's1621 recheck run');

-- (a) capabilities
create table pipeline.service_capabilities (
  id uuid primary key default gen_random_uuid(),
  token_sha256 text not null unique check (token_sha256 ~ '^[0-9a-f]{64}$'),
  lane text not null check (lane ~ '^[a-z0-9][a-z0-9_-]{1,40}$'),
  identity_kind text not null check (identity_kind in ('pilot_lane', 'build')),
  operations text[] not null check (cardinality(operations) > 0),
  tables text[] not null check (cardinality(tables) > 0),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  revoke_reason text,
  superseded_by uuid references pipeline.service_capabilities (id) deferrable initially deferred,
  rotated_from uuid references pipeline.service_capabilities (id),
  issued_by text not null default session_user,
  issued_at timestamptz not null default now(),
  issue_reason text not null check (length(btrim(issue_reason)) > 0),
  uses integer not null default 0,
  last_used_at timestamptz
);
comment on table pipeline.service_capabilities is 'CF-247 s1622 (C25, C45, D43): service identities as hashed-token capabilities: the sha-256 of a random token (never the token), lane, kind, the operations and tables it may write, expiry, rotation and revocation. One current identity per lane.';
create unique index service_capabilities_one_per_lane on pipeline.service_capabilities (lane) where revoked_at is null and superseded_by is null;
alter table pipeline.service_capabilities enable row level security;

create table pipeline.service_entry_log (
  id bigint generated always as identity primary key,
  capability_id uuid references pipeline.service_capabilities (id),
  lane text,
  operation text,
  decision text not null check (decision in ('allowed', 'refused')),
  code text not null,
  qualification_id bigint,
  result jsonb not null default '{}',
  session_role text not null default session_user,
  at timestamptz not null default now()
);
comment on table pipeline.service_entry_log is 'CF-247 s1622: every call of security.pilot_write_service_entry_v1, allowed or refused, with the gate code. Append-only; never holds a token.';
create index service_entry_log_cap_idx on pipeline.service_entry_log (capability_id, id desc);
alter table pipeline.service_entry_log enable row level security;

create or replace function security.service_entry_log_append_only_v1()
 returns trigger
 language plpgsql
 set search_path to ''
as $function$
begin
  raise exception 'pipeline.service_entry_log is append-only (CF-247 s1622)';
end $function$;
create trigger service_entry_log_append_only before update or delete on pipeline.service_entry_log
  for each row execute function security.service_entry_log_append_only_v1();

create or replace function security.service_token_sha256_v1(p_token text)
 returns text
 language sql
 immutable
 strict
 set search_path to ''
as $function$
  select encode(sha256(convert_to(p_token, 'UTF8')), 'hex');
$function$;

-- (c) the C25 gate
create or replace function security.pilot_write_service_gate_v1(p_cap pipeline.service_capabilities, p_op pipeline.service_operations,
                                                                p_switch numeric, p_qualified boolean)
 returns jsonb
 language plpgsql
 stable
 set search_path to ''
as $function$
begin
  if p_cap.id is null then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_IDENTITY'); end if;
  if p_cap.revoked_at is not null then return jsonb_build_object('ok', false, 'code', 'REVOKED'); end if;
  if p_cap.expires_at <= now() then return jsonb_build_object('ok', false, 'code', 'EXPIRED'); end if;
  if p_op.operation is null then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_OPERATION'); end if;
  if not (p_op.operation = any (p_cap.operations)) then return jsonb_build_object('ok', false, 'code', 'OUT_OF_SCOPE_OPERATION'); end if;
  if not (p_op.writes_tables <@ p_cap.tables) then return jsonb_build_object('ok', false, 'code', 'OUT_OF_SCOPE_TABLES'); end if;
  if coalesce(p_switch, 0) < 1 then return jsonb_build_object('ok', false, 'code', 'UNATTENDED_WRITES_OFF'); end if;
  if not coalesce(p_qualified, false) then return jsonb_build_object('ok', false, 'code', 'NOT_QUALIFIED'); end if;
  return jsonb_build_object('ok', true, 'code', 'ALLOWED');
end $function$;

-- (d) the service entry
create or replace function security.pilot_write_service_entry_v1(p_token text, p_operation text, p_limit integer default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  c pipeline.service_capabilities%rowtype; o pipeline.service_operations%rowtype; g jsonb; v jsonb; v_q bigint; v_md5 text;
begin
  if p_token is null or length(p_token) < 32 then  -- fixed: a token is 64 hex characters; anything this short is not one
    insert into pipeline.service_entry_log (operation, decision, code) values (left(p_operation, 80), 'refused', 'MISSING_TOKEN');
    return jsonb_build_object('ok', false, 'code', 'MISSING_TOKEN');
  end if;
  select * into c from pipeline.service_capabilities x where x.token_sha256 = security.service_token_sha256_v1(p_token);
  select * into o from pipeline.service_operations x where x.operation = p_operation;
  v_md5 := security.pilot_write_validator_md5_v1();
  select q.id into v_q from pipeline.pilot_write_validator_qualifications q
   where q.validator_md5 = v_md5 and q.verdict = 'pass' order by q.id desc limit 1;
  g := security.pilot_write_service_gate_v1(c, o, security.pipeline_num_v1('validator.unattended_writes', 0), v_q is not null);
  if not (g->>'ok')::boolean then
    insert into pipeline.service_entry_log (capability_id, lane, operation, decision, code, qualification_id)
    values (c.id, c.lane, left(p_operation, 80), 'refused', g->>'code', v_q);
    return jsonb_build_object('ok', false, 'code', g->>'code', 'lane', c.lane);
  end if;
  v := security.pilot_write_validator_run_v1(o.validator_kind, p_limit);
  update pipeline.service_capabilities set uses = uses + 1, last_used_at = now() where id = c.id;
  insert into pipeline.service_entry_log (capability_id, lane, operation, decision, code, qualification_id, result)
  values (c.id, c.lane, o.operation, 'allowed', coalesce(v->>'code', v->>'state', 'ran'), v_q,
          jsonb_build_object('run', v->'run', 'state', v->'state', 'reconciled', v->'reconciled', 'validated', v->'validated', 'errors', v->'errors'));
  return jsonb_build_object('ok', true, 'code', 'ALLOWED', 'lane', c.lane, 'operation', o.operation, 'qualification_id', v_q, 'run', v);
end $function$;

-- (e) the Platform Admin's tools
create or replace function security.service_capability_issue_v1(p_lane text, p_kind text, p_operations text[], p_tables text[], p_hours integer, p_reason text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_token text; v_id uuid; v_exp timestamptz; v_max int := security.pipeline_num_v1('service_identity.capability_max_hours', 168)::int;
begin
  if coalesce(btrim(p_reason), '') = '' then return jsonb_build_object('ok', false, 'code', 'REASON_REQUIRED'); end if;
  if p_hours is null or p_hours < 1 or p_hours > v_max then return jsonb_build_object('ok', false, 'code', 'HOURS_OUT_OF_RANGE', 'max_hours', v_max); end if;
  if p_operations is null or cardinality(p_operations) = 0
     or exists (select 1 from unnest(p_operations) op where not exists (select 1 from pipeline.service_operations s where s.operation = op)) then
    return jsonb_build_object('ok', false, 'code', 'UNKNOWN_OPERATION'); end if;
  if exists (select 1 from pipeline.service_operations s where s.operation = any (p_operations) and not (s.writes_tables <@ coalesce(p_tables, '{}'))) then
    return jsonb_build_object('ok', false, 'code', 'SCOPE_INCONSISTENT'); end if;
  if exists (select 1 from pipeline.service_capabilities x where x.lane = p_lane and x.revoked_at is null and x.superseded_by is null) then
    return jsonb_build_object('ok', false, 'code', 'LANE_HAS_IDENTITY'); end if;
  v_token := encode(extensions.gen_random_bytes(32), 'hex');
  v_exp := now() + make_interval(hours => p_hours);
  insert into pipeline.service_capabilities (token_sha256, lane, identity_kind, operations, tables, expires_at, issue_reason)
  values (security.service_token_sha256_v1(v_token), p_lane, p_kind, p_operations, p_tables, v_exp, p_reason) returning id into v_id;
  return jsonb_build_object('ok', true, 'capability_id', v_id, 'lane', p_lane, 'expires_at', v_exp, 'token', v_token, 'note', 'shown once; store it as a secret');
end $function$;

create or replace function security.service_capability_rotate_v1(p_cap uuid, p_reason text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare c pipeline.service_capabilities%rowtype; v_token text; v_id uuid; v_exp timestamptz;
  v_ovl int := security.pipeline_num_v1('service_identity.rotate_overlap_hours', 2)::int;
  v_max int := security.pipeline_num_v1('service_identity.capability_max_hours', 168)::int;
begin
  if coalesce(btrim(p_reason), '') = '' then return jsonb_build_object('ok', false, 'code', 'REASON_REQUIRED'); end if;
  select * into c from pipeline.service_capabilities x where x.id = p_cap for update;
  if c.id is null or c.revoked_at is not null or c.expires_at <= now() then return jsonb_build_object('ok', false, 'code', 'CAPABILITY_INVALID'); end if;
  if c.superseded_by is not null then return jsonb_build_object('ok', false, 'code', 'ALREADY_ROTATED'); end if;
  v_token := encode(extensions.gen_random_bytes(32), 'hex');
  v_exp := now() + make_interval(hours => v_max);
  v_id := gen_random_uuid();
  -- the old capability stops being current first (the one-per-lane index), then the new one is added
  update pipeline.service_capabilities set expires_at = least(expires_at, now() + make_interval(hours => v_ovl)), superseded_by = v_id where id = c.id;
  insert into pipeline.service_capabilities (id, token_sha256, lane, identity_kind, operations, tables, expires_at, issue_reason, rotated_from)
  values (v_id, security.service_token_sha256_v1(v_token), c.lane, c.identity_kind, c.operations, c.tables, v_exp, p_reason, c.id);
  return jsonb_build_object('ok', true, 'capability_id', v_id, 'rotated_from', c.id, 'old_expires_at', least(c.expires_at, now() + make_interval(hours => v_ovl)),
                            'expires_at', v_exp, 'token', v_token, 'note', 'shown once; store it as a secret');
end $function$;

create or replace function security.service_capability_revoke_v1(p_cap uuid, p_reason text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_n int;
begin
  if coalesce(btrim(p_reason), '') = '' then return jsonb_build_object('ok', false, 'code', 'REASON_REQUIRED'); end if;
  update pipeline.service_capabilities set revoked_at = now(), revoke_reason = p_reason where id = p_cap and revoked_at is null;
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok', v_n = 1, 'code', case when v_n = 1 then 'REVOKED' else 'NOT_FOUND_OR_ALREADY_REVOKED' end);
end $function$;

-- (f) self-test: the C45 test list, always rolled back
create or replace function security.pilot_write_service_selftest_v1()
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare
  res jsonb := '[]'::jsonb; v jsonb; v_pass int; v_total int; v_live_pass boolean; v_md5 text;
  t_a text; t_b text; t_r text; t_e text; t_n text; t_new text; c_a uuid; c_r uuid; c_e uuid;
  ca pipeline.service_capabilities%rowtype; op pipeline.service_operations%rowtype;
  c_tables constant text[] := '{pipeline.pilot_write_outcomes,pipeline.pilot_write_validator_runs}';
begin
  begin
    v_md5 := security.pilot_write_validator_md5_v1();
    v_live_pass := exists (select 1 from pipeline.pilot_write_validator_qualifications q where q.validator_md5 = v_md5 and q.verdict = 'pass');
    -- the switch starts off for the test, whatever it is live
    update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'validator.unattended_writes';

    v := security.service_capability_issue_v1('selftest-a', 'pilot_lane', '{validator.batch}', c_tables, 1, 's1622 selftest'); t_a := v->>'token'; c_a := (v->>'capability_id')::uuid;
    v := security.service_capability_issue_v1('selftest-b', 'build', '{validator.recheck}', c_tables, 1, 's1622 selftest'); t_b := v->>'token';
    v := security.service_capability_issue_v1('selftest-r', 'pilot_lane', '{validator.batch}', c_tables, 1, 's1622 selftest'); t_r := v->>'token'; c_r := (v->>'capability_id')::uuid;
    v := security.service_capability_revoke_v1(c_r, 's1622 selftest');
    v := security.service_capability_issue_v1('selftest-e', 'pilot_lane', '{validator.batch}', c_tables, 1, 's1622 selftest'); t_e := v->>'token'; c_e := (v->>'capability_id')::uuid;
    update pipeline.service_capabilities set expires_at = now() - interval '1 second' where id = c_e;  -- fixed: test fixture
    t_n := encode(extensions.gen_random_bytes(32), 'hex');
    insert into pipeline.service_capabilities (token_sha256, lane, identity_kind, operations, tables, expires_at, issue_reason)
    values (security.service_token_sha256_v1(t_n), 'selftest-n', 'pilot_lane', '{validator.batch}', '{catalogue.course_fees}', now() + interval '1 hour', 's1622 selftest');

    -- refused before anything runs
    v := security.pilot_write_service_entry_v1(null, 'validator.batch');
    res := res || jsonb_build_object('case', 'missing_token', 'expect', 'MISSING_TOKEN', 'got', v->>'code', 'pass', v->>'code' = 'MISSING_TOKEN');
    v := security.pilot_write_service_entry_v1(repeat('f', 64), 'validator.batch');
    res := res || jsonb_build_object('case', 'unknown_identity', 'expect', 'UNKNOWN_IDENTITY', 'got', v->>'code', 'pass', v->>'code' = 'UNKNOWN_IDENTITY');
    v := security.pilot_write_service_entry_v1(t_r, 'validator.batch');
    res := res || jsonb_build_object('case', 'revoked', 'expect', 'REVOKED', 'got', v->>'code', 'pass', v->>'code' = 'REVOKED');
    v := security.pilot_write_service_entry_v1(t_e, 'validator.batch');
    res := res || jsonb_build_object('case', 'expired', 'expect', 'EXPIRED', 'got', v->>'code', 'pass', v->>'code' = 'EXPIRED');
    v := security.pilot_write_service_entry_v1(t_a, 'validator.drop_everything');
    res := res || jsonb_build_object('case', 'unknown_operation', 'expect', 'UNKNOWN_OPERATION', 'got', v->>'code', 'pass', v->>'code' = 'UNKNOWN_OPERATION');
    v := security.pilot_write_service_entry_v1(t_a, 'validator.recheck');
    res := res || jsonb_build_object('case', 'boundary_lane_a_cannot_recheck', 'expect', 'OUT_OF_SCOPE_OPERATION', 'got', v->>'code', 'pass', v->>'code' = 'OUT_OF_SCOPE_OPERATION');
    v := security.pilot_write_service_entry_v1(t_b, 'validator.batch');
    res := res || jsonb_build_object('case', 'boundary_build_cannot_batch', 'expect', 'OUT_OF_SCOPE_OPERATION', 'got', v->>'code', 'pass', v->>'code' = 'OUT_OF_SCOPE_OPERATION');
    v := security.pilot_write_service_entry_v1(t_n, 'validator.batch');
    res := res || jsonb_build_object('case', 'out_of_scope_tables', 'expect', 'OUT_OF_SCOPE_TABLES', 'got', v->>'code', 'pass', v->>'code' = 'OUT_OF_SCOPE_TABLES');
    v := security.pilot_write_service_entry_v1(t_a, 'validator.batch');
    res := res || jsonb_build_object('case', 'switch_off_refuses', 'expect', 'UNATTENDED_WRITES_OFF', 'got', v->>'code', 'pass', v->>'code' = 'UNATTENDED_WRITES_OFF');

    -- the gate alone (always tested, whatever qualifications exist live)
    select * into ca from pipeline.service_capabilities where id = c_a;
    select * into op from pipeline.service_operations where operation = 'validator.batch';
    v := security.pilot_write_service_gate_v1(ca, op, 1, false);
    res := res || jsonb_build_object('case', 'gate_not_qualified', 'expect', 'NOT_QUALIFIED', 'got', v->>'code', 'pass', v->>'code' = 'NOT_QUALIFIED');
    v := security.pilot_write_service_gate_v1(ca, op, 0, true);
    res := res || jsonb_build_object('case', 'gate_switch_off_even_if_qualified', 'expect', 'UNATTENDED_WRITES_OFF', 'got', v->>'code', 'pass', v->>'code' = 'UNATTENDED_WRITES_OFF');
    v := security.pilot_write_service_gate_v1(ca, op, 1, true);
    res := res || jsonb_build_object('case', 'gate_allowed', 'expect', 'ALLOWED', 'got', v->>'code', 'pass', v->>'code' = 'ALLOWED');

    -- switch on (inside this rolled-back block only)
    update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'validator.unattended_writes';
    if not v_live_pass then
      v := security.pilot_write_service_entry_v1(t_a, 'validator.batch');
      res := res || jsonb_build_object('case', 'no_qualification_refused', 'expect', 'NOT_QUALIFIED', 'got', v->>'code', 'pass', v->>'code' = 'NOT_QUALIFIED');
      insert into pipeline.pilot_write_validator_qualifications (validator_md5, validator_version, cases, passed, failed, verdict, results)
      values (md5('s1622 selftest: another build'), 's1622 selftest', 1, 1, 0, 'pass', '[]');
      v := security.pilot_write_service_entry_v1(t_a, 'validator.batch');
      res := res || jsonb_build_object('case', 'unbound_qualification_refused', 'expect', 'NOT_QUALIFIED', 'got', v->>'code', 'pass', v->>'code' = 'NOT_QUALIFIED');
    end if;
    insert into pipeline.pilot_write_validator_qualifications (validator_md5, validator_version, cases, passed, failed, verdict, results)
    values (v_md5, 's1622 selftest', 1, 1, 0, 'pass', '[]');
    v := security.pilot_write_service_entry_v1(t_a, 'validator.batch', 3);
    res := res || jsonb_build_object('case', 'allowed_runs_the_validator', 'expect', 'ALLOWED and a reconciled run', 'got', coalesce(v->>'code', '') || '/' || coalesce(v->'run'->>'state', ''),
      'pass', v->>'code' = 'ALLOWED' and v->'run'->>'state' = 'done' and (v->'run'->>'reconciled')::boolean);
    res := res || jsonb_build_object('case', 'uses_counted', 'expect', '1', 'got', (select uses::text from pipeline.service_capabilities where id = c_a),
      'pass', (select uses from pipeline.service_capabilities where id = c_a) = 1);

    -- rotation: the old token works during the overlap, the new one works, a second rotation is refused
    v := security.service_capability_rotate_v1(c_a, 's1622 selftest'); t_new := v->>'token';
    v := security.pilot_write_service_entry_v1(t_a, 'validator.batch', 1);
    res := res || jsonb_build_object('case', 'rotated_old_token_in_overlap', 'expect', 'ALLOWED', 'got', v->>'code', 'pass', v->>'code' = 'ALLOWED');
    v := security.pilot_write_service_entry_v1(t_new, 'validator.batch', 1);
    res := res || jsonb_build_object('case', 'rotated_new_token', 'expect', 'ALLOWED', 'got', v->>'code', 'pass', v->>'code' = 'ALLOWED');
    v := security.service_capability_rotate_v1(c_a, 's1622 selftest');
    res := res || jsonb_build_object('case', 'second_rotation_refused', 'expect', 'ALREADY_ROTATED', 'got', v->>'code', 'pass', v->>'code' = 'ALREADY_ROTATED');
    v := security.service_capability_issue_v1('selftest-a', 'pilot_lane', '{validator.batch}', c_tables, 1, 's1622 selftest');
    res := res || jsonb_build_object('case', 'one_identity_per_lane', 'expect', 'LANE_HAS_IDENTITY', 'got', v->>'code', 'pass', v->>'code' = 'LANE_HAS_IDENTITY');
    v := security.service_capability_issue_v1('selftest-x', 'pilot_lane', '{validator.batch}', '{catalogue.course_fees}', 1, 's1622 selftest');
    res := res || jsonb_build_object('case', 'issue_scope_must_cover_operation', 'expect', 'SCOPE_INCONSISTENT', 'got', v->>'code', 'pass', v->>'code' = 'SCOPE_INCONSISTENT');

    -- attended use is unchanged: the owner runs the validator directly, the entry is not involved
    v := security.pilot_write_validator_run_v1('batch', 1);
    res := res || jsonb_build_object('case', 'attended_run_unchanged', 'expect', 'done', 'got', v->>'state', 'pass', v->>'state' = 'done');

    -- switch off again refuses every unattended call, qualification or not
    update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'validator.unattended_writes';
    v := security.pilot_write_service_entry_v1(t_new, 'validator.batch', 1);
    res := res || jsonb_build_object('case', 'switch_off_again_refuses', 'expect', 'UNATTENDED_WRITES_OFF', 'got', v->>'code', 'pass', v->>'code' = 'UNATTENDED_WRITES_OFF');

    -- the log holds every call and no token
    res := res || jsonb_build_object('case', 'calls_logged_without_tokens', 'expect', 'refusals and allowances logged; no token in any row',
      'got', (select count(*)::text from pipeline.service_entry_log where lane like 'selftest-%' or code = 'MISSING_TOKEN' or code = 'UNKNOWN_IDENTITY'),
      'pass', (select count(*) from pipeline.service_entry_log where decision = 'refused' and lane like 'selftest-%') >= 7
              and (select count(*) from pipeline.service_entry_log where decision = 'allowed' and lane like 'selftest-%') >= 3
              and not exists (select 1 from pipeline.service_entry_log l where l.result::text like '%' || t_a || '%' or l.result::text like '%' || t_new || '%'));

    raise exception using errcode = 'CFS22', message = 's1622 selftest rollback';
  exception
    when sqlstate 'CFS22' then null;
    when others then
      res := res || jsonb_build_object('case', 'selftest_error', 'expect', 'no error', 'got', sqlstate || ' ' || left(sqlerrm, 200), 'pass', false);
  end;
  if exists (select 1 from pipeline.service_capabilities where lane like 'selftest-%') then raise exception 's1622: selftest capabilities survived'; end if;
  v_total := jsonb_array_length(res);
  select count(*) into v_pass from jsonb_array_elements(res) c where (c->>'pass')::boolean;
  return jsonb_build_object('ok', true, 'cases', v_total, 'passed', v_pass, 'verdict', case when v_pass = v_total then 'pass' else 'fail' end,
                            'live_qualification_present', v_live_pass,
                            'failed_cases', (select coalesce(jsonb_agg(c), '[]'::jsonb) from jsonb_array_elements(res) c where not (c->>'pass')::boolean));
end $function$;

-- settings (G2); the switch ships off
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, min_value, max_value, sort, section, used_by, reason) values
  ('pipeline', 'validator.unattended_writes', 'Service identities: unattended writes',
   '1: a service identity with an active, in-scope capability may start validator runs through the service entry, once the validator as it is now has passed a live qualification (C25). 0: every unattended call is refused. Ships at 0.',
   'number', to_jsonb(0), 'switch', 0, 1, 1110, 'Job sizes', 'security.pilot_write_service_entry_v1 (s1622)', 'CF-247 s1622: rulings C25, C45; shipped off'),
  ('pipeline', 'service_identity.capability_max_hours', 'Service identities: longest capability',
   'The longest a service identity capability may be issued or rotated for.', 'number', to_jsonb(168), 'hours', 1, 2160, 1111,
   'Job sizes', 'security.service_capability_issue_v1, security.service_capability_rotate_v1 (s1622)', 'CF-247 s1622: ruling C45'),
  ('pipeline', 'service_identity.rotate_overlap_hours', 'Service identities: old token works after rotation for',
   'After a rotation the previous token keeps working for this long, so the caller can switch without a gap.', 'number', to_jsonb(2), 'hours', 0, 72, 1112,
   'Job sizes', 'security.service_capability_rotate_v1 (s1622)', 'CF-247 s1622: ruling C45')
on conflict do nothing;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('table', 'pipeline.service_capabilities', 'Operations', 'Security', 'Service identities as hashed-token capabilities (C25, C45, D43)', 'active', 's1622', 'COORD-20261204-120 PR-E'),
  ('table', 'pipeline.service_operations', 'Operations', 'Security', 'Operations a service identity may ask the service entry to do', 'active', 's1622', 'COORD-20261204-120 PR-E'),
  ('table', 'pipeline.service_entry_log', 'Operations', 'Security', 'Every service entry call, allowed or refused (append-only)', 'active', 's1622', 'COORD-20261204-120 PR-E'),
  ('function', 'security.pilot_write_service_entry_v1', 'Operations', 'Security', 'Service entry: C25 gate, then the validator run', 'active', 's1622', 'COORD-20261204-120 PR-E'),
  ('function', 'security.pilot_write_service_gate_v1', 'Operations', 'Security', 'The C25 decision for one service entry call', 'active', 's1622', 'COORD-20261204-120 PR-E'),
  ('function', 'security.service_capability_issue_v1', 'Operations', 'Security', 'Issue a service identity capability (token shown once)', 'active', 's1622', 'COORD-20261204-120 PR-E'),
  ('function', 'security.service_capability_rotate_v1', 'Operations', 'Security', 'Rotate a service identity capability with an overlap', 'active', 's1622', 'COORD-20261204-120 PR-E'),
  ('function', 'security.service_capability_revoke_v1', 'Operations', 'Security', 'Revoke a service identity capability', 'active', 's1622', 'COORD-20261204-120 PR-E'),
  ('function', 'security.pilot_write_service_selftest_v1', 'Operations', 'Security', 'C45 tests of the service entry (rolled back)', 'active', 's1622', 'COORD-20261204-120 PR-E')
on conflict (kind, name) do nothing;

-- execute: owner only; no grant to any role
revoke all on function security.service_entry_log_append_only_v1(), security.service_token_sha256_v1(text),
  security.pilot_write_service_gate_v1(pipeline.service_capabilities, pipeline.service_operations, numeric, boolean),
  security.pilot_write_service_entry_v1(text, text, integer),
  security.service_capability_issue_v1(text, text, text[], text[], integer, text), security.service_capability_rotate_v1(uuid, text),
  security.service_capability_revoke_v1(uuid, text), security.pilot_write_service_selftest_v1()
  from public, anon, authenticated, service_role;
revoke all on pipeline.service_capabilities, pipeline.service_operations, pipeline.service_entry_log from public, anon, authenticated, service_role;
