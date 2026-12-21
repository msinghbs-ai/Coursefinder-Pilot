-- CF-247 s2101 Untether-Core C6 corrections: every signed-in caller is held to its rank; a first global value rolls back to absent; a qualification
-- is bound to its exact draft (SS-Programme-Control PC-20261221-0316-R90 C6 acceptance finding; UNTETHER-01 C6, approved by name; S1-Build
-- standing order v7.4.3 §1 Track A).
--   * Defect 1 (caller rank): the C6 routes allowed any caller when current_user was 'postgres'. Inside a SECURITY DEFINER function owned by
--     postgres, current_user is always the owner, so a signed-in user of any rank (rank 1 at the entry point) passed the save, review, activate
--     and roll-back checks. Proved live, rolled back: a rank-2 user's save reached value validation instead of being refused (42501).
--   * Fix 1: security.caller_is_direct_or_service_v1(): the service role, or a direct database session with no request identity at all (a
--     migration or a lane's configuration session). Every other caller, signed in or anonymous, must hold the route's rank (save and review:
--     Pipeline Operator; activate and roll back: Platform Admin; list: any StudySearch role).
--   * Defect 2 (first global value): a global draft whose scope had no value before could not be rolled back (refused), so a first global
--     activation was not reversible.
--   * Fix 2: roll back of such a draft retires exactly the global row the draft wrote (its id from the activation, still active, still the draft's
--     value) through the one writer (security.reader_rule_apply_v1), which allows a global removal only inside that roll back (a transaction-local
--     fence for that field and key, cleared after the write). The scope then reads absent and effective resolution falls back as before; the
--     retirement is logged with its before value and reverse.
--   * Defect 3 (qualification): a review could qualify with no proof (qualification null), and activation did not check one.
--   * Fix 3: a qualify decision needs a qualification naming the draft id, the sha256 of the draft value (as text) and its evidence; activation
--     refuses a qualified draft whose review is not bound to it.
--   * No draft or rule row is changed by this migration. The 14 C1 drafts activated by COORD-S1 at 03:23 stay as they are (their activation is
--     COORD-S1's decision); they are now reversible.
-- G3 untouched. Nothing dropped. No catalogue value in code. No job, setting or spend.
-- Replaces: the current_user caller test in the C6 routes; the refused first-global roll back; the unbound qualification
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2101-c6-caller-rank-first-global-rollback-contract.spec.mjs; rolled-back database test
--   supabase/tests/s2101_c6_caller_rank_first_global_rollback.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function security.caller_is_direct_or_service_v1()
returns boolean language sql stable set search_path to '' as $f$
  -- CF-247 s2101: the service role, or a direct database session with no request identity (no JWT claims at all). Never current_user, which
  -- inside a SECURITY DEFINER function is the owner.
  select coalesce(auth.role(), '') = 'service_role'
      or (nullif(current_setting('request.jwt.claims', true), '') is null
          and nullif(current_setting('request.jwt.claim.role', true), '') is null
          and nullif(current_setting('request.jwt.claim.sub', true), '') is null
          and session_user in ('postgres', 'supabase_admin'))
$f$;
comment on function security.caller_is_direct_or_service_v1() is
  'CF-247 s2101: true for the service role or a direct database session with no request identity; every other caller is held to a rank.';
revoke all on function security.caller_is_direct_or_service_v1() from public, anon, authenticated;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2101 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2101 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- the one writer: a global value is removed only inside the C6 roll back of the draft that first set it
select pg_temp.cf_edit_def('security.reader_rule_apply_v1(text,uuid,text,text,jsonb,text,uuid)'::regprocedure, '5f3ad7c9a6874e35bc757ac245df1470',
  array[$o1$  if p_value is null and p_scope = 'global' then raise exception 'a global rule cannot be removed; set its value' using errcode = '22023'; end if;$o1$],
  array[$n1$  -- CF-247 s2101: a global value is removed only by the C6 roll back of the draft that first set it (a transaction-local fence for this field
  -- and key, set and cleared by security.reader_rule_draft_rollback_v1)
  if p_value is null and p_scope = 'global'
     and coalesce(current_setting('cf.reader_rule_first_set_rollback', true), '') is distinct from (p_field || '.' || p_key) then
    raise exception 'a global rule cannot be removed; set its value' using errcode = '22023'; end if;$n1$]);

-- save: every signed-in caller is held to the Pipeline Operator rank
select pg_temp.cf_edit_def('security.reader_rule_draft_save_v1(text,uuid,text,text,text,jsonb,text,text)'::regprocedure, '4d9ca65086b94b75e75cea770478a866',
  array[$o2$  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 4 then$o2$],
  array[$n2$  if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) < 4 then  -- CF-247 s2101: rank for every caller$n2$]);

-- review: rank, and a qualification bound to this exact draft
select pg_temp.cf_edit_def('security.reader_rule_draft_review_v1(bigint,text,text,text,jsonb)'::regprocedure, 'bcfe264ae374651ddd066fba7d4ccd08',
  array[$o3$  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 4 then$o3$,
        $o4$  if v_actor = d.author then raise exception 'SELF_REVIEW: the author of a draft cannot review it' using errcode = '42501'; end if;$o4$],
  array[$n3$  if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) < 4 then  -- CF-247 s2101: rank for every caller$n3$,
        $n4$  if v_actor = d.author then raise exception 'SELF_REVIEW: the author of a draft cannot review it' using errcode = '42501'; end if;
  -- CF-247 s2101: a qualification is a proof bound to this draft: its id, the sha256 of its value (as text) and its evidence
  if p_decision = 'qualify' and (jsonb_typeof(p_qualification) is distinct from 'object'
       or p_qualification->>'draft' is distinct from p_id::text
       or p_qualification->>'value_sha256' is distinct from encode(sha256(convert_to(coalesce(d.value::text, 'null'), 'UTF8')), 'hex')
       or length(btrim(coalesce(p_qualification->>'evidence', ''))) < 10) then
    raise exception 'INVALID_INPUT: a qualification names the draft, the sha256 of its value and its evidence (at least 10 characters)' using errcode = '22023';
  end if;$n4$]);

-- activate: rank, and the review's qualification is bound to this draft
select pg_temp.cf_edit_def('security.reader_rule_draft_activate_v1(bigint,text,text)'::regprocedure, '6f18a80903a979cae3b80e7aabde6c4f',
  array[$o5$  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then$o5$,
        $o6$  if d.state <> 'qualified' then raise exception 'INVALID_INPUT: only a qualified draft is activated (this one is %)', d.state using errcode = '22023'; end if;$o6$],
  array[$n5$  if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) < 6 then  -- CF-247 s2101: rank for every caller$n5$,
        $n6$  if d.state <> 'qualified' then raise exception 'INVALID_INPUT: only a qualified draft is activated (this one is %)', d.state using errcode = '22023'; end if;
  -- CF-247 s2101: the review's qualification is bound to this draft and its value
  if d.review->'qualification'->>'draft' is distinct from p_id::text
     or d.review->'qualification'->>'value_sha256' is distinct from encode(sha256(convert_to(coalesce(d.value::text, 'null'), 'UTF8')), 'hex') then
    raise exception 'INVALID_INPUT: draft % has no qualification bound to it; review it again', p_id using errcode = '22023';
  end if;$n6$]);

-- roll back: rank; a first global value returns to absent (its own row only), read back
select pg_temp.cf_edit_def('security.reader_rule_draft_rollback_v1(bigint,text,text)'::regprocedure, 'aaef4b60e04fb4c40d484d3ed2e88461',
  array[$o7$  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then$o7$,
        $o8$  if d.base_value is null and d.scope = 'global' then raise exception 'INVALID_INPUT: a global rule had no value before; draft the value to return to' using errcode = '22023'; end if;$o8$,
        $o9$                                         btrim(p_reason) || ' (roll back of draft ' || p_id || ')', auth.uid());$o9$],
  array[$n7$  if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) < 6 then  -- CF-247 s2101: rank for every caller$n7$,
        $n8$  -- CF-247 s2101: a first global value returns to absent: only the global row this draft wrote (still active, still its value)
  if d.base_value is null and d.scope = 'global' then
    if not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.provider_id is null and r.field = d.field and r.rule_key = d.rule_key
                     and r.state = 'active' and r.value = d.value
                     and pg_input_is_valid(d.activation->'result'->>'id', 'bigint') and r.id = (d.activation->'result'->>'id')::bigint) then
      raise exception 'STALE_LIVE: the live global row is not the one draft % wrote; roll back by a new draft', p_id using errcode = '40001';
    end if;
    perform set_config('cf.reader_rule_first_set_rollback', d.field || '.' || d.rule_key, true);
  end if;$n8$,
        $n9$                                         btrim(p_reason) || ' (roll back of draft ' || p_id || ')', auth.uid());
  perform set_config('cf.reader_rule_first_set_rollback', '', true);  -- CF-247 s2101: the fence holds for this one write only
  if security.reader_rule_scope_value_v1(d.scope, d.provider_id, d.country_code, d.field, d.rule_key) is distinct from d.base_value then
    raise exception 'ROLLBACK_READBACK: draft % did not return its scope to its base', p_id;
  end if;$n9$]);

-- the entry point: list needs a StudySearch role from every signed-in caller
select pg_temp.cf_edit_def('public.admin_reader_rule_drafts_v1(text,jsonb)'::regprocedure, 'bbc2d05f880ad825f2bda59dc3ef126d',
  array[$o10$  if coalesce(auth.role(), '') <> 'service_role' and current_user <> 'postgres' and coalesce(security.current_role_rank(), 0) < 1 then$o10$],
  array[$n10$  if not security.caller_is_direct_or_service_v1() and coalesce(security.current_role_rank(), 0) < 1 then  -- CF-247 s2101: rank for every caller$n10$]);

-- read-back
do $rb$
declare s text;
begin
  for s in select unnest(array['security.reader_rule_draft_save_v1(text,uuid,text,text,text,jsonb,text,text)', 'security.reader_rule_draft_review_v1(bigint,text,text,text,jsonb)',
                               'security.reader_rule_draft_activate_v1(bigint,text,text)', 'security.reader_rule_draft_rollback_v1(bigint,text,text)',
                               'public.admin_reader_rule_drafts_v1(text,jsonb)']) loop
    if strpos(pg_get_functiondef(s::regprocedure), 'current_user <> ''postgres''') > 0
       or strpos(pg_get_functiondef(s::regprocedure), 'security.caller_is_direct_or_service_v1()') = 0 then
      raise exception 's2101 read-back: % still trusts current_user', s; end if;
  end loop;
  if strpos(pg_get_functiondef('security.reader_rule_apply_v1(text,uuid,text,text,jsonb,text,uuid)'::regprocedure), 'cf.reader_rule_first_set_rollback') = 0 then
    raise exception 's2101 read-back: the writer has no first-set roll back fence'; end if;
  if has_function_privilege('anon', 'public.admin_reader_rule_drafts_v1(text,jsonb)', 'execute')
     or has_function_privilege('authenticated', 'security.reader_rule_draft_activate_v1(bigint,text,text)', 'execute')
     or has_function_privilege('authenticated', 'security.caller_is_direct_or_service_v1()', 'execute') then
    raise exception 's2101 read-back: a route is open beyond its callers'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2101 read-back: build drift is not empty'; end if;
end $rb$;
