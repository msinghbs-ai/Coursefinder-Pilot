-- CF-247 s1398 (30 Nov 2026, S1-Build; DW-19.N1 release 1 under PC-20261130-NATIVE-GDAM, Platform Admin 11:02 and 11:40 AEDT; review
-- PC-20261130-1130-NATIVE-GDAM-REVIEW: "name prefix and caller-supplied by alone are not authentication; SECURITY DEFINER current_user is function
-- owner, not proof of calling module. Restrict entrypoints to existing internal roles and explicit authorised module/route mapping, prove
-- external/service/anon/auth spoof rejection and no native capability issuance").
-- The native identity boundary of governed data admission (GDAM). A native platform job (onboarding, L1 to L4) submits typed candidates without any
-- external producer, capability or package, through one entrypoint:
--   security.native_intake_submit_v1(module, batch, items). It accepts a call only when
--     1. the call does not come through the API (no request.jwt claims: PostgREST sets them for every anon, authenticated and service_role call);
--     2. the module is registered and enabled in pipeline.native_intake_modules, and the function that called the entrypoint is exactly the
--        module's registered function, read from the server's own call stack (GET DIAGNOSTICS PG_CONTEXT), not from anything the caller states;
--     3. that function is a SECURITY DEFINER function in schema security that no client role (anon, authenticated, service_role) may execute;
--     4. every item's domain is one the module is registered for.
--   It then calls the existing security.structured_intake_submit_v1 with the module key as the submitter. Proof checks, the stored-copy quote
--   verification, the domain writers, manual locks, Layer 4 holds, edition, applicability and the gdam-<submitter>-* provenance are unchanged.
-- Closed routes:
--   - security.structured_intake_submit_v1 refuses a native-* submitter unless its caller (call stack) is security.native_intake_submit_v1;
--   - admin_data_intake_capability_issue_v2 and _v3 never issue a capability to a native-* submitter.
-- No module is registered here: each native module registers in its own release (S2 bands), with its function and domains.
-- Replaces: security.structured_intake_submit_v1, public.admin_data_intake_capability_issue_v2, public.admin_data_intake_capability_issue_v3
--   (the native guards); nothing else changes in them
-- Retires: nothing
-- Consumer API: no frozen object changes. G1: no job. G2: no operational value.

do $g$ begin
  if md5(pg_get_functiondef('security.structured_intake_submit_v1(text,text,jsonb,text)'::regprocedure)) <> '91d1cd199322d252317872ceb53e0a1f'
     or md5(pg_get_functiondef('public.admin_data_intake_capability_issue_v2(text,text,uuid,text[],uuid[],text,boolean,integer,text)'::regprocedure)) <> '12d29b78acf09a6ba50bb87b3e95c84f'
     or md5(pg_get_functiondef('public.admin_data_intake_capability_issue_v3(text,text,uuid[],text[],text,integer,text)'::regprocedure)) <> '86ed958f5a52f8b2bafd5a2b53f35a9a' then
    raise exception 'CF-247 s1398: a function to change is not the expected live definition';
  end if;
  if exists (select 1 from pipeline.data_intake_capabilities where submitter ~ '^native-') then
    raise exception 'CF-247 s1398: a native-* capability already exists';
  end if;
end $g$;

create table if not exists pipeline.native_intake_modules (
  module_key text primary key check (module_key ~ '^native-l[0-4]-[a-z0-9][a-z0-9-]{1,40}$'),
  layer text not null check (layer in ('onboarding', 'l1', 'l2', 'l3', 'l4')),
  caller_proc text not null unique,
  domains text[] not null check (cardinality(domains) between 1 and 12),
  enabled boolean not null default true,
  owner_lane text not null,
  reason text not null check (length(reason) >= 8),
  change_ref text not null,
  registered_at timestamptz not null default now());
comment on table pipeline.native_intake_modules is 'CF-247 s1398 (DW-19.N1): the native GDAM modules allowed to submit through security.native_intake_submit_v1. caller_proc is the exact SECURITY DEFINER function in schema security (regprocedure text) that must be the entrypoint''s caller on the server call stack; domains are the structured intake domains it may submit. Rows are added by the module''s own release only.';
revoke all on pipeline.native_intake_modules from public, anon, authenticated, service_role;

create or replace function security.native_intake_submit_v1(p_module text, p_batch text, p_items jsonb)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
-- CF-247 s1398 (DW-19.N1): the only entrypoint for native GDAM submissions; see the migration header for the four checks
declare m pipeline.native_intake_modules%rowtype; v_ctx text; v_caller text; v_p regprocedure; v_bad text;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    raise exception 'NATIVE_REFUSED: a native module never submits through the API' using errcode = '42501';
  end if;
  select * into m from pipeline.native_intake_modules where module_key = p_module and enabled;
  if not found then raise exception 'NATIVE_REFUSED: % is not an enabled native module', coalesce(p_module, 'null') using errcode = '42501'; end if;
  get diagnostics v_ctx = pg_context;
  v_caller := split_part(v_ctx, E'\n', 2);
  if v_caller not like ('PL/pgSQL function ' || m.caller_proc || ' line %') then
    raise exception 'NATIVE_REFUSED: % is submitted only from %, not from %', m.module_key, m.caller_proc, coalesce(nullif(v_caller, ''), 'a direct call') using errcode = '42501';
  end if;
  v_p := to_regprocedure(m.caller_proc);
  if v_p is null or (select n.nspname from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where p.oid = v_p) <> 'security'
     or not (select p.prosecdef from pg_catalog.pg_proc p where p.oid = v_p)
     or exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r(n)
                 where exists (select 1 from pg_catalog.pg_roles x where x.rolname = r.n) and pg_catalog.has_function_privilege(r.n, v_p, 'execute')) then
    raise exception 'NATIVE_REFUSED: % must be a SECURITY DEFINER function in schema security that no client role may execute', m.caller_proc using errcode = '42501';
  end if;
  if jsonb_typeof(p_items) <> 'array' then raise exception 'INVALID_INPUT: items is a list'; end if;
  select string_agg(distinct coalesce(x->>'domain', 'null'), ', ') into v_bad from jsonb_array_elements(p_items) x where not (coalesce(x->>'domain', '') = any (m.domains));
  if v_bad is not null then raise exception 'NATIVE_REFUSED: % is not registered for domain %', m.module_key, v_bad using errcode = '42501'; end if;
  return security.structured_intake_submit_v1(m.module_key, p_batch, p_items, 'native ' || m.caller_proc);
end $function$;
revoke all on function security.native_intake_submit_v1(text, text, jsonb) from public, anon, authenticated, service_role;
comment on function security.native_intake_submit_v1(text, text, jsonb) is 'CF-247 s1398 (DW-19.N1): native GDAM entrypoint. Refuses API calls, unregistered or disabled modules, any caller other than the module''s registered SECURITY DEFINER security function (server call stack), a caller function a client role can execute, and domains the module is not registered for; then calls security.structured_intake_submit_v1 with the module key as submitter.';

create function pg_temp.s1398_patch(p_fn text, p_old text, p_new text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn::regprocedure);
begin
  if (length(d) - length(replace(d, p_old, ''))) / length(p_old) <> 1 then raise exception 's1398: the anchor in % does not occur exactly once', p_fn; end if;
  execute replace(d, p_old, p_new);
end $f$;

select pg_temp.s1398_patch('security.structured_intake_submit_v1(text,text,jsonb,text)',
  $o$v_bad jsonb := '[]'::jsonb; v_idx int := 0; v_err text; v_cand jsonb;$o$,
  $n$v_bad jsonb := '[]'::jsonb; v_idx int := 0; v_err text; v_cand jsonb; v_ctx text;$n$);
select pg_temp.s1398_patch('security.structured_intake_submit_v1(text,text,jsonb,text)',
  $o$  if p_submitter !~ '^[a-z0-9][a-z0-9_-]{1,40}$' then raise exception 'INVALID_INPUT: submitter'; end if;$o$,
  $n$  if p_submitter !~ '^[a-z0-9][a-z0-9_-]{1,40}$' then raise exception 'INVALID_INPUT: submitter'; end if;
  -- s1398 (DW-19.N1): a native submitter is accepted only from the native entrypoint (server call stack), never from an external route
  if p_submitter ~ '^native-' then
    get diagnostics v_ctx = pg_context;
    if split_part(v_ctx, E'\n', 2) not like 'PL/pgSQL function security.native_intake_submit_v1(%' then
      raise exception 'NATIVE_REFUSED: a native submitter is accepted only from security.native_intake_submit_v1' using errcode = '42501';
    end if;
  end if;$n$);
select pg_temp.s1398_patch('public.admin_data_intake_capability_issue_v2(text,text,uuid,text[],uuid[],text,boolean,integer,text)',
  $o$if v_sub !~$o$,
  $n$if v_sub ~ '^native-' then raise exception 'INVALID_INPUT: a native module (native-*) is never issued a capability' using errcode = '42501'; end if;  -- s1398
  if v_sub !~$n$);
select pg_temp.s1398_patch('public.admin_data_intake_capability_issue_v3(text,text,uuid[],text[],text,integer,text)',
  $o$if v_sub !~$o$,
  $n$if v_sub ~ '^native-' then raise exception 'INVALID_INPUT: a native module (native-*) is never issued a capability' using errcode = '42501'; end if;  -- s1398
  if v_sub !~$n$);

do $post$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if (select count(*) from cron.job where active) > 140 then raise exception 'post-check: active cron jobs above 140'; end if;
  if exists (select 1 from pipeline.native_intake_modules) then raise exception 'post-check: no module is registered by this release'; end if;
end $post$;
