-- CF-247 s1492 (30 Nov 2026, S1-Build; Platform Admin decision in chat 30 Nov 2026 23:3x AEDT, recorded on Admin #1293 comment 7278535643;
-- PC-20261130-PRODUCER-CAPABILITY-PROOF and PC-20261130-WEEKEND-24X7-DELIVERY priority 1): Producer access for the Platform Admin.
-- Producer capabilities (pipeline.data_intake_capabilities) could be issued, listed and revoked only through SQL: the issue and revoke functions
-- (public.admin_data_intake_capability_issue_v2 / v3, public.admin_data_intake_capability_revoke_v1) already accept a signed-in rank 6 caller, but no
-- screen called them and no read listed the capabilities. This change adds the one read the Producer access section of Data Delivery › Governed
-- intake needs: public.admin_data_intake_capabilities_v1(country), Platform Admin only (rank 6), read only. It lists every capability with its state
-- (active, expired, revoked), scope (producer, country, providers by name, domains, package prefix), issue and revoke facts, uses and its rotation
-- chain, never the token or its hash; the producers that may hold one (data_intake.producers), the domains a capability may name
-- (security.structured_intake_domains_v1), the issue limits (settings) and, for the country asked, every active provider (ordered, not cut).
-- The screen issues and revokes through the existing functions, unchanged; the token is shown once on the screen and never stored.
-- Replaces: nothing (the issue and revoke functions are unchanged; the SQL-only route stays as break-glass)
-- Retires: nothing
-- Consumer API: no frozen object changes.

create or replace function public.admin_data_intake_capabilities_v1(p_country text default null)
returns jsonb language plpgsql stable security definer set search_path to '' as $function$
-- CF-247 s1492: Producer access read for the Platform Admin (rank 6). Read only; never returns a token or its hash.
declare v_cc text := upper(nullif(btrim(coalesce(p_country, '')), ''));
begin
  if auth.uid() is null or security.current_role_rank() < 6 then raise exception 'platform admin required' using errcode = '42501'; end if;
  if v_cc is not null and v_cc !~ '^[A-Z]{2}$' then raise exception 'INVALID_INPUT: country is two letters'; end if;
  return jsonb_build_object(
    'checked_at', now(),
    'producers', (select case when jsonb_typeof(s.value) = 'array' then s.value else '[]'::jsonb end
                    from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'data_intake.producers'),
    'domains', to_jsonb(security.structured_intake_domains_v1()),
    -- fixed: the domains and single provider public.admin_data_intake_capability_issue_v2 itself accepts for DOT (issue_v3 refuses the dot producer)
    'dot_route', jsonb_build_object('function', 'admin_data_intake_capability_issue_v2', 'domains', jsonb_build_array('aer', 'scholarship'), 'providers', 1),
    'limits', jsonb_build_object(
      'max_hours', security.pipeline_num_v1('data_intake.capability_max_hours', 48)::int,
      'max_providers', security.pipeline_num_v1('data_intake.capability_max_providers', 50)::int,
      'rotate_window_hours', security.pipeline_num_v1('data_intake.rotate_window_hours', 12)::int,
      'rotate_max_days', security.pipeline_num_v1('data_intake.rotate_max_days', 90)::int),
    'country', v_cc,
    'providers', case when v_cc is null then '[]'::jsonb else (
      select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'name', z.n) order by z.n, z.id), '[]'::jsonb)
        from (select p.id, coalesce(p.display_name, p.canonical_name) n
                from catalogue.providers p join ref.countries k on k.id = p.country_id
               where k.iso_alpha2 = v_cc and p.lifecycle_status = 'active') z) end,
    'capabilities', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', c.id, 'submitter', coalesce(c.submitter, 'dot'), 'country', c.country,
               'state', case when c.revoked_at is not null then 'revoked' when c.expires_at <= now() then 'expired' else 'active' end,
               'providers', (select coalesce(jsonb_agg(jsonb_build_object('id', x.pid, 'name', coalesce(p.display_name, p.canonical_name, x.pid::text)) order by x.o), '[]'::jsonb)
                               from unnest(coalesce(c.provider_ids, array[c.provider_id])) with ordinality x(pid, o)
                               left join catalogue.providers p on p.id = x.pid),
               'domains', to_jsonb(c.domains), 'package', c.package, 'any_package', c.any_package,
               'claimed_courses', coalesce(cardinality(c.course_ids), 0),
               'issued_at', c.issued_at, 'issued_by', coalesce(u.email, case when c.issued_by = security.system_actor_id() then 'system' end),
               'issue_reason', c.issue_reason, 'expires_at', c.expires_at,
               'revoked_at', c.revoked_at, 'revoke_reason', c.revoke_reason,
               'uses', c.uses, 'last_used_at', c.last_used_at, 'rotated_from', c.rotated_from, 'root_id', c.root_id)
             order by c.issued_at desc, c.id), '[]'::jsonb)
        from pipeline.data_intake_capabilities c
        left join auth.users u on u.id = c.issued_by));
end $function$;
revoke all on function public.admin_data_intake_capabilities_v1(text) from public, anon;
grant execute on function public.admin_data_intake_capabilities_v1(text) to authenticated;
comment on function public.admin_data_intake_capabilities_v1(text) is
  'CF-247 s1492 (Platform Admin 30 Nov 2026): Producer access read for Data Delivery › Governed intake, Platform Admin (rank 6) only, read only. Every producer capability with its state, scope, issue and revoke facts, uses and rotation chain (never the token or its hash); the producers that may hold one, the domains a capability may name, the issue limits, and for the country asked every active provider. Issue and revoke stay with public.admin_data_intake_capability_issue_v2/v3 and public.admin_data_intake_capability_revoke_v1.';

do $post$
declare v jsonb := security.consumer_api_check_v1(); d text := pg_get_functiondef('public.admin_data_intake_capabilities_v1(text)'::regprocedure); r jsonb;
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if position('token' in lower(regexp_replace(d, '--[^\n]*', '', 'g'))) > 0 then raise exception 'post-check: the read names a token column'; end if;
  if has_function_privilege('anon', 'public.admin_data_intake_capabilities_v1(text)'::regprocedure, 'execute') then raise exception 'post-check: anon can read producer access'; end if;
  if position('current_role_rank() < 6' in d) = 0 then raise exception 'post-check: the read is not held to the Platform Admin'; end if;
  -- the read refuses a session with no signed-in person (as here, the migration's own session)
  begin r := public.admin_data_intake_capabilities_v1('AU'); raise exception 'post-check: the read answered without a signed-in Platform Admin';
  exception when insufficient_privilege then null; end;
  raise notice 'CF-247 s1492: producer access read in place; capabilities %', (select count(*) from pipeline.data_intake_capabilities);
end $post$;
