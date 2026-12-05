-- CF-247 s1629 (S2-Build, 5 Dec 2026; COORD-20261205-067 (2b)): a page limit argument for the discovery crawl, for the 100-page tests C57 needs (S2-FI).
--   (a) New security.ondemand_discovery_crawl_v2(p_provider, p_root_url, p_include_paths, p_reason, p_via, p_page_limit): the discovery crawl with an
--       optional page limit. Without one (null) the limit is as before: the first-crawl limit (ondemand.crawl_first_pages) for a university with no
--       active course, otherwise active courses x ondemand.crawl_limit_factor (1.3). A given limit must be a whole number from 1 to the new setting
--       ondemand.crawl_page_limit_max (1000); anything else is refused as INVALID_INPUT. The limit is the crawl's page limit, its credit cap and its
--       spend reservation, exactly as the computed limit was. The result reports limit_source ('argument' or 'default').
--   (b) security.ondemand_discovery_crawl_v1 keeps its five arguments and becomes a wrapper: the same role check, then v2 with no page limit. A defaulted
--       sixth argument on v1 would need the five-argument function dropped (not done by an applied migration) or would leave two overloads that make
--       every four- and five-argument call ambiguous. security.ondemand_crawl_start_v1 and every other caller are unchanged.
--   Same switch (ondemand.crawl_on), on-demand request, spend reservation, crawl row and dispatch (edge ondemand-crawl, unchanged; it already crawls to
--   the limit it is given). Same grants as v1 (no grant to public, anon or authenticated).
-- Replaces: security.ondemand_discovery_crawl_v1 (md5 3a76fce668df84ef257fb196004cf24a checked first), in place: its body moves to v2.
-- Retires: nothing.
-- New setting: ondemand.crawl_page_limit_max (G2). No new table, cron, job or edge function. Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('security.ondemand_discovery_crawl_v1(uuid,text,text[],text,text)'::regprocedure)) <> '3a76fce668df84ef257fb196004cf24a' then
    raise exception 's1629 pre-check: security.ondemand_discovery_crawl_v1 is not the expected definition'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'ondemand.crawl_page_limit_max', 'OnDemand crawl: largest page limit a caller may give',
        'A discovery crawl started with its own page limit may ask for at most this many pages. Without a given limit the crawl uses the first-crawl limit or active courses x the limit factor.',
        'number', to_jsonb(1000), 10, 5000, 'pages', 3475, 'Job sizes', 'security.ondemand_discovery_crawl_v2 (s1629)', 'CF-247 s1629 (COORD-20261205-067 (2b)): page-limited discovery crawls for C57')
on conflict do nothing;

create or replace function security.ondemand_discovery_crawl_v2(p_provider uuid, p_root_url text, p_include_paths text[], p_reason text,
                                                                 p_via text DEFAULT 'claude_session'::text, p_page_limit integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid := gen_random_uuid(); v_n int; v_limit int; v_req jsonb; v_res jsonb; v_why text; v_site text; v_host text; v_root text;
        v_paths text[] := coalesce(p_include_paths, '{}'::text[]); v_map int;
        v_max int := security.pipeline_num_v1('ondemand.crawl_page_limit_max', 1000)::int;
        v_open_via text := case when p_via in ('claude_session', 'admin_screen', 'fi', 'aer', 'desc', 's1') then p_via else 'claude_session' end;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  -- s1629: a given page limit is a whole number from 1 to ondemand.crawl_page_limit_max
  if p_page_limit is not null and (p_page_limit < 1 or p_page_limit > v_max) then
    raise exception 'INVALID_INPUT: the page limit must be from 1 to % (ondemand.crawl_page_limit_max)', v_max using errcode = '22023';
  end if;
  select lower(regexp_replace(regexp_replace(coalesce(p.website, ''), '^https?://', '', 'i'), '^www\.|[/:?#].*$', '', 'g')) into v_site
    from catalogue.providers p where p.id = p_provider;
  v_host := lower(regexp_replace(regexp_replace(coalesce(p_root_url, ''), '^https?://', '', 'i'), '[/:?#].*$', '', 'g'));
  -- the root is the provider's own registered site or a subdomain of it, never another host
  if coalesce(v_site, '') = '' then raise exception 'INVALID_INPUT: the provider has no registered website' using errcode = '22023'; end if;
  if not (v_host = v_site or v_host like '%.' || v_site) then
    raise exception 'INVALID_INPUT: the crawl root % is not the provider''s own site (%)', v_host, v_site using errcode = '22023';
  end if;
  v_root := 'https://' || v_host || coalesce(substring(p_root_url from '^https?://[^/]+(/[^?#]*)'), '');
  select x.version into v_map from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.state in ('qualified', 'active')
   order by x.version desc limit 1;
  select count(*) into v_n from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active';
  v_limit := case when p_page_limit is not null then p_page_limit
                  when v_n = 0 then security.pipeline_num_v1('ondemand.crawl_first_pages', 200)::int
                  else ceil(v_n * security.pipeline_num_v1('ondemand.crawl_limit_factor', 1.3))::int end;
  v_why := case when security.pipeline_num_v1('ondemand.crawl_on', 0) < 1 then 'HELD:CRAWL_OFF'
                when exists (select 1 from pipeline.ondemand_crawls c where c.provider_id = p_provider and c.state in ('starting', 'running')) then 'a crawl of this university is in progress'
                when v_limit < 1 then 'no page limit' end;
  if v_why is null then
    v_req := security.on_demand_open_v1(v_open_via, btrim(p_reason), array[p_provider],
                                        jsonb_build_object('credit_cap', v_limit, 'crawl', v_id, 'discovery', true, 'page_limit_given', p_page_limit is not null),
                                        null, array['firecrawl']);
    v_res := security.spend_reserve_v1('ondemand-crawl:' || v_id::text, v_limit, 'ondemand_crawl', p_provider, v_root, (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text);
    if not coalesce((v_res->>'reserved')::boolean, false) then v_why := 'spend ' || coalesce(v_res->>'refusal', 'refused'); perform security.on_demand_close_v1((v_req->>'id')::uuid); end if;
  end if;
  insert into pipeline.ondemand_crawls (id, provider_id, mapping_version, request_id, reservation_key, include_paths, page_limit, state, refused, reason, requested_via, finished_at)
  values (v_id, p_provider, coalesce(v_map, 0), (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text, v_paths, greatest(v_limit, 1),
          case when v_why is null then 'starting' else 'refused' end, v_why, btrim(p_reason), coalesce(p_via, 'claude_session'), case when v_why is not null then now() end);
  if v_why is not null then return jsonb_build_object('crawl_id', v_id, 'state', 'refused', 'refused', v_why); end if;
  perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', 'start', 'crawl_id', v_id, 'provider_id', p_provider, 'url', v_root,
                                                                               'include_paths', to_jsonb(v_paths), 'limit', v_limit));
  return jsonb_build_object('crawl_id', v_id, 'state', 'starting', 'url', v_root, 'include_paths', to_jsonb(v_paths), 'limit', v_limit, 'reserved', v_limit,
                            'limit_source', case when p_page_limit is not null then 'argument' else 'default' end,
                            'discovery', true, 'courses', v_n, 'request_id', v_req->>'id');
end $function$;
comment on function security.ondemand_discovery_crawl_v2(uuid, text, text[], text, text, integer) is
  'CF-247 s1629: discovery crawl of a university''s own site with an optional page limit (1 to ondemand.crawl_page_limit_max); without one, the D24 limit';
revoke all on function security.ondemand_discovery_crawl_v2(uuid, text, text[], text, text, integer) from public, anon, authenticated;

create or replace function security.ondemand_discovery_crawl_v1(p_provider uuid, p_root_url text, p_include_paths text[], p_reason text, p_via text DEFAULT 'claude_session'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  -- the same role check as before (execute is held by the owner only; no grant to public, anon or authenticated)
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  -- s1629: the five-argument discovery crawl is v2 with no given page limit (the D24 limit)
  return security.ondemand_discovery_crawl_v2(p_provider, p_root_url, p_include_paths, p_reason, p_via, null::integer);
end $function$;
comment on function security.ondemand_discovery_crawl_v1(uuid, text, text[], text, text) is
  'CF-247 D24, s1629: discovery crawl of a university''s own site (no qualified mapping needed) with the D24 page limit; security.ondemand_discovery_crawl_v2 takes a page limit';
revoke all on function security.ondemand_discovery_crawl_v1(uuid, text, text[], text, text) from public, anon, authenticated;
