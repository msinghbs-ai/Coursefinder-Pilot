-- CF-247 D24 (S1-AER & Scholarships, SS-Pilot, 3 Dec 2026). D26 (Platform Admin, delegated to SS-Pilot-Coordination 23:10 and 23:18 AEDT): one migration,
-- no pull request; the SQL file goes to S1-Build for repository parity. Greenfield onboarding of a university that has no courses and no qualified
-- mapping (Queen's, Carleton and Western are the first three).
-- (a) security.ondemand_discovery_crawl_v1: a discovery crawl of the university's own site. It needs no qualified mapping. The root must be the
--     provider's registered website host or one of its subdomains. A university with no active course gets the first-crawl page limit
--     (pipeline setting ondemand.crawl_first_pages); otherwise the usual courses x ondemand.crawl_limit_factor. The same switch (ondemand.crawl_on),
--     on-demand request, spend reservation, crawl row and thin dispatch (edge ondemand-crawl, unchanged) as security.ondemand_crawl_start_v1.
--     security.ondemand_crawl_start_v1 now hands a university with no qualified mapping to the discovery crawl at its website root, and an
--     on-demand request is always opened as 'claude_session' or 'admin_screen' (pipeline.on_demand_requests allows only those); the caller's
--     lane name (for example 'aer') is kept on the crawl row.
-- (b) public.svc_ondemand_crawl_page_v1 also records each newly stored page as a pipeline.evidence_artifacts row (source_snapshot, text/html,
--     storage path, sha256, provider in metadata), so the reader container can read it by evidence id. pipeline.ondemand_crawl_pages gains
--     evidence_id. A page already recorded for the crawl is not recorded twice.
-- Replaces: security.ondemand_crawl_start_v1 (md5 0f7c8fff4f1d17428b6a3a3bdb352cf1 checked first) and public.svc_ondemand_crawl_page_v1
--           (md5 2549505b14dda5545c2c3a38a7eedcee checked first), in place.
-- Retires: nothing.
-- New setting: ondemand.crawl_first_pages (G2). No new table, cron, job or edge function. Nothing is switched on here: ondemand.crawl_on stays as it is.

do $pre$
begin
  if md5(pg_get_functiondef('security.ondemand_crawl_start_v1(uuid,text,text)'::regprocedure)) <> '0f7c8fff4f1d17428b6a3a3bdb352cf1' then
    raise exception 'D24 pre-check: security.ondemand_crawl_start_v1 is not the expected definition'; end if;
  if md5(pg_get_functiondef('public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure)) <> '2549505b14dda5545c2c3a38a7eedcee' then
    raise exception 'D24 pre-check: public.svc_ondemand_crawl_page_v1 is not the expected definition'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'ondemand.crawl_first_pages', 'OnDemand crawl: first-crawl page limit',
        'Pages a discovery crawl may store for a university that has no active course yet (its course list, entry requirement and scholarship pages).',
        'number', to_jsonb(200), 20, 1000, 'pages', 3474, 'CF-247 D24 (D26 delegated, 3 Dec 2026): greenfield onboarding of universities with no courses',
        'Job sizes', 'security.ondemand_discovery_crawl_v1 (D24)')
on conflict do nothing;

alter table pipeline.ondemand_crawl_pages add column if not exists evidence_id uuid references pipeline.evidence_artifacts(id);
comment on column pipeline.ondemand_crawl_pages.evidence_id is 'D24: the evidence row the reader container reads this stored page by';

create or replace function security.ondemand_discovery_crawl_v1(p_provider uuid, p_root_url text, p_include_paths text[], p_reason text,
                                                                 p_via text default 'claude_session')
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare v_id uuid := gen_random_uuid(); v_n int; v_limit int; v_req jsonb; v_res jsonb; v_why text; v_site text; v_host text; v_root text;
        v_paths text[] := coalesce(p_include_paths, '{}'::text[]); v_map int;
        v_open_via text := case when p_via in ('claude_session', 'admin_screen') then p_via else 'claude_session' end;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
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
  v_limit := case when v_n = 0 then security.pipeline_num_v1('ondemand.crawl_first_pages', 200)::int
                  else ceil(v_n * security.pipeline_num_v1('ondemand.crawl_limit_factor', 1.3))::int end;
  v_why := case when security.pipeline_num_v1('ondemand.crawl_on', 0) < 1 then 'HELD:CRAWL_OFF'
                when exists (select 1 from pipeline.ondemand_crawls c where c.provider_id = p_provider and c.state in ('starting', 'running')) then 'a crawl of this university is in progress'
                when v_limit < 1 then 'no page limit' end;
  if v_why is null then
    v_req := security.on_demand_open_v1(v_open_via, btrim(p_reason), array[p_provider], jsonb_build_object('credit_cap', v_limit, 'crawl', v_id, 'discovery', true), null, array['firecrawl']);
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
                            'discovery', true, 'courses', v_n, 'request_id', v_req->>'id');
end $function$;
comment on function security.ondemand_discovery_crawl_v1(uuid, text, text[], text, text) is
  'CF-247 D24: discovery crawl of a university''s own site (no qualified mapping needed); first-crawl page limit when it has no course';
revoke all on function security.ondemand_discovery_crawl_v1(uuid, text, text[], text, text) from public, anon, authenticated;

create or replace function security.ondemand_crawl_start_v1(p_provider uuid, p_reason text, p_via text DEFAULT 'claude_session'::text)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare v pipeline.uni_adapter_mapping_versions%rowtype; v_id uuid := gen_random_uuid(); v_n int; v_limit int; v_paths text[]; v_req jsonb; v_res jsonb; v_root text; v_why text;
        v_open_via text := case when p_via in ('claude_session', 'admin_screen') then p_via else 'claude_session' end;  -- D24: the request table allows these two
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select * into v from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.state in ('qualified', 'active') order by x.version desc limit 1;
  -- D24: a university with no qualified mapping is crawled for discovery at its registered website root
  if v.provider_id is null and exists (select 1 from catalogue.providers p where p.id = p_provider and coalesce(p.website, '') <> '') then
    return security.ondemand_discovery_crawl_v1(p_provider, (select p.website from catalogue.providers p where p.id = p_provider), '{}'::text[], p_reason, p_via);
  end if;
  select count(*) into v_n from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active';
  v_limit := case when v_n = 0 then security.pipeline_num_v1('ondemand.crawl_first_pages', 200)::int
                  else ceil(v_n * security.pipeline_num_v1('ondemand.crawl_limit_factor', 1.3))::int end;
  v_paths := array[coalesce(substring(v.mapping->>'url_pattern' from '^[^/]+(/[^(\[\\]*)'), '/')];  -- the fixed path prefix of the course URL pattern
  v_root := 'https://' || split_part(coalesce(v.mapping->>'url_pattern', ''), '/', 1);
  v_root := replace(v_root, '\.', '.');
  v_why := case when security.pipeline_num_v1('ondemand.crawl_on', 0) < 1 then 'HELD:CRAWL_OFF'
                when v.provider_id is null then 'no qualified mapping'
                when v_limit < 1 then 'no active courses' end;
  if v_why is null then
    v_req := security.on_demand_open_v1(v_open_via, btrim(p_reason), array[p_provider], jsonb_build_object('credit_cap', v_limit, 'crawl', v_id), null, array['firecrawl']);
    v_res := security.spend_reserve_v1('ondemand-crawl:' || v_id::text, v_limit, 'ondemand_crawl', p_provider, v_root, (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text);
    if not coalesce((v_res->>'reserved')::boolean, false) then v_why := 'spend ' || coalesce(v_res->>'refusal', 'refused'); perform security.on_demand_close_v1((v_req->>'id')::uuid); end if;
  end if;
  insert into pipeline.ondemand_crawls (id, provider_id, mapping_version, request_id, reservation_key, include_paths, page_limit, state, refused, reason, requested_via, finished_at)
  values (v_id, p_provider, coalesce(v.version, 0), (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text, v_paths, greatest(v_limit, 1),
          case when v_why is null then 'starting' else 'refused' end, v_why, btrim(p_reason), coalesce(p_via, 'claude_session'), case when v_why is not null then now() end);
  if v_why is not null then return jsonb_build_object('crawl_id', v_id, 'state', 'refused', 'refused', v_why); end if;
  perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', 'start', 'crawl_id', v_id, 'provider_id', p_provider, 'url', v_root, 'include_paths', to_jsonb(v_paths), 'limit', v_limit));
  return jsonb_build_object('crawl_id', v_id, 'state', 'starting', 'url', v_root, 'include_paths', to_jsonb(v_paths), 'limit', v_limit, 'reserved', v_limit);
end $function$;

create or replace function public.svc_ondemand_crawl_page_v1(p_job text, p_url text, p_storage_path text, p_sha256 text)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare r pipeline.ondemand_crawls%rowtype; v_new boolean; v_ev uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into r from pipeline.ondemand_crawls c where c.firecrawl_job_id = p_job and c.state = 'running';
  if r.id is null then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_CRAWL'); end if;
  insert into pipeline.ondemand_crawl_pages (crawl_id, url, storage_path, sha256) values (r.id, left(p_url, 1000), p_storage_path, lower(p_sha256))
  on conflict do nothing returning true into v_new;
  if coalesce(v_new, false) then
    -- D24: the stored page becomes evidence the reader container reads by id (the file is gzipped HTML; the container checks the sha256)
    insert into pipeline.evidence_artifacts (entity_id, evidence_type, source_url, storage_path, content_hash, mime_type, metadata)
    values (case when exists (select 1 from pim.entity_registry e where e.id = r.provider_id) then r.provider_id end, 'source_snapshot', left(p_url, 1000),
            p_storage_path, lower(p_sha256), 'text/html',
            jsonb_build_object('url', left(p_url, 1000), 'provider_id', r.provider_id, 'crawl_id', r.id, 'firecrawl_job', p_job, 'pilot', 'crawl:' || r.id::text,
                               'kind', 'ondemand_crawl_page', 'read_via', 'firecrawl_crawl', 'requested_via', r.requested_via))
    returning id into v_ev;
    update pipeline.ondemand_crawl_pages set evidence_id = v_ev where crawl_id = r.id and url = left(p_url, 1000);
    update pipeline.ondemand_crawls set pages_stored = pages_stored + 1 where id = r.id;
  end if;
  return jsonb_build_object('ok', true, 'evidence_id', v_ev);
end $function$;
