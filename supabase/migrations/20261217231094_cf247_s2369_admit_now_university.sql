-- CF-247 s2369 AdmitNow-UniversityProfile (approved by name, Platform Admin 21 Dec 2026 13:37, V743-DECISION-AUTHORITY.md; COORD-S1 release 658 section 8c item 4; author lane S2-Build-2). Database only. Stands on s2368.
-- Generic engine: no university, country, address or text is written here.
--   A university's own description, logo and general contacts are filled only when a person presses a button for each. The workers and their checks exist. The change:
--   (1) "university" is a field of Admit now, for the university of the unit (named universities, or the university of named courses), run only when it is named, after every other field. One more step of the same run.
--   (2) security.admit_now_university_v1: the step. For each of the three parts it answers "unchanged" when the part is there, a reason when it may not be asked, or asks the existing worker once, waits, and tells what came:
--       filled, or held under the worker's own reason. It writes no value itself. Each filled part leaves one receipt in the control log (provider_fill_v1) with what stood before and after.
--   (3) one set of rules for a description: the body of public.admin_provider_description_fill_v1 (a person's button) moves, unchanged, to security.provider_description_fill_core_v1; the button keeps its own rank check.
--   (4) public.svc_provider_contact_next takes a university asked for on demand first. Everything else in it stays.
--   The reading of an own About page by the pinned model costs what it costs today, inside the same settings (pdesc.*). "All universities" is refused for this field.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule row or schedule. No temporary objects. Nothing is admitted by this file.
-- Replaces: public.admin_provider_description_fill_v1 (md5 36e420f6) and public.svc_provider_contact_next (894c9e2a); security.admit_now_enqueue_v1, security.admit_now_next_field_v1 and security.admit_now_field_chunk_v1
--           (each as s2368 leaves it), by exact replacements, each found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2369-admit-now-university-contract.spec.mjs; rolled-back database test supabase/tests/s2369_admit_now_university.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if to_regprocedure('security.admit_now_campus_v1(uuid[],text)') is null then raise exception 's2369 pre-flight: s2368 (campus) goes first'; end if;
  if md5(pg_get_functiondef('public.admin_provider_description_fill_v1(uuid[])'::regprocedure)) <> '36e420f6c23fa4c8d0e97bf84247afc5' or md5(pg_get_functiondef('public.svc_provider_contact_next(integer)'::regprocedure)) <> '894c9e2ae2c214b6d6e4f1079da4c246' then
    raise exception 's2369 pre-flight: a function is not the live definition this change reads'; end if;
  perform set_config('s2369.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

-- (3) the button's body, for any caller that names its actor
do $core$
declare r record; d text := pg_get_functiondef('public.admin_provider_description_fill_v1(uuid[])'::regprocedure);
begin
  for r in select * from (values
    (1, 1, 'FUNCTION public.admin_provider_description_fill_v1(p_provider_ids uuid[])', 'FUNCTION security.provider_description_fill_core_v1(p_provider_ids uuid[], p_actor uuid)'),
    (2, 1, $a$if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then raise exception 'An operator is required' using errcode = '42501'; end if;$a$,
           $b$if p_actor is null then raise exception 'the one who asks is required' using errcode = '42501'; end if;  -- CF-247 s2369: the caller has checked who asks$b$),
    (3, 2, $a$jsonb_build_object('by', auth.uid(), 'at', now())$a$, $b$jsonb_build_object('by', p_actor, 'at', now())$b$)) v(n, times, a, b) order by n loop
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> r.times then raise exception 's2369: place % of the button is not found exactly % time(s)', r.n, r.times; end if;
    d := replace(d, r.a, r.b);
  end loop;
  if d like '%auth.uid()%' then raise exception 's2369: the shared body still reads a signed-in person'; end if;
  execute d;
end $core$;

create or replace function public.admin_provider_description_fill_v1(p_provider_ids uuid[])
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 F-PDESC (Platform Admin 11 Nov 2026 14:57): "a simple button to fill in a provider's description". CF-247 s2369: the rules are in security.provider_description_fill_core_v1, shared with Admit now
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then raise exception 'An operator is required' using errcode = '42501'; end if;  -- fixed: role rule
  return security.provider_description_fill_core_v1(p_provider_ids, auth.uid());
end $function$;

create function security.admit_now_university_v1(p_unit uuid)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2369: the university's own profile, three parts; it asks the existing workers, waits, and tells what came
declare
  u pipeline.admit_now_units; p catalogue.providers; a jsonb; w text; v_key text; v_part jsonb; v_now jsonb; v jsonb := security.admit_now_zero_v1(); v_receipts jsonb := '[]'::jsonb; v_id bigint; v_open integer := 0; v_err text; v_tries integer;
  r pipeline.provider_description_reads; v_logo record; v_contact text; v_site boolean; v_checks integer := greatest(1, security.pipeline_num_v1('admit_now.field_read_checks', 15)::integer);
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit;
  if u.id is null then raise exception 'INVALID_INPUT: unknown Admit now unit' using errcode = '22023'; end if;
  select * into p from catalogue.providers where id = u.provider_id;
  v_site := nullif(btrim(coalesce(p.website, '')), '') is not null;
  v_now := jsonb_build_object('description', nullif(btrim(coalesce(p.description, '')), ''), 'phone', p.phone, 'email', p.email,
             'logo', (select x.content_hash from catalogue.provider_assets x where x.provider_id = p.id and x.is_primary and x.status = 'approved' and x.asset_type in ('logo', 'logo_dark', 'logo_light') order by x.verified_at desc nulls last limit 1));
  a := u.detail->'university_parts';

  if a is null then
    a := jsonb_build_object('before', v_now, 'checks', 0);
    -- the description, by the rules of the button
    begin
      w := security.provider_description_fill_core_v1(array[p.id], coalesce(u.actor, security.system_actor_id())) #>> '{providers,0,outcome}';
      w := case w when 'queued' then 'asked' when 'in_progress' then 'asked' when 'has_description' then 'unchanged' when 'manual' then 'MANUAL_LOCK' when 'not_live' then 'PROVIDER_NOT_LIVE' when 'identity' then 'IDENTITY_NOT_PROVED' else 'DESCRIPTION_NOT_ASKED' end;
    exception when others then get stacked diagnostics v_err = message_text; w := 'DESCRIPTION_NOT_ASKED'; end;
    a := a || jsonb_build_object('description', jsonb_build_object('state', w, 'read', case when w = 'asked' then (select x.id from pipeline.provider_description_reads x where x.provider_id = p.id and x.state in ('queued', 'reading', 'proposed') order by x.updated_at desc limit 1) end));
    -- the logo, as the screen's request does
    w := case when v_now->>'logo' is not null then 'unchanged' when p.lifecycle_status is distinct from 'active' then 'PROVIDER_NOT_LIVE'
              when exists (select 1 from pipeline.manual_locks l where l.entity = 'provider' and l.entity_id = p.id and l.field in ('logo', 'logo_url', 'all')) then 'MANUAL_LOCK' when not v_site then 'NO_WEBSITE' else 'asked' end;
    if w = 'asked' then
      insert into pipeline.provider_logo_finds (provider_id, status, requested_at, requested_by, updated_at) values (p.id, 'queued', now(), u.actor, now())
      on conflict (provider_id) do update set status = 'queued', requested_at = now(), requested_by = excluded.requested_by, updated_at = now();
      perform pipeline.svc_pilot_submit_nonce('coverage-sweep', jsonb_build_object('mode', 'logo_find', 'limit', least(20, (select count(*) from pipeline.provider_logo_finds f where f.requested_at is not null))));  -- fixed: the ones asked for, at most one worker call's worth
    end if;
    a := a || jsonb_build_object('logo', jsonb_build_object('state', w));
    -- the general phone and email
    w := case when p.phone is not null and p.email is not null then 'unchanged' when p.lifecycle_status is distinct from 'active' or exists (select 1 from security.provider_hidden_v1 h where h.provider_id = p.id) then 'PROVIDER_NOT_LIVE'
              when exists (select 1 from pipeline.manual_locks l where l.entity = 'provider' and l.entity_id = p.id and l.field in ('contacts', 'all')) then 'MANUAL_LOCK' when not v_site or p.website !~* '^https?://' then 'NO_WEBSITE'
              when security.third_party_host_v1(p.website) then 'WEBSITE_IS_A_DIRECTORY' when not exists (select 1 from catalogue.courses c where c.provider_id = p.id and c.lifecycle_status = 'active') then 'NO_ACTIVE_COURSE' else 'asked' end;
    if w = 'asked' then
      insert into pipeline.provider_contact_checks (provider_id, kind, checked_at, outcome) values (p.id, 'public_general', 'epoch', 'on_demand')
      on conflict (provider_id, kind) do update set checked_at = 'epoch', outcome = 'on_demand';
      perform pipeline.svc_pilot_submit_nonce('coverage-sweep', jsonb_build_object('mode', 'contact_page', 'limit', least(20, (select count(*) from pipeline.provider_contact_checks k where k.kind = 'public_general' and k.outcome = 'on_demand'))));  -- fixed: the same
    end if;
    a := a || jsonb_build_object('contacts', jsonb_build_object('state', w));
  else
    v_tries := (a->>'checks')::integer + 1; a := a || jsonb_build_object('checks', v_tries);
    if a #>> '{description,state}' = 'asked' then
      select * into r from pipeline.provider_description_reads x where x.id = (a #>> '{description,read}')::uuid;
      w := case when v_now->>'description' is distinct from a #>> '{before,description}' and v_now->>'description' is not null then 'filled' when r.state = 'proposed' then 'LAYER4_PENDING'
                when r.state in ('held', 'dead_letter') then 'DESCRIPTION_' || upper(regexp_replace(coalesce(nullif(r.rule, ''), r.state), '[^a-zA-Z0-9]+', '_', 'g')) when r.state in ('queued', 'reading') and v_tries < v_checks then 'asked' else 'DESCRIPTION_NOT_READ' end;
      a := jsonb_set(a, '{description,state}', to_jsonb(w));
    end if;
    if a #>> '{logo,state}' = 'asked' then
      select f.status, f.reason into v_logo from pipeline.provider_logo_finds f where f.provider_id = p.id;
      w := case when v_now->>'logo' is not null then case when v_logo.status = 'skipped_has_logo' then 'unchanged' else 'filled' end when v_logo.status in ('not_found', 'failed') then case when v_logo.reason like 'home page not read%' then 'SITE_UNREACHABLE' else 'LOGO_NOT_FOUND' end
                when v_tries < v_checks then 'asked' else 'LOGO_NOT_READ' end;
      a := jsonb_set(a, '{logo,state}', to_jsonb(w));
    end if;
    if a #>> '{contacts,state}' = 'asked' then
      select k.outcome into v_contact from pipeline.provider_contact_checks k where k.provider_id = p.id and k.kind = 'public_general';
      w := case when v_contact in ('on_demand', 'leased') then case when v_tries < v_checks then 'asked' else 'CONTACT_NOT_READ' end
                when p.phone is distinct from a #>> '{before,phone}' or p.email is distinct from a #>> '{before,email}' then 'filled' when v_contact = 'found' then 'unchanged' else 'CONTACT_NOT_FOUND' end;
      a := jsonb_set(a, '{contacts,state}', to_jsonb(w));
    end if;
  end if;

  for v_key in select k from jsonb_object_keys(a) k where k <> 'before' and jsonb_typeof(a->k) = 'object' order by k loop if a #>> array[v_key, 'state'] = 'asked' then v_open := v_open + 1; end if; end loop;
  if v_open > 0 then return jsonb_build_object('state', 'waiting', 'detail', jsonb_build_object('university_parts', a)); end if;

  for v_key in select k from jsonb_object_keys(a) k where k <> 'before' and jsonb_typeof(a->k) = 'object' order by k loop  -- the step's own record of its parts
    w := a #>> array[v_key, 'state'];
    if w = 'filled' then
      v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::integer + 1));
      insert into pipeline.admin_control_events (area, action, target, detail, actor)
      values ('providers', 'provider_fill_v1', p.id::text, jsonb_build_object('contract', 'provider_fill_v1', 'by', 'AdmitNow', 'part', v_key, 'provider_id', p.id, 'unit', u.id,
                'before', case v_key when 'contacts' then (a->'before') - 'description' - 'logo' else jsonb_build_object(v_key, a #> array['before', v_key]) end,
                'after', case v_key when 'contacts' then v_now - 'description' - 'logo' else jsonb_build_object(v_key, v_now->v_key) end,
                'source', case v_key when 'description' then (select jsonb_build_object('read', x.id, 'evidence_id', x.evidence_id, 'url', x.source_url) from pipeline.provider_description_reads x where x.id = (a #>> '{description,read}')::uuid)
                                     when 'logo' then (select jsonb_build_object('url', f.source_url, 'page', f.page_url) from pipeline.provider_logo_finds f where f.provider_id = p.id)
                                     else (select jsonb_build_object('url', c.source_url) from pipeline.provider_contact_points c where c.provider_id = p.id and c.kind = 'public_general' and c.is_current limit 1) end,
                'decision', 'CF-247 s2369'), u.actor)
      returning id into v_id;
      v_receipts := v_receipts || to_jsonb(v_id);
    elsif w = 'unchanged' then v := jsonb_set(v, '{unchanged}', to_jsonb((v->>'unchanged')::integer + 1));
    else v := security.admit_now_hold_v1(v, w); end if;
  end loop;
  return jsonb_build_object('state', 'done', 'counts', jsonb_set(v, '{read}', '3'), 'receipts', jsonb_array_length(v_receipts), 'receipt_ids', v_receipts, 'examined', 3, 'detail', jsonb_build_object('university_parts', a))  -- fixed: the three parts
         || case when v_err is not null then jsonb_build_object('error', left(v_err, 300)) else '{}'::jsonb end;  -- fixed: display width of a refusal message
end $function$;

do $edit$
declare r record; d text;
begin
  for r in select * from (values
    (1, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$'delivery', 'campus'))) then$a$, $b$'delivery', 'campus', 'university'))) then$b$),
    (2, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$description, delivery and campus'$a$, $b$description, delivery, campus and university'$b$),
    (3, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$'delivery', 'campus']) with ordinality$a$, $b$'delivery', 'campus', 'university']) with ordinality$b$),
    (4, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$name the courses to place' using errcode = '22023'; end if;
$a$, $b$name the courses to place' using errcode = '22023'; end if;
  -- CF-247 s2369: a university's own profile is asked for by name, never for all at once
  if 'university' = any (v_fields) and jsonb_typeof(v_list) = 'string' then raise exception 'INVALID_INPUT: the university''s own profile is asked for named universities' using errcode = '22023'; end if;
$b$),
    (5, 'security.admit_now_next_field_v1(uuid)', $a$'delivery', 'campus'];$a$, $b$'delivery', 'campus', 'university'];$b$),
    (6, 'security.admit_now_field_chunk_v1(uuid)', $a$when 'campus' then security.admit_now_container_field_step_v1(u.id, 'campus') end;$a$, $b$when 'campus' then security.admit_now_container_field_step_v1(u.id, 'campus')
                            when 'university' then security.admit_now_university_v1(u.id) end;$b$),
    (7, 'public.svc_provider_contact_next(integer)', $a$     order by c.courses desc$a$, $b$     order by exists (select 1 from pipeline.provider_contact_checks q where q.provider_id = c.id and q.kind = 'public_general' and q.outcome = 'on_demand') desc, c.courses desc  -- CF-247 s2369: asked for on demand first$b$)) v(n, f, a, b) order by n
  loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2369: place % in % is not found exactly once', r.n, r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

comment on function security.provider_description_fill_core_v1(uuid[], uuid) is 'CF-247 s2369: the rules of the Fill description button for a named actor (the button, or Admit now). The caller has checked who asks. Not for signed-in callers.';
comment on function security.admit_now_university_v1(uuid) is 'CF-247 s2369: Admit now: the step of a university''s own profile (description, logo, general contacts): asks the existing workers once, waits, tells what came. Service role only.';
revoke all on function security.provider_description_fill_core_v1(uuid[], uuid), security.admit_now_university_v1(uuid) from public, anon, authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.provider_description_fill_core_v1', 'L4 admit', 'Admission', 'The rules of filling a provider description on demand, for a named actor', 'active', '{}'::text[], 's2369', 'moved from public.admin_provider_description_fill_v1'),
  ('function', 'security.admit_now_university_v1', 'L4 admit', 'Admission', 'Admit now: a university''s own description, logo and contacts', 'active', '{}'::text[], 's2369', 'COORD-S1 release 658 section 8c')
on conflict do nothing;

do $post$
declare f text;
begin
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security' and p.proname in ('admit_now_enqueue_v1', 'admit_now_next_field_v1', 'admit_now_field_chunk_v1') and p.prosrc like '%''university''%') <> 3 then
    raise exception 's2369 read-back: a place is missing'; end if;
  foreach f in array string_to_array('security.provider_description_fill_core_v1(uuid[],uuid) security.admit_now_university_v1(uuid)', ' ') loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then raise exception 's2369 read-back: % is open to a signed-in caller', f; end if; end loop;
  if not has_function_privilege('authenticated', 'public.admin_provider_description_fill_v1(uuid[])', 'execute') then raise exception 's2369 read-back: the button lost its caller'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2369.cron') then raise exception 's2369 read-back: the active jobs changed'; end if;
end $post$;
