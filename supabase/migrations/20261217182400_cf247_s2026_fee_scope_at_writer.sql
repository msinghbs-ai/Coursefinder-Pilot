-- CF-247 s2026 Engine-AuthorisedKeyScope completion for the fee route (approved by name, Admin #3592; PC-V743-ACCEPT-1316 #3607, #3617)
-- 1. The native fee writer refuses a restricted registration unless the verified apply called it under the current scope (id and
--    digest in the transaction), and refuses any row whose course the scope does not list (direct, native and retry callers alike).
-- 2. The scope is bound to the fee work at its first step; a replaced or changed scope holds the work, and the commit requires the
--    scope bound at preview to still be the current one.
-- 3. Every scope has an expiry; a fee scope's configuration digest also covers its registration and the source's qualification.
-- No provider, course or value in code.
-- Replaces: nothing
-- Retires: nothing

alter table pipeline.brain_fee_schedule_work add column if not exists authorised_scope jsonb;
comment on column pipeline.brain_fee_schedule_work.authorised_scope is 'CF-247 s2026: the authorised key scope (id, digest) bound at this work''s first step; the commit requires it to be current.';

create or replace function security.authorised_scope_config_digest_v1(p_provider uuid, p_field text, p_operation text)
returns text language sql stable security definer set search_path = '' as $f$
  -- CF-247 s2026: the field rules digest; for a fee scope also the registration's own parameters and its source's qualification
  select case when p_operation like 'fee_schedule:%' then
    md5(security.field_rules_digest_v1(p_provider, p_field) || '|' || coalesce((
      select jsonb_build_object('url', r.url, 'fee_year', r.fee_year, 'basis', r.basis, 'fee_period', r.fee_period, 'printed_period', r.printed_period,
                                'codes', r.codes, 'amount_header_quote', r.amount_header_quote, 'bare_amounts', r.bare_amounts, 'header_regex', r.header_regex,
                                'format', r.format, 'periods_per_year', r.periods_per_year, 'skip_vet', r.skip_vet, 'state', r.state, 'capture_only', r.capture_only,
                                'qualification', (select jsonb_agg(q.id order by q.id) from pipeline.sources s join pipeline.course_fact_source_qualifications q on q.source_id = s.id
                                                   where s.source_type = 'provider_fee_schedule' and s.provider_id = p_provider and s.url = r.url and s.status = 'active'
                                                     and q.qualification_status = 'qualified'))::text
        from pipeline.fee_schedule_registrations r where r.schedule_key = substr(p_operation, 14)), 'no registration'))
  else security.field_rules_digest_v1(p_provider, p_field) end
$f$;
revoke all on function security.authorised_scope_config_digest_v1(uuid, text, text) from public, anon, authenticated;

-- Guarded edits (each anchor must occur exactly once; each function's live body is pinned by md5)
do $g$
declare d text; n int; md text; a text; b text;
begin
  -- 1. scope setter: an expiry is required; the fee digest covers the registration
  d := pg_get_functiondef('security.authorised_key_scope_set_v1(uuid,text,text,uuid[],text,timestamptz,jsonb,text)'::regprocedure);
  if position('CF-247 s2026' in d) = 0 then
    a := $a$  if p_expires is not null and p_expires <= now() then raise exception 'INVALID_INPUT: the expiry is in the past' using errcode = '22023'; end if;$a$;
    b := $a$            security.field_rules_digest_v1(p_provider, p_field), left(btrim(p_reason), 500), p_expires, auth.uid())$a$;
    if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 or (length(d) - length(replace(d, b, ''))) / length(b) <> 1 then raise exception 's2026: setter anchors'; end if;
    d := replace(d, a, a || chr(10) || $a$  if coalesce(cardinality(p_keys), 0) > 0 and p_expires is null then raise exception 'INVALID_INPUT: a scope has an expiry' using errcode = '22023'; end if;  -- CF-247 s2026$a$);
    d := replace(d, b, $a$            security.authorised_scope_config_digest_v1(p_provider, p_field, p_operation), left(btrim(p_reason), 500), p_expires, auth.uid())  -- CF-247 s2026$a$);
    execute d;
  end if;

  -- 2. scope check: same digest function; a scope with no expiry is not current
  d := pg_get_functiondef('security.authorised_key_scope_check_v1(uuid,text,text,uuid,text)'::regprocedure);
  if position('CF-247 s2026' in d) = 0 then
    a := $a$  if s.config_digest is distinct from security.field_rules_digest_v1(p_provider, p_field) then$a$;
    b := $a$  if s.expires_at is not null and s.expires_at <= now() then$a$;
    if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 or (length(d) - length(replace(d, b, ''))) / length(b) <> 1 then raise exception 's2026: check anchors'; end if;
    d := replace(d, a, $a$  if s.config_digest is distinct from security.authorised_scope_config_digest_v1(p_provider, p_field, p_operation) then  -- CF-247 s2026$a$);
    d := replace(d, b, $a$  if s.expires_at is null or s.expires_at <= now() then  -- CF-247 s2026: no expiry is not current$a$);
    execute d;
  end if;

  -- 3. native writer: a restricted registration only under the verified apply's current scope, listed courses only
  d := pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure);
  md := md5(d);
  if position('CF-247 s2026' in d) = 0 then
    if md <> '0382d576c1846793fc66a6a168f58c7b' then raise exception 's2026: native writer is not the expected version (%)', md; end if;
    a := $a$     and upper(btrim(fr.provider_cricos))=upper(btrim(p_provider_cricos));  -- v7.2 close (COORD addition): alias fr, not the loop variable r (42702)$a$;
    if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2026: native anchor'; end if;
    d := replace(d, a, a || chr(10) || $a$  -- CF-247 s2026 Engine-AuthorisedKeyScope: a restricted list is written only by the verified apply, under its current scope, for listed courses
  if coalesce(v_reg.authorised_scope_required, false) then
    if nullif(current_setting('cf.authorised_scope_commit', true), '') is null
       or not exists (select 1 from pipeline.authorised_key_scopes s where s.operation = 'fee_schedule:' || v_reg.schedule_key and s.state = 'active'
                        and s.expires_at > now() and s.id::text || ':' || s.digest = current_setting('cf.authorised_scope_commit', true)) then
      raise exception 'AUTHORISED_SCOPE_REQUIRED: a restricted fee list is written only by the verified apply under its current scope' using errcode = '42501';
    end if;
    if exists (select 1 from jsonb_array_elements(p_rows) x
                where not exists (select 1 from pipeline.authorised_key_scopes s where s.id::text || ':' || s.digest = current_setting('cf.authorised_scope_commit', true)
                                    and (x->>'course_id') = any (s.keys::text[]))) then
      raise exception 'OUT_OF_AUTHORISED_SCOPE: a row names a course the scope does not list' using errcode = '42501';
    end if;
  end if;$a$);
    execute d;
  end if;

  -- 4. verified apply: the scope bound at preview must be current; the native writer is told which scope it runs under
  d := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
  md := md5(d);
  if position('CF-247 s2026' in d) = 0 then
    if md <> 'deae7eb778529dd2082090e9e0559c7c' then raise exception 's2026: verified apply is not the expected version (%)', md; end if;
    a := $a$  native_result:=public.svc_fee_schedule_apply(p_provider_cricos,p_fee_year,retained.storage_path,reg.url,p_sha256,p_schedule,eligible);$a$;
    if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2026: apply anchor'; end if;
    d := replace(d, a, $a$  -- CF-247 s2026: the scope bound to the work at preview must still be the current one
  if v_scope is not null then
    if not exists (select from pipeline.brain_fee_schedule_work w where (w.provider_id, w.schedule_key, w.evidence_id, w.sha256) = (fee_source.provider_id, p_schedule, retained.id, p_sha256)
                   and w.authorised_scope->>'id' = v_scope->>'id' and w.authorised_scope->>'digest' = v_scope->>'digest') then
      return jsonb_build_object('applied',0,'reason','AUTHORISED_SCOPE_NOT_BOUND_AT_PREVIEW');
    end if;
    perform set_config('cf.authorised_scope_commit', (v_scope->>'id') || ':' || (v_scope->>'digest'), true);
  end if;
$a$ || a || chr(10) || $a$  perform set_config('cf.authorised_scope_commit', '', true);  -- CF-247 s2026$a$);
    execute d;
  end if;

  -- 5. brain dispatch: bind the scope at the work's first step; a replaced or changed scope holds the work
  d := pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure);
  md := md5(d);
  if position('CF-247 s2026' in d) = 0 then
    if md <> 'f686e2fa8362b2a4828710ab7de8264f' then raise exception 's2026: brain fee step is not the expected version (%)', md; end if;
    a := $a$    if reason is not null then return security.brain_fee_schedule_hold_v1(p_gap, gap.provider_id, work.reporting_year, reason); end if;
  end if;$a$;
    b := $a$  reason text;
begin$a$;
    if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 or (length(d) - length(replace(d, b, ''))) / length(b) <> 1 then raise exception 's2026: brain anchors'; end if;
    d := replace(d, b, $a$  reason text;
  v_scope_now jsonb;  -- CF-247 s2026
begin$a$);
    d := replace(d, a, $a$    if reason is not null then return security.brain_fee_schedule_hold_v1(p_gap, gap.provider_id, work.reporting_year, reason); end if;
    -- CF-247 s2026: the scope is bound to this work at its first step; a replaced or changed scope holds it (never carried over)
    v_scope_now := security.authorised_key_scope_check_v1(gap.provider_id, 'fees', 'fee_schedule:' || reg.schedule_key, artifact.id, artifact.content_hash);
    if work.authorised_scope is null then
      update pipeline.brain_fee_schedule_work set authorised_scope = jsonb_build_object('id', v_scope_now->'id', 'digest', v_scope_now->>'digest') where gap_id = p_gap;
    elsif work.authorised_scope->>'id' is distinct from v_scope_now->>'id' or work.authorised_scope->>'digest' is distinct from v_scope_now->>'digest' then
      return security.brain_fee_schedule_hold_v1(p_gap, gap.provider_id, work.reporting_year, 'AUTHORISED_SCOPE_CHANGED_SINCE_PREVIEW');
    end if;
  end if;$a$);
    execute d;
  end if;
end $g$;

do $rb$
begin
  if position('CF-247 s2026' in pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure)) = 0
     or position('CF-247 s2026' in pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) = 0
     or position('CF-247 s2026' in pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure)) = 0
     or position('CF-247 s2026' in pg_get_functiondef('security.authorised_key_scope_set_v1(uuid,text,text,uuid[],text,timestamptz,jsonb,text)'::regprocedure)) = 0
     or position('CF-247 s2026' in pg_get_functiondef('security.authorised_key_scope_check_v1(uuid,text,text,uuid,text)'::regprocedure)) = 0 then
    raise exception 's2026 read-back failed'; end if;
  -- an existing D74 scope keeps its digest (the D74 digest is unchanged)
  if exists (select from pipeline.authorised_key_scopes s where s.state = 'active' and s.operation = 'd74'
              and s.config_digest is distinct from security.authorised_scope_config_digest_v1(s.provider_id, s.field, s.operation)
              and s.config_digest = security.field_rules_digest_v1(s.provider_id, s.field)) then
    raise exception 's2026 read-back: D74 digest changed'; end if;
end $rb$;
