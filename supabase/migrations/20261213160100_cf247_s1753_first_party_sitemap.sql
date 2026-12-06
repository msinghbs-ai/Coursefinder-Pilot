-- CF-247 s1753 (S2-Build, 7 Dec 2026; COORD-20261207-324 AUT, -327 item 4): the university's own sitemap, read by plain HTTP (Tier 1, $0).
--   AUT has 653 mapped URLs from a pre-s1717 Firecrawl map with no retained answer and zero course plans (BUILD-0248), so fetch_planned has nothing
--   to fetch. A fresh first-party sitemap read is already authorised (COORD-324): robots.txt honoured, plain HTTP, no Firecrawl, no repeated paid map.
--   security.first_party_sitemap_v1(provider, host, reason, via) opens a $0 on-demand window and a university_site_maps row (requested_via
--   first_party_sitemap, no spend reservation) and asks edge ondemand-crawl v1.9.0 (action sitemap): robots.txt (its Sitemap: lines, otherwise
--   /sitemap.xml), a sitemap index followed only on the provider's hosts, at most sitemap.child_max files and sitemap.url_max addresses. Every file
--   read is stored once (sha256) and recorded in pipeline.site_map_sources with its exact address before the addresses fill the plan through the
--   existing store (svc_site_map_return_v1, svc_ondemand_site_map_store_v1). A challenge or refusal is recorded, never bypassed.
-- Replaces: nothing.
-- Retires: nothing.
-- New table, two functions, two settings. Edge ondemand-crawl v1.9.0. No cron. Nothing dropped or deleted.

do $pre$ begin
  if to_regprocedure('public.svc_ondemand_site_map_store_v1(uuid,text[],numeric,text)') is null or to_regprocedure('public.svc_site_map_return_v1(uuid,text[],numeric)') is null then
    raise exception 's1753 pre-check: map store'; end if;
end $pre$;

create table if not exists pipeline.site_map_sources (
  id bigint generated always as identity primary key,
  map_id uuid not null references pipeline.university_site_maps(id),
  url text not null,
  kind text,
  sha256 text check (sha256 is null or sha256 ~ '^[0-9a-f]{64}$'),
  storage_path text,
  locs integer,
  error text,
  recorded_at timestamptz not null default now());
comment on table pipeline.site_map_sources is 'CF-247 s1753: each first-party sitemap file a map read (exact address, sha256 and stored copy, or the reason it was not read)';
alter table pipeline.site_map_sources enable row level security;
revoke all on pipeline.site_map_sources from public, anon, authenticated, service_role;
create index if not exists site_map_sources_map_idx on pipeline.site_map_sources (map_id);

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'sitemap.child_max', 'First-party sitemap: files read per map',
   'A first-party sitemap read follows a sitemap index to at most this many files on the university''s own hosts.', 'number', to_jsonb(50), 1, 500, 'files', 9170, 'Workflow',
   'security.first_party_sitemap_v1, edge ondemand-crawl action sitemap (s1753)', 'CF-247 s1753 (COORD-20261207-324)'),
  ('pipeline', 'sitemap.url_max', 'First-party sitemap: addresses kept per map',
   'A first-party sitemap read keeps at most this many addresses on the university''s own hosts.', 'number', to_jsonb(50000), 100, 500000, 'addresses', 9171, 'Workflow',
   'security.first_party_sitemap_v1, edge ondemand-crawl action sitemap (s1753)', 'CF-247 s1753 (COORD-20261207-324)')
on conflict do nothing;

create or replace function public.svc_site_map_sources_v1(p_map uuid, p_sources jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1753: the edge records each sitemap file it read (or could not read) for a map that is still starting
declare n int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  perform 1 from pipeline.university_site_maps where id = p_map and state = 'starting' and requested_via = 'first_party_sitemap';
  if not found then raise exception 'UNKNOWN_MAP'; end if;
  insert into pipeline.site_map_sources (map_id, url, kind, sha256, storage_path, locs, error)
  select p_map, left(x->>'url', 2000), x->>'kind', nullif(x->>'sha256', ''), nullif(x->>'storage_path', ''), nullif(x->>'locs', '')::int, nullif(x->>'error', '')
    from jsonb_array_elements(case when jsonb_typeof(p_sources) = 'array' then p_sources else '[]'::jsonb end) x
   where nullif(x->>'url', '') is not null;
  get diagnostics n = row_count;
  return n;
end $function$;
revoke all on function public.svc_site_map_sources_v1(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.svc_site_map_sources_v1(uuid, jsonb) to service_role;
comment on function public.svc_site_map_sources_v1(uuid, jsonb) is 'CF-247 s1753: record the first-party sitemap files a map read';

create or replace function security.first_party_sitemap_v1(p_provider uuid, p_host text, p_reason text, p_via text DEFAULT 'claude_session'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1753 (Tier 1, $0): read the university's own sitemap by plain HTTP into a site map and its plan
declare v_id uuid := gen_random_uuid(); v_host text := lower(regexp_replace(regexp_replace(btrim(coalesce(p_host, '')), '^https?://', '', 'i'), '[/:?#].*$', ''));
        v_req jsonb; v_root text; v_recent uuid;
        v_open_via text := case when p_via in ('claude_session', 'admin_screen', 'fi', 'aer', 'desc', 's1') then p_via else 'claude_session' end;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if v_host = '' or not exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h where v_host = h or v_host like '%.' || h)
     or security.third_party_host_v1('https://' || v_host) then
    raise exception 'INVALID_INPUT: % is not one of the provider''s own hosts', v_host using errcode = '22023';
  end if;
  v_root := 'https://' || v_host || '/sitemap.xml';
  -- one read of this sitemap within fetch.remap_days (D58)
  select m.id into v_recent from pipeline.university_site_maps m where m.provider_id = p_provider and m.root_url = v_root and m.requested_via = 'first_party_sitemap'
     and m.state in ('starting', 'done') and m.started_at > now() - make_interval(days => security.pipeline_num_v1('fetch.remap_days', 30)::int) order by m.started_at desc limit 1;
  if v_recent is not null then return jsonb_build_object('map_id', v_recent, 'reused', true, 'url', v_root); end if;
  v_req := security.on_demand_open_v1(v_open_via, btrim(p_reason), array[p_provider], jsonb_build_object('credit_cap', 0, 'site_map', v_id, 'first_party_sitemap', true), null, '{}'::text[]);
  insert into pipeline.university_site_maps (id, provider_id, root_url, include_paths, request_id, reservation_key, state, reason, requested_via)
  values (v_id, p_provider, v_root, '{}'::text[], (v_req->>'id')::uuid, null, 'starting', btrim(p_reason), 'first_party_sitemap');
  perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', 'sitemap', 'map_id', v_id, 'provider_id', p_provider, 'url', 'https://' || v_host || '/',
    'hosts', to_jsonb(security.provider_hosts_v1(p_provider)),
    'child_max', ceil(security.pipeline_num_v1('sitemap.child_max', 50))::int, 'url_max', ceil(security.pipeline_num_v1('sitemap.url_max', 50000))::int));
  return jsonb_build_object('map_id', v_id, 'state', 'starting', 'url', v_root, 'request_id', v_req->>'id',
    'next', 'select state, urls_on_site, planned, refused from pipeline.university_site_maps where id = ''' || v_id || '''');
end $function$;
revoke all on function security.first_party_sitemap_v1(uuid, text, text, text) from public, anon, authenticated, service_role;
comment on function security.first_party_sitemap_v1(uuid, text, text, text) is 'CF-247 s1753 (Tier 1, $0): read a university''s own sitemap by plain HTTP into a site map and its plan';
