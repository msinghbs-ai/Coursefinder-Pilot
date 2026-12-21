-- CF-247 s2098 Untether-Core C6: the draft, review, activate and roll-back route for global, country and provider reader rules
-- (UNTETHER-01 programme phase 3, C6, approved by the Platform Admin 19 Dec 2026 20:15; COORD-S1 release 89 item 1: "First, Untether-Core C6";
-- S1-Build standing order v7.4.3 §1 Track A).
--   * Gap: global and country reader rules could only be set live (security.reader_rule_set_v1/v2). The programme requires extracted
--     configuration to enter as drafts, be qualified independently and be activated with a fence (programme phase 2 and 5; v7.4/README.md, one
--     maintenance cycle 3 to 5). The 14 C1 rule keys cannot be entered until this route exists.
--   * Route (one writer kept: activation and roll-back write through security.reader_rule_apply_v2, the same writer the live setter uses):
--     - security.reader_rule_draft_save_v1: a draft value (or a retirement) for one scope (global, a country by ISO code, or a provider), field and
--       key. The value is checked against its registered key now. The active value at that scope is recorded as the draft's base.
--     - security.reader_rule_draft_review_v1: an independent reviewer qualifies or rejects it. The reviewer is never the author (no self-approval).
--     - security.reader_rule_draft_activate_v1: a qualified draft is written live only when the active value is still its base (compare and
--       set); otherwise it is refused as stale. One draft at a time is qualified for a scope, field and key; the draft it replaces is marked superseded.
--     - security.reader_rule_draft_rollback_v1: an active draft is reversed to its base, only while the live value is still the draft's.
--     - public.admin_reader_rule_drafts_v1: the screens' and lanes' entry point (list, save, review, activate, roll back). Saving and reviewing
--       need the Pipeline Operator rank or the service; activating and rolling back need the Platform Admin or the service (a COORD session).
--   * Nothing is activated by this migration, and no rule row is written. Drafts are configuration, never seeded by migration (RULE 0 §2).
-- G3 untouched. Nothing dropped. No catalogue value in code. No job, setting or spend.
-- Replaces: nothing (global and country rules had no draft route; the live setters stay for the Platform Admin)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2098-untether-c6-reader-rule-drafts-contract.spec.mjs; rolled-back database test supabase/tests/s2098_reader_rule_drafts.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the new objects

create table if not exists pipeline.reader_rule_drafts (
  id bigint generated always as identity primary key,
  scope text not null check (scope in ('global', 'country', 'provider')),
  provider_id uuid references catalogue.providers(id),
  country_code text,
  field text not null,
  rule_key text not null,
  value jsonb,
  base_value jsonb,
  state text not null default 'draft' check (state in ('draft', 'qualified', 'rejected', 'active', 'superseded', 'rolled_back', 'withdrawn')),
  reason text not null,
  author text not null,
  reviewer text,
  review jsonb,
  activation jsonb,
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  activated_at timestamptz,
  rolled_back_at timestamptz,
  foreign key (field, rule_key) references pipeline.reader_rule_keys(field, rule_key),
  check ((scope = 'global' and provider_id is null and country_code is null)
      or (scope = 'country' and provider_id is null and country_code ~ '^[A-Z]{2}$')
      or (scope = 'provider' and provider_id is not null and country_code is null)),
  check (reviewer is null or reviewer <> author)
);
comment on table pipeline.reader_rule_drafts is 'CF-247 s2098 Untether-Core C6: draft reader rule values (global, country or provider) with their base, independent review and fenced activation; activation and roll-back write through security.reader_rule_apply_v2.';
create index if not exists reader_rule_drafts_scope_idx on pipeline.reader_rule_drafts (scope, coalesce(provider_id::text, country_code, ''), field, rule_key, state);
create unique index if not exists reader_rule_drafts_one_qualified on pipeline.reader_rule_drafts (scope, coalesce(provider_id::text, country_code, ''), field, rule_key)
  where state = 'qualified';
create unique index if not exists reader_rule_drafts_one_active on pipeline.reader_rule_drafts (scope, coalesce(provider_id::text, country_code, ''), field, rule_key)
  where state = 'active';
alter table pipeline.reader_rule_drafts enable row level security;
revoke all on pipeline.reader_rule_drafts from public, anon, authenticated;

-- the active value at one scope (null when none)
create or replace function security.reader_rule_scope_value_v1(p_scope text, p_provider uuid, p_country text, p_field text, p_key text)
returns jsonb language sql stable security definer set search_path to '' as $f$
  -- CF-247 s2098: the active reader rule value at exactly this scope (no fallback to another scope)
  select case p_scope
    when 'country' then (select r.value from pipeline.reader_rules_country r where r.country_code = upper(btrim(p_country)) and r.field = p_field and r.rule_key = p_key and r.state = 'active')
    else (select r.value from pipeline.reader_rules r where r.scope = p_scope and r.provider_id is not distinct from p_provider and r.field = p_field and r.rule_key = p_key and r.state = 'active')
  end
$f$;
revoke all on function security.reader_rule_scope_value_v1(text, uuid, text, text, text) from public, anon, authenticated;

-- who is acting: the signed-in user, else the lane named by the caller (service or direct configuration session)
create or replace function security.reader_rule_draft_actor_v1(p_label text)
returns text language sql stable security definer set search_path to '' as $f$
  select coalesce(case when auth.uid() is not null then 'user:' || auth.uid()::text end, nullif('lane:' || btrim(coalesce(p_label, '')), 'lane:'))
$f$;
revoke all on function security.reader_rule_draft_actor_v1(text) from public, anon, authenticated;

create or replace function security.reader_rule_draft_save_v1(p_scope text, p_provider uuid, p_country text, p_field text, p_key text, p_value jsonb, p_reason text, p_author text default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2098: a draft reader rule value (null: retire a provider or country value). Checked against its key; the active value is its base.
declare v_cc text := nullif(upper(btrim(coalesce(p_country, ''))), ''); v_actor text := security.reader_rule_draft_actor_v1(p_author); v_id bigint;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 4 then
    raise exception 'Pipeline Operator or the service required' using errcode = '42501';
  end if;
  if v_actor is null then raise exception 'INVALID_INPUT: name the author (lane) of the draft' using errcode = '22023'; end if;
  if p_scope not in ('global', 'country', 'provider') then raise exception 'INVALID_INPUT: scope is global, country or provider' using errcode = '22023'; end if;
  if (p_scope = 'provider') <> (p_provider is not null) or (p_scope = 'country') <> (v_cc is not null) then
    raise exception 'INVALID_INPUT: a provider rule names a provider, a country rule names a country, a global rule names neither' using errcode = '22023';
  end if;
  if v_cc is not null and not exists (select 1 from ref.countries c where c.iso_alpha2 = v_cc) then raise exception 'INVALID_INPUT: unknown country %', v_cc using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 10 then raise exception 'INVALID_INPUT: give a reason of at least 10 characters' using errcode = '22023'; end if;
  if p_value is null and p_scope = 'global' then raise exception 'INVALID_INPUT: a global rule cannot be removed; draft its value' using errcode = '22023'; end if;
  if p_value is not null then perform security.reader_rule_check_v1(p_field, p_key, p_value, p_provider);
  elsif not exists (select 1 from pipeline.reader_rule_keys k where k.field = p_field and k.rule_key = p_key) then
    raise exception 'INVALID_INPUT: unknown reader rule %.%', p_field, p_key using errcode = '22023';
  end if;
  insert into pipeline.reader_rule_drafts (scope, provider_id, country_code, field, rule_key, value, base_value, reason, author)
  values (p_scope, p_provider, v_cc, p_field, p_key, p_value, security.reader_rule_scope_value_v1(p_scope, p_provider, v_cc, p_field, p_key), btrim(p_reason), v_actor)
  returning id into v_id;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('reader_rules', 'draft_save', 'draft:' || v_id, jsonb_build_object('draft', v_id, 'scope', p_scope, 'provider_id', p_provider, 'country', v_cc, 'field', p_field,
          'key', p_key, 'value', p_value, 'author', v_actor, 'reason', btrim(p_reason), 'change_ref', 'CF-247 s2098 Untether-Core C6'), auth.uid());
  return jsonb_build_object('ok', true, 'draft', v_id, 'state', 'draft', 'base_value', security.reader_rule_scope_value_v1(p_scope, p_provider, v_cc, p_field, p_key));
end $f$;
comment on function security.reader_rule_draft_save_v1(text, uuid, text, text, text, jsonb, text, text) is
  'CF-247 s2098 Untether-Core C6: save a draft reader rule value for one scope (global, country, provider), checked against its key, with the active value as its base.';
revoke all on function security.reader_rule_draft_save_v1(text, uuid, text, text, text, jsonb, text, text) from public, anon, authenticated;

create or replace function security.reader_rule_draft_review_v1(p_id bigint, p_decision text, p_reason text, p_reviewer text default null, p_qualification jsonb default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2098: an independent reviewer qualifies or rejects a draft; the reviewer is never its author
declare d pipeline.reader_rule_drafts; v_actor text := security.reader_rule_draft_actor_v1(p_reviewer);
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 4 then
    raise exception 'Pipeline Operator or the service required' using errcode = '42501';
  end if;
  if v_actor is null then raise exception 'INVALID_INPUT: name the reviewer' using errcode = '22023'; end if;
  if p_decision not in ('qualify', 'reject') then raise exception 'INVALID_INPUT: the decision is qualify or reject' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 10 then raise exception 'INVALID_INPUT: give a reason of at least 10 characters' using errcode = '22023'; end if;
  select * into d from pipeline.reader_rule_drafts x where x.id = p_id for update;
  if d.id is null then raise exception 'INVALID_INPUT: unknown draft' using errcode = '22023'; end if;
  if d.state <> 'draft' then raise exception 'INVALID_INPUT: only a draft is reviewed (this one is %)', d.state using errcode = '22023'; end if;
  if v_actor = d.author then raise exception 'SELF_REVIEW: the author of a draft cannot review it' using errcode = '42501'; end if;
  update pipeline.reader_rule_drafts x set state = case when p_decision = 'qualify' then 'qualified' else 'rejected' end, reviewer = v_actor, reviewed_at = now(),
         review = jsonb_build_object('decision', p_decision, 'reason', btrim(p_reason), 'qualification', p_qualification)
   where x.id = p_id;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('reader_rules', 'draft_' || p_decision, 'draft:' || p_id, jsonb_build_object('draft', p_id, 'reviewer', v_actor, 'author', d.author, 'reason', btrim(p_reason),
          'qualification', p_qualification, 'change_ref', 'CF-247 s2098 Untether-Core C6'), auth.uid());
  return jsonb_build_object('ok', true, 'draft', p_id, 'state', case when p_decision = 'qualify' then 'qualified' else 'rejected' end);
end $f$;
comment on function security.reader_rule_draft_review_v1(bigint, text, text, text, jsonb) is
  'CF-247 s2098 Untether-Core C6: an independent review (qualify or reject) of a draft reader rule; the author cannot review it.';
revoke all on function security.reader_rule_draft_review_v1(bigint, text, text, text, jsonb) from public, anon, authenticated;

create or replace function security.reader_rule_draft_activate_v1(p_id bigint, p_reason text, p_actor text default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2098: a qualified draft goes live only when the active value is still its base (compare and set), through the one writer
declare d pipeline.reader_rule_drafts; v_now jsonb; v_out jsonb; v_actor text := security.reader_rule_draft_actor_v1(p_actor);
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if v_actor is null then raise exception 'INVALID_INPUT: name who activates' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 10 then raise exception 'INVALID_INPUT: give a reason of at least 10 characters' using errcode = '22023'; end if;
  select * into d from pipeline.reader_rule_drafts x where x.id = p_id for update;
  if d.id is null then raise exception 'INVALID_INPUT: unknown draft' using errcode = '22023'; end if;
  if d.state <> 'qualified' then raise exception 'INVALID_INPUT: only a qualified draft is activated (this one is %)', d.state using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtext('reader_rule:' || d.scope || ':' || coalesce(d.provider_id::text, d.country_code, '') || ':' || d.field || '.' || d.rule_key));
  v_now := security.reader_rule_scope_value_v1(d.scope, d.provider_id, d.country_code, d.field, d.rule_key);
  if v_now is distinct from d.base_value then
    raise exception 'STALE_BASE: the active value changed since draft % was made; draft it again', p_id using errcode = '40001';
  end if;
  v_out := security.reader_rule_apply_v2(d.scope, d.provider_id, d.country_code, d.field, d.rule_key, d.value,
                                         btrim(p_reason) || ' (draft ' || p_id || ', reviewed by ' || coalesce(d.reviewer, '?') || ')', auth.uid());
  -- the draft that was live for this scope, field and key before is superseded (its value stays in the log and in this draft's base)
  update pipeline.reader_rule_drafts x set state = 'superseded'
   where x.id <> p_id and x.state = 'active' and x.scope = d.scope and x.provider_id is not distinct from d.provider_id
     and x.country_code is not distinct from d.country_code and x.field = d.field and x.rule_key = d.rule_key;
  update pipeline.reader_rule_drafts x set state = 'active', activated_at = now(),
         activation = jsonb_build_object('by', v_actor, 'reason', btrim(p_reason), 'result', v_out)
   where x.id = p_id;
  return jsonb_build_object('ok', true, 'draft', p_id, 'state', 'active', 'before', d.base_value, 'after', d.value, 'result', v_out);
end $f$;
comment on function security.reader_rule_draft_activate_v1(bigint, text, text) is
  'CF-247 s2098 Untether-Core C6: fenced activation of a qualified draft reader rule (compare and set against its base) through security.reader_rule_apply_v2.';
revoke all on function security.reader_rule_draft_activate_v1(bigint, text, text) from public, anon, authenticated;

create or replace function security.reader_rule_draft_rollback_v1(p_id bigint, p_reason text, p_actor text default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2098: an active draft is reversed to its base, only while the live value is still the draft's, through the one writer
declare d pipeline.reader_rule_drafts; v_now jsonb; v_out jsonb; v_actor text := security.reader_rule_draft_actor_v1(p_actor);
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if v_actor is null then raise exception 'INVALID_INPUT: name who rolls back' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 10 then raise exception 'INVALID_INPUT: give a reason of at least 10 characters' using errcode = '22023'; end if;
  select * into d from pipeline.reader_rule_drafts x where x.id = p_id for update;
  if d.id is null or d.state <> 'active' then raise exception 'INVALID_INPUT: only an active draft is rolled back' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtext('reader_rule:' || d.scope || ':' || coalesce(d.provider_id::text, d.country_code, '') || ':' || d.field || '.' || d.rule_key));
  v_now := security.reader_rule_scope_value_v1(d.scope, d.provider_id, d.country_code, d.field, d.rule_key);
  if v_now is distinct from d.value then
    raise exception 'STALE_LIVE: the live value is no longer draft %''s; roll back by a new draft', p_id using errcode = '40001';
  end if;
  if d.base_value is null and d.scope = 'global' then raise exception 'INVALID_INPUT: a global rule had no value before; draft the value to return to' using errcode = '22023'; end if;
  v_out := security.reader_rule_apply_v2(d.scope, d.provider_id, d.country_code, d.field, d.rule_key, d.base_value,
                                         btrim(p_reason) || ' (roll back of draft ' || p_id || ')', auth.uid());
  update pipeline.reader_rule_drafts x set state = 'rolled_back', rolled_back_at = now(),
         activation = coalesce(x.activation, '{}'::jsonb) || jsonb_build_object('rolled_back_by', v_actor, 'rollback_reason', btrim(p_reason), 'rollback_result', v_out)
   where x.id = p_id;
  return jsonb_build_object('ok', true, 'draft', p_id, 'state', 'rolled_back', 'restored', d.base_value, 'result', v_out);
end $f$;
comment on function security.reader_rule_draft_rollback_v1(bigint, text, text) is
  'CF-247 s2098 Untether-Core C6: roll an active draft reader rule back to its base, only while the live value is still the draft''s.';
revoke all on function security.reader_rule_draft_rollback_v1(bigint, text, text) from public, anon, authenticated;

-- the screens' and lanes' entry point
create or replace function public.admin_reader_rule_drafts_v1(p_action text, p_body jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2098 Untether-Core C6: list, save, review, activate and roll back draft reader rules (the Reader workbench and governed controls)
declare b jsonb := coalesce(p_body, '{}'::jsonb); v_lim int;
begin
  if coalesce(auth.role(), '') <> 'service_role' and current_user <> 'postgres' and coalesce(security.current_role_rank(), 0) < 1 then
    raise exception 'a StudySearch role is required' using errcode = '42501';
  end if;
  if p_action = 'list' then
    v_lim := least(greatest(coalesce((b->>'limit')::int, 100), 1), 500);
    return jsonb_build_object('drafts', coalesce((select jsonb_agg(to_jsonb(d) order by d.id desc) from (
             select x.id, x.scope, x.provider_id, x.country_code, x.field, x.rule_key, x.value, x.base_value, x.state, x.reason, x.author, x.reviewer, x.review,
                    x.created_at, x.reviewed_at, x.activated_at, x.rolled_back_at
               from pipeline.reader_rule_drafts x
              where (b->>'state' is null or x.state = b->>'state') and (b->>'field' is null or x.field = b->>'field')
                and (b->>'rule_key' is null or x.rule_key = b->>'rule_key') and (b->>'scope' is null or x.scope = b->>'scope')
              order by x.id desc limit v_lim) d), '[]'::jsonb));
  elsif p_action = 'save' then
    return security.reader_rule_draft_save_v1(b->>'scope', nullif(b->>'provider_id', '')::uuid, b->>'country', b->>'field', b->>'rule_key',
                                              case when b ? 'value' and jsonb_typeof(b->'value') <> 'null' then b->'value' end, b->>'reason', b->>'author');
  elsif p_action = 'review' then
    return security.reader_rule_draft_review_v1((b->>'draft')::bigint, b->>'decision', b->>'reason', b->>'reviewer', b->'qualification');
  elsif p_action = 'activate' then
    return security.reader_rule_draft_activate_v1((b->>'draft')::bigint, b->>'reason', b->>'actor');
  elsif p_action = 'rollback' then
    return security.reader_rule_draft_rollback_v1((b->>'draft')::bigint, b->>'reason', b->>'actor');
  end if;
  raise exception 'INVALID_INPUT: the action is list, save, review, activate or rollback' using errcode = '22023';
end $f$;
comment on function public.admin_reader_rule_drafts_v1(text, jsonb) is
  'CF-247 s2098 Untether-Core C6: draft reader rules for the Reader workbench and lanes: list (any role), save and review (Pipeline Operator or the service), activate and roll back (Platform Admin or the service).';
revoke all on function public.admin_reader_rule_drafts_v1(text, jsonb) from public, anon;
grant execute on function public.admin_reader_rule_drafts_v1(text, jsonb) to authenticated, service_role;

-- read-back
do $rb$
begin
  if to_regclass('pipeline.reader_rule_drafts') is null then raise exception 's2098 read-back: no draft table'; end if;
  if has_function_privilege('authenticated', 'security.reader_rule_draft_activate_v1(bigint,text,text)', 'execute')
     or has_function_privilege('anon', 'public.admin_reader_rule_drafts_v1(text,jsonb)', 'execute') then
    raise exception 's2098 read-back: a draft route is open beyond its callers'; end if;
  if exists (select 1 from pipeline.reader_rule_drafts) then raise exception 's2098 read-back: the migration wrote a draft'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2098 read-back: build drift is not empty'; end if;
end $rb$;
