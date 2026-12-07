-- CF-247 s1781 (S2-Dev-B, 7 Dec 2026; COORD-20261207-360 item 3, COORD-20261207-361 (c); C92 configuration, not engine code): see and edit each
--   university's mapping in the new Admin, section by section, and save every change as a new draft version with a reason.
--   public.admin_mapping_config_v1(provider, version default latest) returns the provider, every version (number, state, reason, when), the chosen
--   version's whole mapping, its section names and the platform checker's result for it (security.uni_adapter_mapping_check_v1).
--   public.admin_mapping_config_save_v1(provider, base_version, section, value, reason) takes the latest version (base_version must still be the
--   latest, so two people never overwrite each other; 0 starts a university's first mapping), sets one top-level section (calendar, fee_bands,
--   patterns, page_view or any other) to the value given, or removes it when the value is null, and saves the result through the existing
--   security.uni_adapter_mapping_save_v1 as a DRAFT with the reason. It never qualifies, activates or switches anything on (D56 and the platform's
--   own qualification decide that), and it does not change the mapping language: the checker's result is returned with the saved version.
--   The saved version records the signed-in person as created_by.
--   Both are signed PIM Admin or higher (rank 5, the same as admin_mapping_modules_v1); executable by signed-in users, not by anon.
-- Replaces: nothing (mapping drafts were saved only by sessions calling security.uni_adapter_mapping_save_v1 directly; that path is unchanged).
-- Retires: nothing.
-- Two functions and their component register rows. No table, job or setting. Nothing dropped or deleted. Consumer APIs untouched (G3).

create or replace function public.admin_mapping_config_v1(p_provider uuid, p_version integer default null)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare
  v_latest integer;
  v_row pipeline.uni_adapter_mapping_versions%rowtype;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 5 then -- fixed: role rule, PIM Admin as admin_mapping_modules_v1
    raise exception 'Signed PIM Admin required' using errcode = '42501';
  end if;
  if p_provider is null or not exists (select 1 from catalogue.providers p where p.id = p_provider) then
    raise exception 'INVALID_INPUT: unknown provider' using errcode = '22023';
  end if;
  select max(x.version) into v_latest from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider;
  if v_latest is not null then
    select x.* into v_row from pipeline.uni_adapter_mapping_versions x
     where x.provider_id = p_provider and x.version = coalesce(p_version, v_latest);
    if not found then raise exception 'INVALID_INPUT: no such version' using errcode = '22023'; end if;
  end if;
  return jsonb_build_object(
    'provider_id', p_provider,
    'provider', (select p.display_name from catalogue.providers p where p.id = p_provider),
    'latest_version', coalesce(v_latest, 0),
    'version', v_row.version,
    'state', v_row.state,
    'reason', v_row.reason,
    'source_ref', v_row.source_ref,
    'created_by', v_row.created_by,
    'created_at', v_row.created_at,
    'mapping', coalesce(v_row.mapping, '{}'::jsonb),
    'sections', coalesce((select jsonb_agg(k order by k) from jsonb_object_keys(coalesce(v_row.mapping, '{}'::jsonb)) k), '[]'::jsonb),
    'check', security.uni_adapter_mapping_check_v1(coalesce(v_row.mapping, '{}'::jsonb)),
    'versions', coalesce((select jsonb_agg(jsonb_build_object('version', x.version, 'state', x.state, 'reason', x.reason, 'created_at', x.created_at)
                                   order by x.version desc)
                            from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider), '[]'::jsonb));
end $function$;

comment on function public.admin_mapping_config_v1(uuid, integer) is
  'CF-247 s1781: one university''s mapping version (latest by default), its sections, the checker''s result and every version. Signed PIM Admin or higher; read only.';
revoke all on function public.admin_mapping_config_v1(uuid, integer) from public, anon;
grant execute on function public.admin_mapping_config_v1(uuid, integer) to authenticated;

create or replace function public.admin_mapping_config_save_v1(p_provider uuid, p_base_version integer, p_section text, p_value jsonb, p_reason text)
 returns jsonb
 language plpgsql
 volatile security definer
 set search_path to ''
as $function$
declare
  v_latest integer;
  v_base jsonb;
  v_next jsonb;
  v_saved jsonb;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 5 then -- fixed: role rule, PIM Admin as admin_mapping_modules_v1
    raise exception 'Signed PIM Admin required' using errcode = '42501';
  end if;
  if p_provider is null or not exists (select 1 from catalogue.providers p where p.id = p_provider) then
    raise exception 'INVALID_INPUT: unknown provider' using errcode = '22023';
  end if;
  if coalesce(p_section, '') !~ '^[a-z][a-z0-9_]*$' then
    raise exception 'INVALID_INPUT: a section is a top-level mapping key in lower case' using errcode = '22023';
  end if;
  if char_length(btrim(coalesce(p_reason, ''))) < 8 then -- fixed: the reason rule of the Admin's governed decisions
    raise exception 'INVALID_INPUT: a reason of at least 8 characters is required' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtext('uni_mapping:' || p_provider::text));
  select max(x.version) into v_latest from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider;
  if coalesce(p_base_version, -1) <> coalesce(v_latest, 0) then
    raise exception 'INVALID_INPUT: version % is now the latest; reload it and make the change again', coalesce(v_latest, 0) using errcode = '22023';
  end if;
  select coalesce((select x.mapping from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.version = v_latest), '{}'::jsonb)
    into v_base;
  v_next := case when p_value is null or jsonb_typeof(p_value) = 'null' then v_base - p_section
                 else v_base || jsonb_build_object(p_section, p_value) end;
  if v_next = v_base then
    raise exception 'INVALID_INPUT: nothing changed in %', p_section using errcode = '22023';
  end if;
  v_saved := security.uni_adapter_mapping_save_v1(
    p_provider, v_next, 'draft',
    jsonb_build_object('edited_section', p_section, 'base_version', coalesce(v_latest, 0), 'edited_by', auth.uid(), 'edited_in', 'admin_mapping_config_save_v1'),
    btrim(p_reason), 'admin-ui:' || p_section);
  -- the version records the person who saved it (the column's default names a session)
  update pipeline.uni_adapter_mapping_versions x
     set created_by = coalesce((select u.email::text from auth.users u where u.id = auth.uid()), auth.uid()::text)
   where x.provider_id = p_provider and x.version = (v_saved ->> 'version')::integer;
  return v_saved || jsonb_build_object('ok', true, 'section', p_section, 'base_version', coalesce(v_latest, 0));
end $function$;

comment on function public.admin_mapping_config_save_v1(uuid, integer, text, jsonb, text) is
  'CF-247 s1781: set or remove one section of a university''s latest mapping and save it as a new draft version with a reason (security.uni_adapter_mapping_save_v1). Never qualifies or activates. Signed PIM Admin or higher.';
revoke all on function public.admin_mapping_config_save_v1(uuid, integer, text, jsonb, text) from public, anon;
grant execute on function public.admin_mapping_config_save_v1(uuid, integer, text, jsonb, text) to authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'public.admin_mapping_config_v1', 'Operations', 'Mappings', 'Signed read of one university''s mapping version, its sections, checker result and versions (s1781)', 'active', 's1781', 'COORD-20261207-360'),
  ('function', 'public.admin_mapping_config_save_v1', 'Operations', 'Mappings', 'Signed save of one mapping section as a new draft version with a reason; never qualifies or activates (s1781)', 'active', 's1781', 'COORD-20261207-360')
on conflict do nothing;
