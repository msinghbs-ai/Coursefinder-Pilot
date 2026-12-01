-- CF-247 s1386 (S1-Build; Platform Admin 29 Nov 2026 21:59 AEDT, PC-20261129-GOVERNED-INTAKE-CONNECTOR, globalED PIM v7.0): the governed intake
-- connector. Removes the manual GitHub Actions dispatch for routine data intake by extending the existing drop-off (s1344 dot-intake,
-- s1351 capability) to every authorised data producer, with Preview, Submit, Receipt and Status. Acceptance reference: LCB 109462J (s3-aer
-- structured intake 29 Nov 2026 21:06 AEDT, row 266e3ca5 active) and S2-AER's READY_FOR_PICKUP submissions.
-- Reused, not duplicated: the capability table and token rules (s1351), the dot-intake endpoint and private bucket (s1344), the structured
-- intake writer security.structured_intake_submit_v1 and its submitter and content keys (s1321), the worker's proof on stored copies and the
-- existing admission rules, locks and Layer 4. No second admission engine, queue, job, dashboard, bucket, account or storage policy.
--   * pipeline.data_intake_capabilities gains submitter (the producer's name; the s1351 producer column stays 'dot', its drop-off kind), domains
--     (aer, scholarship), course_ids (the producer's claimed courses, optional) and any_package (many packages, each named <package>.<name>,
--     until expiry). pipeline.data_intake_packages gains submitter; packages of producers other than DOT use producer 'intake'.
--   * public.admin_data_intake_capability_issue_v2: the Platform Admin (or the service role) issues a producer capability; the producer must be in
--     data_intake.producers (new G2 list), the provider in the country, the domains supported, every claimed course the provider's.
--   * public.svc_data_intake_v1 (replaced whole, guarded by its live md5 029d5fd2): the capability's scope is enforced on every call (producer,
--     country, provider, package prefix, domain, claimed courses); expired and revoked capabilities are named; preview runs every finalise check
--     and the structured intake writer inside a sub-transaction that is always rolled back (nothing is stored or written) and reports locks,
--     active rows and the bound page per candidate; status adds each candidate's proof and admission outcome.
-- Security: the token stays a 256-bit random value kept only as its SHA-256; the endpoint uses the service role server-side only and never
-- returns it; callers send no SQL. G1: no job. G2: data_intake.producers is a setting. G3: not the consumer API (75/48 asserted). Nothing is
-- dropped or deleted; constraints are only added.
-- Replaces: the DOT-only producer of public.svc_data_intake_v1 and the hand-started Structured intake workflow for routine submissions (the
-- workflow stays for files kept in the admin repository).
-- Retires: nothing.
create temp table s1386_guard on commit drop as
select (select count(*) from cron.job where active) as cron_before, (select count(*) from pipeline.manual_locks) as locks_before;

do $e$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if md5(pg_get_functiondef('public.svc_data_intake_v1(text,jsonb)'::regprocedure)) not in ('029d5fd2999c78193b8fcfddf001a76b')
     and position('s1386' in pg_get_functiondef('public.svc_data_intake_v1(text,jsonb)'::regprocedure)) = 0 then
    raise exception 'pre-check: public.svc_data_intake_v1 changed since it was read (live md5 029d5fd2)';
  end if;
  if md5(pg_get_functiondef('security.structured_intake_submit_v1(text,text,jsonb,text)'::regprocedure)) <> 'c0d2db3587060573c03c88104219994d' then
    raise exception 'pre-check: security.structured_intake_submit_v1 changed since it was read (live md5 c0d2db35)';
  end if;
end $e$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, sort, section, used_by, reason) values
  ('pipeline', 'data_intake.producers', 'Data intake: producers that may hold a capability',
   'The data producers the Platform Admin may issue an intake capability to (lower-case names). A producer not in this list is never issued one; one already issued keeps working until it expires or is revoked.',
   'list', '["dot", "s2-aer", "s3-aer", "s3-aer-chatgpt", "s3-scholarship-chatgpt"]'::jsonb, 'producers', 1595, 'Services & limits',
   'public.admin_data_intake_capability_issue_v2', 'CF-247 s1386, Platform Admin 29 Nov 2026 21:59 AEDT (PC-20261129-GOVERNED-INTAKE-CONNECTOR)')
on conflict do nothing;

alter table pipeline.data_intake_capabilities
  add column if not exists submitter text check (submitter is null or submitter ~ '^[a-z0-9][a-z0-9_-]{1,40}$'),
  add column if not exists domains text[] not null default array['aer', 'scholarship']::text[]
    check (cardinality(domains) between 1 and 2 and domains <@ array['aer', 'scholarship']::text[]),
  add column if not exists course_ids uuid[] check (course_ids is null or cardinality(course_ids) between 1 and 500),
  add column if not exists any_package boolean not null default false;
comment on column pipeline.data_intake_capabilities.submitter is 'CF-247 s1386: the data producer holding the capability (its structured intake submitter); null is DOT (s1351).';
comment on column pipeline.data_intake_capabilities.domains is 'CF-247 s1386: the candidate domains the capability may submit (aer, scholarship).';
comment on column pipeline.data_intake_capabilities.course_ids is 'CF-247 s1386: the producer''s claimed courses of the provider; null is every course of the provider.';
comment on column pipeline.data_intake_capabilities.any_package is 'CF-247 s1386: true lets the holder open many packages named <package>.<name> until the capability expires; false is the one package of s1351.';
alter table pipeline.data_intake_packages
  add column if not exists submitter text check (submitter is null or submitter ~ '^[a-z0-9][a-z0-9_-]{1,40}$');
comment on column pipeline.data_intake_packages.submitter is 'CF-247 s1386: the producer that opened the package (null is DOT); packages of other producers carry producer intake.';

create or replace function public.admin_data_intake_capability_issue_v2(p_submitter text, p_country text, p_provider_id uuid, p_domains text[],
  p_course_ids uuid[], p_package text, p_any_package boolean, p_hours int, p_reason text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_by uuid; v_token text; v_id uuid; v_max int := security.pipeline_num_v1('data_intake.capability_max_hours', 48)::int; v_exp timestamptz;
        v_sub text := lower(btrim(coalesce(p_submitter, ''))); v_doms text[]; v_bad int;
begin
  -- definer function: current_user is always the owner here, so the caller is told by the request (service role, a signed-in rank, or a direct
  -- database session with no request user, such as the SQL editor)
  if coalesce(auth.role(), '') = 'service_role' or (auth.uid() is null and session_user = 'postgres') then v_by := security.system_actor_id();
  elsif auth.uid() is not null and security.current_role_rank() >= 6 then v_by := auth.uid();
  else raise exception 'platform admin required' using errcode = '42501'; end if;
  if coalesce(length(btrim(p_reason)), 0) < 8 then raise exception 'INVALID_INPUT: a reason of at least 8 characters'; end if;
  if p_hours is null or p_hours < 1 or p_hours > v_max then raise exception 'INVALID_INPUT: hours 1 to %', v_max; end if;
  if v_sub !~ '^[a-z0-9][a-z0-9_-]{1,40}$' or not exists (
       select 1 from pipeline.platform_toolset_settings s, jsonb_array_elements_text(case when jsonb_typeof(s.value) = 'array' then s.value else '[]'::jsonb end) e
        where s.toolset_key = 'pipeline' and s.key = 'data_intake.producers' and e = v_sub) then
    raise exception 'INVALID_INPUT: % is not a producer in data_intake.producers', v_sub;
  end if;
  if upper(coalesce(p_country, '')) !~ '^[A-Z]{2}$' or coalesce(p_package, '') !~ '^[a-z0-9][a-z0-9._-]{2,80}$' then raise exception 'INVALID_INPUT: country and package'; end if;
  if not exists (select 1 from catalogue.providers p join ref.countries k on k.id = p.country_id where p.id = p_provider_id and k.iso_alpha2 = upper(p_country)) then
    raise exception 'INVALID_INPUT: provider_id is not a provider in country %', upper(p_country);
  end if;
  select array_agg(distinct lower(d)) into v_doms from unnest(coalesce(p_domains, array['aer']::text[])) d;
  if v_doms is null or not (v_doms <@ array['aer', 'scholarship']::text[]) then raise exception 'INVALID_INPUT: domains are aer and/or scholarship (other fields have no intake writer yet)'; end if;
  if p_course_ids is not null then
    select count(*) into v_bad from unnest(p_course_ids) c where not exists (select 1 from catalogue.courses x where x.id = c and x.provider_id = p_provider_id);
    if v_bad > 0 or cardinality(p_course_ids) not between 1 and 500 then raise exception 'INVALID_INPUT: claimed courses must be 1 to 500 courses of the provider (% are not)', v_bad; end if;
  end if;
  if not coalesce(p_any_package, false) and exists (select 1 from pipeline.data_intake_packages d where d.provider_id = p_provider_id and d.package = p_package
               and coalesce(d.submitter, 'dot') = v_sub and d.status <> 'uploading') then
    raise exception 'INVALID_INPUT: package % is already finalised; name a new package', p_package;
  end if;
  v_token := 'dic_' || encode(extensions.gen_random_bytes(32), 'hex');  -- 256 random bits; only its SHA-256 is kept
  v_exp := now() + make_interval(hours => p_hours);
  insert into pipeline.data_intake_capabilities (token_sha256, country, provider_id, package, max_bytes, expires_at, issued_by, issue_reason,
                                                 submitter, domains, course_ids, any_package)
  values (encode(extensions.digest(v_token, 'sha256'), 'hex'), upper(p_country), p_provider_id, p_package,
          least(security.pipeline_num_v1('data_intake.capability_max_bytes', 26214400), security.pipeline_num_v1('data_intake.max_bytes', 26214400))::bigint,
          v_exp, v_by, left(p_reason, 300), v_sub, v_doms, p_course_ids, coalesce(p_any_package, false))
  returning id into v_id;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('intake', 'data_intake_capability_issued', 'pipeline.data_intake_capabilities',
          jsonb_build_object('capability_id', v_id, 'submitter', v_sub, 'country', upper(p_country), 'provider_id', p_provider_id, 'domains', to_jsonb(v_doms),
                             'claimed_courses', coalesce(cardinality(p_course_ids), 0), 'package', p_package, 'any_package', coalesce(p_any_package, false),
                             'expires_at', v_exp, 'reason', left(p_reason, 300), 'change', 's1386'), v_by);
  return jsonb_build_object('capability_id', v_id, 'token', v_token, 'expires_at', v_exp, 'submitter', v_sub, 'country', upper(p_country), 'provider_id', p_provider_id,
                            'domains', to_jsonb(v_doms), 'claimed_courses', coalesce(cardinality(p_course_ids), 0),
                            'package', case when coalesce(p_any_package, false) then null else p_package end,
                            'package_prefix', case when coalesce(p_any_package, false) then p_package || '.' end,
                            'shown_once', 'The token is not stored; only its SHA-256 is kept.');
end $f$;
revoke all on function public.admin_data_intake_capability_issue_v2(text, text, uuid, text[], uuid[], text, boolean, int, text) from public, anon;
grant execute on function public.admin_data_intake_capability_issue_v2(text, text, uuid, text[], uuid[], text, boolean, int, text) to authenticated, service_role;
comment on function public.admin_data_intake_capability_issue_v2(text, text, uuid, text[], uuid[], text, boolean, int, text) is 'CF-247 s1386: issues one data-producer intake capability (Platform Admin or service role): producer in data_intake.producers, one provider in its country, domains, optional claimed courses, one package or many under a prefix; returns its token once and logs it.';

create or replace function public.svc_data_intake_v1(p_action text, p_args jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path to ''
as $f$
-- CF-247 s1344, s1351, s1386 (governed intake connector)
declare
  v_user uuid; v_prov uuid; v_cc text; v_pkg text; v_p record; v_out jsonb; v_missing int; v_bad int; v_root text; v_days int; v_exp timestamptz;
  v_cap pipeline.data_intake_capabilities%rowtype; v_capmax bigint;
  v_check boolean := p_action in ('precheck_upload', 'precheck_finalise', 'preview');
  v_act text := case when p_action = 'preview' then 'finalise' else replace(p_action, 'precheck_', '') end;
  -- s1386: the producer (its structured intake submitter), the package kind, and the capability's scope
  v_sub text := 'dot'; v_kind text := 'dot'; v_doms text[] := array['aer', 'scholarship']::text[]; v_courses uuid[]; v_any boolean := false;
  v_unsup int := 0; v_dom_bad int := 0; v_claim_bad int := 0; v_dry jsonb; v_cand jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  if p_action not in ('gate', 'precheck_upload', 'upload', 'precheck_finalise', 'finalise', 'preview', 'status') then
    raise exception 'INVALID_INPUT: action is gate, precheck_upload, upload, precheck_finalise, finalise, preview or status';
  end if;
  if security.pipeline_num_v1('data_intake.on', 0) < 1 then return jsonb_build_object('ok', false, 'held', 'HELD:SWITCHED_OFF'); end if;
  if p_args ? 'capability_sha256' then
    -- s1351: a capability instead of a signed-in user; s1386: expired and revoked are named, and its whole scope is enforced on every call
    select * into v_cap from pipeline.data_intake_capabilities c where c.token_sha256 = lower(coalesce(p_args->>'capability_sha256', ''));
    if v_cap.id is null then return jsonb_build_object('ok', false, 'held', 'HELD:CAPABILITY_INVALID'); end if;
    if v_cap.revoked_at is not null then return jsonb_build_object('ok', false, 'held', 'HELD:CAPABILITY_REVOKED'); end if;
    if v_cap.expires_at <= now() then return jsonb_build_object('ok', false, 'held', 'HELD:CAPABILITY_EXPIRED', 'expired_at', v_cap.expires_at); end if;
    v_user := v_cap.issued_by; v_exp := v_cap.expires_at; v_capmax := v_cap.max_bytes;
    v_sub := coalesce(v_cap.submitter, 'dot'); v_kind := case when v_sub = 'dot' then 'dot' else 'intake' end;
    v_doms := v_cap.domains; v_courses := v_cap.course_ids; v_any := v_cap.any_package;
    if v_any then
      -- many packages, each named <capability package>.<name>; the caller names the package
      if p_action <> 'gate' and left(coalesce(p_args->>'package', ''), length(v_cap.package) + 1) <> v_cap.package || '.' then
        return jsonb_build_object('ok', false, 'held', 'HELD:PACKAGE_OUT_OF_SCOPE', 'package_prefix', v_cap.package || '.');
      end if;
      p_args := p_args || jsonb_build_object('country', v_cap.country, 'provider_id', v_cap.provider_id);
    else
      p_args := p_args || jsonb_build_object('country', v_cap.country, 'provider_id', v_cap.provider_id, 'package', v_cap.package);
    end if;
    if p_action = 'gate' then
      update pipeline.data_intake_capabilities set uses = uses + 1, last_used_at = now() where id = v_cap.id;
    end if;
  else
    begin v_user := (p_args->>'user_id')::uuid; exception when others then v_user := null; end;
    -- the identity: an active dot_submitter assignment whose expiry is set and no further ahead than data_intake.role_max_days
    v_days := security.pipeline_num_v1('data_intake.role_max_days', 14)::int;
    select min(ur.expires_at) into v_exp from security.user_roles ur join security.roles r on r.code = ur.role_code
     where ur.user_id = v_user and ur.role_code = 'dot_submitter' and r.status = 'active' and (ur.expires_at is null or ur.expires_at > now());
    if v_user is null or not exists (select 1 from security.user_roles ur join security.roles r on r.code = ur.role_code
                                      where ur.user_id = v_user and ur.role_code = 'dot_submitter' and r.status = 'active'
                                        and (ur.expires_at is null or ur.expires_at > now())) then
      return jsonb_build_object('ok', false, 'held', 'HELD:NOT_DOT_SUBMITTER');
    end if;
    if exists (select 1 from security.user_roles ur where ur.user_id = v_user and ur.role_code = 'dot_submitter'
                and (ur.expires_at is null or ur.expires_at > now() + make_interval(days => v_days))) then
      return jsonb_build_object('ok', false, 'held', 'HELD:EXPIRY_NOT_BOUNDED', 'max_days', v_days);  -- no open-ended or over-long assignment
    end if;
  end if;
  if p_action = 'gate' then
    return jsonb_build_object('ok', true, 'producer', v_sub, 'expires_at', v_exp,
      'max_bytes', least(security.pipeline_num_v1('data_intake.max_bytes', 26214400)::bigint, coalesce(v_capmax, 9223372036854775807)),
      'scope', case when v_cap.id is null then null else jsonb_build_object('country', v_cap.country, 'provider_id', v_cap.provider_id,
                 'package', case when v_any then null else v_cap.package end, 'package_prefix', case when v_any then v_cap.package || '.' end,
                 'domains', to_jsonb(v_doms), 'claimed_courses', coalesce(cardinality(v_courses), 0)) end);
  end if;
  -- package identity: country, provider (in that country), package name; the path is derived, never taken from the caller
  v_cc := upper(coalesce(p_args->>'country', '')); v_pkg := coalesce(p_args->>'package', '');
  begin v_prov := (p_args->>'provider_id')::uuid; exception when others then v_prov := null; end;
  if v_cc !~ '^[A-Z]{2}$' or v_pkg !~ '^[a-z0-9][a-z0-9._-]{2,80}$' or v_prov is null then
    raise exception 'INVALID_INPUT: country (2 letters), provider_id and package (3 to 81 lower-case letters, digits, dot, dash or underscore)';
  end if;
  if not exists (select 1 from catalogue.providers p join ref.countries k on k.id = p.country_id where p.id = v_prov and k.iso_alpha2 = v_cc) then
    raise exception 'INVALID_INPUT: provider_id is not a provider in country %', v_cc;
  end if;
  v_root := v_sub || '/' || v_cc || '/' || v_prov::text || '/' || v_pkg || '/';
  if p_action <> 'status' and not v_check then
    perform pg_advisory_xact_lock(hashtextextended('data_intake:' || v_prov::text || ':' || v_pkg, 0));  -- one writer per package at a time
  end if;
  select * into v_p from pipeline.data_intake_packages where producer = v_kind and coalesce(submitter, 'dot') = v_sub and provider_id = v_prov and package = v_pkg;
  if p_action = 'status' then
    return jsonb_build_object('ok', true, 'producer', v_sub, 'package', v_pkg, 'status', coalesce(v_p.status, 'none'), 'receipt', v_p.receipt, 'error', v_p.error,
      'attempts', coalesce(v_p.attempts, 0), 'last_attempt_at', v_p.last_attempt_at,
      'files', (select count(*) from pipeline.data_intake_files f where f.package_id = v_p.id),
      -- s1386: each candidate's proof and admission outcome (structured intake), its Layer 4 item and its rows
      'candidates', (select coalesce(jsonb_agg(jsonb_build_object('key', i.candidate_key, 'domain', i.domain, 'course_code', i.candidate->>'course_code',
                        'status', i.status, 'reason', i.status_reason, 'review_item_id', i.review_item_id,
                        'review_status', (select r.status from pipeline.layer4_review_items r where r.id = i.review_item_id),
                        'rows', (select coalesce(jsonb_agg(jsonb_build_object('row_id', x.id, 'status', x.status) order by x.id), '[]'::jsonb)
                                   from catalogue.course_entry_requirements x where x.id = any(i.row_ids)),
                        'quotes', (select coalesce(jsonb_agg(q->>'quote'), '[]'::jsonb) from jsonb_array_elements(i.candidate->'proof') q),
                        'updated_at', i.updated_at) order by i.created_at, i.id), '[]'::jsonb)
                       from pipeline.structured_intake_items i where v_p.id is not null and i.submitter = v_sub and i.batch_ref = v_pkg));
  end if;
  if v_act = 'upload' then
    if coalesce(p_args->>'sha256', '') !~ '^[0-9a-f]{64}$' or coalesce(p_args->>'path', '') <> v_root || 'files/' || (p_args->>'sha256') || '.' || coalesce(p_args->>'ext', '')
       or coalesce(p_args->>'ext', '') not in ('pdf', 'html', 'json', 'jsonl', 'txt') or coalesce((p_args->>'bytes')::bigint, 0) < 1 then
      raise exception 'INVALID_INPUT: sha256, extension, size and stored path';
    end if;
    if v_p.id is not null and v_p.status <> 'uploading' then
      raise exception 'INVALID_INPUT: package % is finalised (%) and takes no more files', v_pkg, v_p.status;
    end if;
    if v_check then return jsonb_build_object('ok', true, 'path', p_args->>'path'); end if;
    if v_p.id is null then
      insert into pipeline.data_intake_packages (producer, submitter, country, provider_id, package, created_by)
      values (v_kind, case when v_sub = 'dot' then null else v_sub end, v_cc, v_prov, v_pkg, v_user)
      returning * into v_p;
    end if;
    insert into pipeline.data_intake_files (package_id, path, sha256, bytes, mime, source_url, uploaded_by)
    values (v_p.id, p_args->>'path', p_args->>'sha256', (p_args->>'bytes')::bigint, coalesce(p_args->>'mime', ''), nullif(p_args->>'source_url', ''), v_user)
    on conflict (package_id, sha256) do nothing;
    get diagnostics v_bad = row_count;
    update pipeline.data_intake_packages set updated_at = now() where id = v_p.id;
    return jsonb_build_object('ok', true, 'package', v_pkg, 'path', p_args->>'path', 'sha256', p_args->>'sha256', 'replay', v_bad = 0);
  end if;
  -- finalise (and preview): the READY manifest, written last
  if p_action <> 'preview' and (coalesce(p_args->>'manifest_sha256', '') !~ '^[0-9a-f]{64}$' or coalesce(p_args->>'manifest_path', '') <> v_root || 'manifest-' || (p_args->>'manifest_sha256') || '.json') then
    raise exception 'INVALID_INPUT: manifest sha256 and stored path';
  end if;
  if v_p.id is not null and v_p.status = 'received' then
    if p_action <> 'preview' and v_p.manifest_sha256 is distinct from p_args->>'manifest_sha256' then
      raise exception 'INVALID_INPUT: package % was finalised with another manifest (%); a changed manifest needs a new package', v_pkg, left(v_p.manifest_sha256, 12);
    end if;
    return jsonb_build_object('ok', true, 'package', v_pkg, 'status', 'received', 'replay', true, 'receipt', v_p.receipt);
  end if;
  if v_p.id is null and p_action <> 'preview' then raise exception 'INVALID_INPUT: package % has no uploaded files', v_pkg; end if;
  if v_p.status = 'refused' then raise exception 'INVALID_INPUT: package % was refused: %', v_pkg, v_p.error; end if;
  if jsonb_typeof(p_args->'manifest'->'files') <> 'array' or jsonb_typeof(p_args->'manifest'->'items') <> 'array' then
    raise exception 'INVALID_INPUT: the manifest has files and items arrays';
  end if;
  -- s1386: the capability's scope, before anything is stored: supported domains, the capability's domains and its claimed courses
  select count(*) filter (where coalesce(x->>'domain', '') not in ('aer', 'scholarship')),
         count(*) filter (where coalesce(x->>'domain', '') in ('aer', 'scholarship') and not (x->>'domain' = any(v_doms))),
         count(*) filter (where v_courses is not null
                            and not coalesce(case when coalesce(x->>'course_id', '') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
                                                  then (x->>'course_id')::uuid = any(v_courses) end, false))
    into v_unsup, v_dom_bad, v_claim_bad from jsonb_array_elements(p_args->'manifest'->'items') x;
  if v_unsup > 0 then
    return jsonb_build_object('ok', false, 'held', 'HELD:UNSUPPORTED_DOMAIN', 'package', v_pkg, 'items_unsupported_domain', v_unsup, 'supported', jsonb_build_array('aer', 'scholarship'));
  end if;
  if v_dom_bad > 0 or v_claim_bad > 0 then
    return jsonb_build_object('ok', false, 'held', 'HELD:OUT_OF_SCOPE', 'package', v_pkg, 'items_domain_out_of_scope', v_dom_bad, 'items_course_not_claimed', v_claim_bad,
                              'domains', to_jsonb(v_doms));
  end if;
  select count(*) into v_missing from jsonb_array_elements(p_args->'manifest'->'files') m
   where not exists (select 1 from pipeline.data_intake_files f where f.package_id = v_p.id and f.sha256 = m->>'sha256');
  select count(*) into v_bad from jsonb_array_elements(p_args->'manifest'->'items') x where coalesce(x->>'provider_id', '') <> v_prov::text;
  if p_action = 'preview' then
    -- s1386: every check finalise makes, and the structured intake writer itself, in a sub-transaction that is always rolled back: nothing is stored
    begin
      v_dry := security.structured_intake_submit_v1(v_sub, v_pkg, p_args->'manifest'->'items', 'preview ' || v_root);
      raise exception using errcode = 'P0386', message = 'preview rolled back';
    exception when sqlstate 'P0386' then null;
    end;
    select coalesce(jsonb_agg(jsonb_build_object('key', coalesce(x->>'provisional_key', x->>'candidate_key'), 'domain', x->>'domain', 'course_code', x->>'course_code',
             'manual_lock', exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('entry_requirements', 'all')),
             'active_entry_rows', (select count(*) from catalogue.course_entry_requirements r where r.course_id = c.id and r.status = 'active'),
             'bound_page', (select g.url from pipeline.coverage_course_pages g where g.course_id = c.id limit 1),
             'proof_pages_bound', (select count(*) from jsonb_array_elements(x->'proof') q join pipeline.coverage_course_pages g on g.course_id = c.id and g.url = q->>'final_url'))), '[]'::jsonb)
      into v_cand
      from jsonb_array_elements(p_args->'manifest'->'items') x
      left join catalogue.courses c on c.id = case when coalesce(x->>'course_id', '') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (x->>'course_id')::uuid end
                                   and c.provider_id = v_prov;
    return jsonb_build_object('ok', v_missing = 0 and v_bad = 0 and coalesce(jsonb_array_length(v_dry->'refused'), 0) = 0, 'preview', true, 'package', v_pkg,
      'files_missing', v_missing, 'items_other_provider', v_bad, 'would_receive', coalesce((v_dry->>'received')::int, 0),
      'duplicates', coalesce((v_dry->>'duplicates')::int, 0), 'refused', coalesce(v_dry->'refused', '[]'::jsonb), 'candidates', v_cand,
      'note', 'Nothing was stored or written. After submit, every quote is proved on the platform''s stored copies and the existing rules decide.');
  end if;
  if v_missing > 0 or v_bad > 0 or jsonb_array_length(p_args->'manifest'->'files') = 0 or jsonb_array_length(p_args->'manifest'->'items') = 0 then
    -- an incomplete manifest is held, not refused: the package stays open so the missing originals can still arrive
    if not v_check then update pipeline.data_intake_packages set attempts = attempts + 1, last_attempt_at = now(), updated_at = now(),
                          error = 'HELD:MANIFEST_INCOMPLETE' where id = v_p.id; end if;
    return jsonb_build_object('ok', false, 'held', 'HELD:MANIFEST_INCOMPLETE', 'package', v_pkg, 'files_missing', v_missing, 'items_other_provider', v_bad);
  end if;
  if v_check then return jsonb_build_object('ok', true, 'path', p_args->>'manifest_path'); end if;
  v_out := public.svc_structured_intake_v1('submit', jsonb_build_object('submitter', v_sub, 'batch', v_pkg, 'items', p_args->'manifest'->'items'),
                                           'data-intake ' || v_root || ' ' || left(p_args->>'manifest_sha256', 12));
  update pipeline.data_intake_packages set status = 'received', manifest_path = p_args->>'manifest_path', manifest_sha256 = p_args->>'manifest_sha256',
         receipt = v_out, error = null, attempts = attempts + 1, last_attempt_at = now(), updated_at = now() where id = v_p.id;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('intake', 'data_intake_finalise', 'pipeline.data_intake_packages',
          jsonb_build_object('package_id', v_p.id, 'submitter', v_sub, 'capability_id', v_cap.id, 'user_id', v_user, 'root', v_root,
                             'manifest_sha256', p_args->>'manifest_sha256', 'receipt', v_out, 'change', 's1386'),
          security.system_actor_id());
  -- candidate-level outcome: each candidate is received, a duplicate or refused with its reason (the receipt); proof and admission follow
  return jsonb_build_object('ok', true, 'producer', v_sub, 'package', v_pkg, 'status', 'received', 'replay', false, 'receipt', v_out,
    'candidates', jsonb_build_object('received', coalesce((v_out->>'received')::int, 0), 'duplicates', coalesce((v_out->>'duplicates')::int, 0),
                                     'refused', coalesce(jsonb_array_length(v_out->'refused'), 0)));
end $f$;
revoke all on function public.svc_data_intake_v1(text, jsonb) from public, anon, authenticated;
grant execute on function public.svc_data_intake_v1(text, jsonb) to service_role;
comment on function public.svc_data_intake_v1(text, jsonb) is 'CF-247 s1344/s1351/s1386: the data-intake drop-off and governed intake connector (service role only, behind dot-intake): capability or DOT user, scope enforced on every call, preview rolled back, finalise through the structured intake writer, status with candidate outcomes.';

do $c$
declare v jsonb := security.consumer_api_check_v1(); g record;
begin
  select * into g from s1386_guard;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'post-check: the consumer API moved: %', v;
  end if;
  if (select count(*) from cron.job where active) <> g.cron_before then raise exception 'post-check: active job count changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> g.locks_before then raise exception 'post-check: manual locks changed'; end if;
  if exists (select 1 from information_schema.role_routine_grants where routine_schema = 'public' and routine_name = 'svc_data_intake_v1' and grantee in ('anon', 'authenticated', 'PUBLIC')) then
    raise exception 'post-check: svc_data_intake_v1 is callable by a client role';
  end if;
end $c$;
