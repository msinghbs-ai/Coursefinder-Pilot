-- CF-247 s2024 Engine-AuthorisedKeyScope (Platform Admin approval by name, Admin #3592 PC-V743-KEYS-01; #3600 PC-V743-RELEASE-13)
-- One shared exact-key control for the fee-schedule route and D74 (reusing the s2023 control, moved to one table for every field).
-- A scope lists the exact keys (intake ids for deadline/intakes, course ids for fees) an operation may write, with its authority
-- reference, expiry, pinned source and the field configuration digest at the time it was set. At preview and at commit the scope must
-- be active, unexpired, for the same source and the same effective configuration; a key not listed is OUT_OF_AUTHORISED_SCOPE.
-- A fee registration bound to a scope is restricted for good: a missing, expired or changed scope stops it (retries and the automatic
-- route included); it never falls back to unrestricted execution. Receipts record the scope id, its digest and authority.
-- Replaces: pipeline.d74_authorised_scopes (s2023, never held a row; the setter and reader now use pipeline.authorised_key_scopes)
-- Retires: pipeline.d74_authorised_scopes

create table if not exists pipeline.authorised_key_scopes (
  id bigserial primary key,
  provider_id uuid not null,
  field text not null,
  operation text not null,
  key_kind text not null check (key_kind in ('intake', 'course')),
  keys uuid[] not null check (cardinality(keys) > 0),
  digest text not null,
  authority text not null check (length(btrim(authority)) >= 4),
  source jsonb,
  config_digest text not null,
  reason text not null,
  state text not null default 'active' check (state in ('active', 'retired')),
  expires_at timestamptz,
  created_by uuid,
  created_at timestamptz not null default now(),
  retired_at timestamptz
);
comment on table pipeline.authorised_key_scopes is 'CF-247 s2024 Engine-AuthorisedKeyScope: the exact keys one operation (D74 deadline or intakes, or one fee-schedule registration) may write for one university and field, with authority, expiry, pinned source and the field configuration digest. One active scope per university, field and operation; replaced or retired, never edited. Unlisted keys are OUT_OF_AUTHORISED_SCOPE.';
create unique index if not exists authorised_key_scopes_one_active on pipeline.authorised_key_scopes (provider_id, field, operation) where state = 'active';
alter table pipeline.authorised_key_scopes enable row level security;

alter table pipeline.fee_schedule_registrations add column if not exists authorised_scope_required boolean not null default false;
comment on column pipeline.fee_schedule_registrations.authorised_scope_required is 'CF-247 s2024: set when a key scope is first bound; the registration then applies only listed keys under a current scope and never falls back.';

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, note) values
  ('table', 'pipeline.authorised_key_scopes', 'L3 admit', 'D74', 'One shared exact-key control for fee schedules and D74 (authority, expiry, source, configuration digest)', 'active', array['pipeline.d74_authorised_scopes'], null, 's2024', null, 'Platform Admin by name, Admin #3592'),
  ('table', 'pipeline.d74_authorised_scopes', 'L3 admit', 'D74', 'Replaced by pipeline.authorised_key_scopes (never held a row)', 'retiring', '{}'::text[], 'pipeline.authorised_key_scopes', 's2023', current_date + 14, 'CF-247 s2024')
on conflict do nothing;

-- The effective configuration of a field for one university, as a digest (every registered key through the normal resolution)
create or replace function security.field_rules_digest_v1(p_provider uuid, p_field text)
returns text language sql stable security definer set search_path = '' as $f$
  select md5(coalesce(string_agg(k.rule_key || '=' || coalesce(security.reader_rule_v1(p_provider, k.field, k.rule_key, null)::text, 'null'), '|' order by k.rule_key), ''))
    from pipeline.reader_rule_keys k
   where k.field = case p_field when 'deadline' then 'intakes' else p_field end
$f$;
revoke all on function security.field_rules_digest_v1(uuid, text) from public, anon, authenticated;

create or replace function security.authorised_key_scope_set_v1(p_provider uuid, p_field text, p_operation text, p_keys uuid[], p_authority text,
                                                                p_expires timestamptz, p_source jsonb, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $f$
-- CF-247 s2024: list the exact keys one operation may write (replaces the active list, kept retired); null keys retire it
declare v_old pipeline.authorised_key_scopes; v_new pipeline.authorised_key_scopes; v_keys uuid[]; v_kind text; reg pipeline.fee_schedule_registrations;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 or length(btrim(coalesce(p_authority, ''))) < 4 then  -- fixed: a reason and an authority reference
    raise exception 'INVALID_INPUT: give the authority and the reason' using errcode = '22023';
  end if;
  v_kind := case when p_field in ('deadline', 'intakes') and p_operation = 'd74' then 'intake'
                 when p_field = 'fees' and p_operation like 'fee_schedule:%' then 'course' end;
  if v_kind is null then raise exception 'INVALID_INPUT: operation is d74 (deadline, intakes) or fee_schedule:<registration> (fees)' using errcode = '22023'; end if;
  if p_expires is not null and p_expires <= now() then raise exception 'INVALID_INPUT: the expiry is in the past' using errcode = '22023'; end if;
  v_keys := array(select distinct k from unnest(coalesce(p_keys, '{}'::uuid[])) k where k is not null order by 1);
  if p_keys is not null and cardinality(v_keys) <> cardinality(p_keys) then raise exception 'INVALID_INPUT: a key is repeated or empty' using errcode = '22023'; end if;
  if v_kind = 'intake' and exists (select from unnest(v_keys) k where not exists (select from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id
                                                                                  where i.id = k and c.provider_id = p_provider)) then
    raise exception 'INVALID_INPUT: a key is not an intake of this university' using errcode = '22023'; end if;
  if v_kind = 'course' then
    if exists (select from unnest(v_keys) k where not exists (select from catalogue.courses c where c.id = k and c.provider_id = p_provider)) then
      raise exception 'INVALID_INPUT: a key is not a course of this university' using errcode = '22023'; end if;
    select * into reg from pipeline.fee_schedule_registrations r where r.schedule_key = substr(p_operation, 14) for update;
    if reg.schedule_key is null or not exists (select from catalogue.provider_registrations pr where pr.provider_id = p_provider and pr.status = 'active'
                                                and lower(pr.registration_scheme) = 'cricos' and upper(btrim(pr.registration_code)) = upper(btrim(reg.provider_cricos))) then
      raise exception 'INVALID_INPUT: no such fee list registration for this university' using errcode = '22023'; end if;
    if cardinality(v_keys) > 0 and (jsonb_typeof(p_source) is distinct from 'object' or coalesce(p_source->>'sha256', '') !~ '^[0-9a-f]{64}$'
        or not exists (select from pipeline.evidence_artifacts e where e.id::text = p_source->>'evidence_id' and e.content_hash = p_source->>'sha256'
                                                                  and e.source_url = reg.url and e.storage_path is not null)) then
      raise exception 'INVALID_INPUT: a fee scope pins the registration''s own stored document (evidence_id and sha256)' using errcode = '22023'; end if;
  end if;
  update pipeline.authorised_key_scopes s set state = 'retired', retired_at = now()
   where s.provider_id = p_provider and s.field = p_field and s.operation = p_operation and s.state = 'active' returning * into v_old;
  if cardinality(v_keys) > 0 then
    insert into pipeline.authorised_key_scopes (provider_id, field, operation, key_kind, keys, digest, authority, source, config_digest, reason, expires_at, created_by)
    values (p_provider, p_field, p_operation, v_kind, v_keys,
            md5(p_field || '|' || p_operation || '|' || array_to_string(v_keys, ',') || '|' || btrim(p_authority) || '|' || coalesce(p_source::text, '') || '|' || coalesce(p_expires::text, '')),
            btrim(p_authority), case when v_kind = 'course' then jsonb_build_object('evidence_id', p_source->>'evidence_id', 'sha256', p_source->>'sha256') end,
            security.field_rules_digest_v1(p_provider, p_field), left(btrim(p_reason), 500), p_expires, auth.uid())
    returning * into v_new;
    if v_kind = 'course' then  -- restricted for good once bound
      update pipeline.fee_schedule_registrations r set authorised_scope_required = true where r.schedule_key = reg.schedule_key and not r.authorised_scope_required;
    end if;
  end if;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values (case when v_kind = 'course' then 'fees' else 'd74' end, 'authorised_scope', p_provider::text || ':' || p_field || ':' || p_operation,
          jsonb_build_object('before', case when v_old.id is null then null else jsonb_build_object('id', v_old.id, 'keys', cardinality(v_old.keys), 'digest', v_old.digest, 'authority', v_old.authority) end,
                             'after', case when v_new.id is null then null else jsonb_build_object('id', v_new.id, 'keys', cardinality(v_new.keys), 'digest', v_new.digest, 'authority', v_new.authority,
                                                                                      'config_digest', v_new.config_digest, 'source', v_new.source, 'expires_at', v_new.expires_at) end,
                             'reason', btrim(p_reason), 'change_ref', 'CF-247 s2024 Engine-AuthorisedKeyScope'),
          auth.uid());
  return jsonb_build_object('ok', true, 'provider_id', p_provider, 'field', p_field, 'operation', p_operation, 'id', v_new.id,
                            'keys', coalesce(cardinality(v_new.keys), 0), 'digest', v_new.digest, 'config_digest', v_new.config_digest, 'retired', v_old.id);
end $f$;
revoke all on function security.authorised_key_scope_set_v1(uuid, text, text, uuid[], text, timestamptz, jsonb, text) from public, anon, authenticated;

create or replace function security.authorised_key_scope_check_v1(p_provider uuid, p_field text, p_operation text, p_evidence uuid, p_sha256 text)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2024: the current scope of one operation, or the reason there is none (checked at preview and again at commit)
declare s pipeline.authorised_key_scopes;
begin
  select * into s from pipeline.authorised_key_scopes a
   where a.provider_id = p_provider and a.field = p_field and a.operation = p_operation and a.state = 'active';
  if s.id is null then
    return jsonb_build_object('problem', 'AUTHORISED_SCOPE_MISSING'); end if;
  if s.expires_at is not null and s.expires_at <= now() then
    return jsonb_build_object('problem', 'AUTHORISED_SCOPE_EXPIRED', 'id', s.id); end if;
  if s.source is not null and ((s.source->>'evidence_id') is distinct from p_evidence::text or (s.source->>'sha256') is distinct from p_sha256) then
    return jsonb_build_object('problem', 'AUTHORISED_SCOPE_SOURCE_CHANGED', 'id', s.id); end if;
  if s.config_digest is distinct from security.field_rules_digest_v1(p_provider, p_field) then
    return jsonb_build_object('problem', 'AUTHORISED_SCOPE_CONFIG_CHANGED', 'id', s.id); end if;
  return jsonb_build_object('problem', null, 'id', s.id, 'keys', to_jsonb(s.keys), 'digest', s.digest, 'authority', s.authority, 'config_digest', s.config_digest);
end $f$;
revoke all on function security.authorised_key_scope_check_v1(uuid, text, text, uuid, text) from public, anon, authenticated;

-- The s2023 entry points now use the shared table (same signatures)
create or replace function security.d74_authorised_scope_set_v1(p_provider uuid, p_field text, p_keys uuid[], p_authority text, p_expires timestamptz, p_reason text)
returns jsonb language sql security definer set search_path = '' as $f$
  select security.authorised_key_scope_set_v1(p_provider, p_field, 'd74', p_keys, p_authority, p_expires, null, p_reason)  -- CF-247 s2024
$f$;
revoke all on function security.d74_authorised_scope_set_v1(uuid, text, uuid[], text, timestamptz, text) from public, anon, authenticated;

create or replace function security.d74_authorised_scope_v1(p_provider uuid, p_field text)
returns table (scope_id bigint, keys uuid[], digest text, authority text)
language sql stable security definer set search_path = '' as $f$
  -- CF-247 s2024: the current D74 scope (active, unexpired, same effective configuration); none means nothing is written
  select (c->>'id')::bigint, array(select jsonb_array_elements_text(c->'keys'))::uuid[], c->>'digest', c->>'authority'
    from security.authorised_key_scope_check_v1(p_provider, p_field, 'd74', null, null) c
   where c->>'problem' is null
$f$;
revoke all on function security.d74_authorised_scope_v1(uuid, text) from public, anon, authenticated;

create or replace function security.fee_schedule_scope_status_v1(p_schedule text)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2024: a fee registration's scope as the preview, dispatch and commit see it
declare reg pipeline.fee_schedule_registrations; v_provider uuid; ev pipeline.evidence_artifacts;
begin
  select * into reg from pipeline.fee_schedule_registrations r where r.schedule_key = p_schedule;
  if reg.schedule_key is null then return jsonb_build_object('problem', 'NO_SUCH_REGISTRATION'); end if;
  select pr.provider_id into v_provider from catalogue.provider_registrations pr where pr.status = 'active' and lower(pr.registration_scheme) = 'cricos'
     and upper(btrim(pr.registration_code)) = upper(btrim(reg.provider_cricos)) limit 1;
  if not reg.authorised_scope_required then return jsonb_build_object('restricted', false); end if;
  return jsonb_build_object('restricted', true) || security.authorised_key_scope_check_v1(v_provider, 'fees', 'fee_schedule:' || p_schedule,
    (select (s.source->>'evidence_id')::uuid from pipeline.authorised_key_scopes s where s.operation = 'fee_schedule:' || p_schedule and s.state = 'active' and s.provider_id = v_provider),
    (select s.source->>'sha256' from pipeline.authorised_key_scopes s where s.operation = 'fee_schedule:' || p_schedule and s.state = 'active' and s.provider_id = v_provider));
end $f$;
revoke all on function security.fee_schedule_scope_status_v1(text) from public, anon, authenticated;

-- D74 term-row source (s2023): the scope's digest and authority are carried into each row's quote (and so into its receipt)
do $g$
declare d text; n int;
begin
  d := pg_get_functiondef('security.d74_deadline_term_row_proofs_v1(uuid,uuid,integer)'::regprocedure);
  if position('CF-247 s2024' in d) = 0 then
    n := (length(d) - length(replace(d, 'select a.keys into v_scope from security.d74_authorised_scope_v1(p_provider, ''deadline'') a;', ''))) / length('select a.keys into v_scope from security.d74_authorised_scope_v1(p_provider, ''deadline'') a;');
    if n <> 1 then raise exception 's2024: term-row scope anchor found % times', n; end if;
    d := replace(d, 'select a.keys into v_scope from security.d74_authorised_scope_v1(p_provider, ''deadline'') a;',
      'select a.keys, '' [scope '' || a.scope_id || '' '' || a.digest || '' '' || a.authority || '']'' into v_scope, v_scope_tag from security.d74_authorised_scope_v1(p_provider, ''deadline'') a;  -- CF-247 s2024');
    d := replace(d, 'v_scope uuid[]; v_has_scope boolean;', 'v_scope uuid[]; v_has_scope boolean; v_scope_tag text;');
    n := (length(d) - length(replace(d, ' || '' [term row '' || coalesce(j.tp->>''start_source'', '''') || '']'', 1500),', ''))) / length(' || '' [term row '' || coalesce(j.tp->>''start_source'', '''') || '']'', 1500),');
    if n <> 1 then raise exception 's2024: term-row quote anchor found % times', n; end if;
    d := replace(d, ' || '' [term row '' || coalesce(j.tp->>''start_source'', '''') || '']'', 1500),',
                    ' || '' [term row '' || coalesce(j.tp->>''start_source'', '''') || '']'' || coalesce(v_scope_tag, ''''), 1500),');
    execute d;
  end if;
end $g$;

-- Fee route: the commit (verified apply) and the automatic dispatch (brain step) check the scope; never unrestricted once bound
do $g$
declare d text; n int; md text; a text;
  procedure_anchor constant text := '  perform pg_advisory_xact_lock(security.course_fee_writer_key_v1(fee_source.provider_id));';
  filter_anchor constant text := '    and not exists(select from catalogue.course_fees f where f.course_id=x.course_id and f.status=''active''';
  receipt_anchor constant text := '''quote'',f.into_witness,''year_context'',p_year_context,';
begin
  d := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
  md := md5(d);
  if position('CF-247 s2024' in d) = 0 then
    if md <> '1ff40b96072d3fd451b8555f58c80e0e' then raise exception 's2024: verified apply is not the expected version (%)', md; end if;
    foreach a in array array[procedure_anchor, filter_anchor, receipt_anchor, '  v_hdr_ok boolean := false;'] loop
      n := (length(d) - length(replace(d, a, ''))) / length(a);
      if n <> 1 then raise exception 's2024: apply anchor found % times: %', n, a; end if;
    end loop;
    d := replace(d, '  v_hdr_ok boolean := false;', '  v_hdr_ok boolean := false;' || chr(10) || '  v_scope jsonb;  -- CF-247 s2024');
    d := replace(d, '  perform pg_advisory_xact_lock(security.course_fee_writer_key_v1(fee_source.provider_id));',
      '  -- CF-247 s2024 Engine-AuthorisedKeyScope: a restricted registration applies only listed keys under its current scope (never unrestricted)' || chr(10) ||
      '  if reg.authorised_scope_required then' || chr(10) ||
      '    v_scope := security.authorised_key_scope_check_v1(fee_source.provider_id, ''fees'', ''fee_schedule:'' || reg.schedule_key, retained.id, p_sha256);' || chr(10) ||
      '    if v_scope->>''problem'' is not null then return jsonb_build_object(''applied'',0,''reason'',v_scope->>''problem''); end if;' || chr(10) ||
      '  end if;' || chr(10) ||
      '  perform pg_advisory_xact_lock(security.course_fee_writer_key_v1(fee_source.provider_id));');
    d := replace(d, '    and not exists(select from catalogue.course_fees f where f.course_id=x.course_id and f.status=''active''',
      '    and (v_scope is null or x.course_id::text in (select jsonb_array_elements_text(v_scope->''keys'')))  /* CF-247 s2024: OUT_OF_AUTHORISED_SCOPE rows are never written */' || chr(10) ||
      '    and not exists(select from catalogue.course_fees f where f.course_id=x.course_id and f.status=''active''');
    d := replace(d, '''quote'',f.into_witness,''year_context'',p_year_context,',
      '''quote'',f.into_witness,''year_context'',p_year_context,''authorised_scope'',case when v_scope is not null then jsonb_build_object(''id'',v_scope->''id'',''digest'',v_scope->>''digest'',''authority'',v_scope->>''authority'',''config_digest'',v_scope->>''config_digest'') end,  /* CF-247 s2024 */');
    d := replace(d, '''publication'',case when cardinality(courses)>0', '''authorised_scope'',v_scope,''publication'',case when cardinality(courses)>0');
    execute d;
  end if;

  d := pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure);
  md := md5(d);
  if position('CF-247 s2024' in d) = 0 then
    if md <> '38249e63208ddbb1da0d7eebdfaf892e' then raise exception 's2024: brain fee step is not the expected version (%)', md; end if;
    n := (length(d) - length(replace(d, '  if artifact.id is null then', ''))) / length('  if artifact.id is null then');
    if n <> 1 then raise exception 's2024: brain anchor found % times', n; end if;
    d := replace(d, '  if artifact.id is null then',
      '  -- CF-247 s2024: a restricted registration is dispatched (preview, retry or apply) only under its current scope for this pinned copy' || chr(10) ||
      '  if reg.authorised_scope_required and artifact.id is not null then' || chr(10) ||
      '    reason := security.authorised_key_scope_check_v1(gap.provider_id, ''fees'', ''fee_schedule:'' || reg.schedule_key, artifact.id, artifact.content_hash)->>''problem'';' || chr(10) ||
      '    if reason is not null then return security.brain_fee_schedule_hold_v1(p_gap, gap.provider_id, work.reporting_year, reason); end if;' || chr(10) ||
      '  end if;' || chr(10) ||
      '  if artifact.id is null then');
    execute d;
  end if;
end $g$;

-- Read-back
do $rb$
begin
  if position('CF-247 s2024' in pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) = 0
     or position('CF-247 s2024' in pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure)) = 0
     or position('CF-247 s2024' in pg_get_functiondef('security.d74_deadline_term_row_proofs_v1(uuid,uuid,integer)'::regprocedure)) = 0
     or position('authorised_key_scope_set_v1' in pg_get_functiondef('security.d74_authorised_scope_set_v1(uuid,text,uuid[],text,timestamptz,text)'::regprocedure)) = 0 then
    raise exception 's2024 read-back failed'; end if;
  if security.field_rules_digest_v1(null, 'fees') !~ '^[0-9a-f]{32}$' then raise exception 's2024 read-back: digest'; end if;
end $rb$;
