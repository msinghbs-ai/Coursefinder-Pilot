-- CF-247 s1614 (S2-Build, 4 Dec 2026; Platform Admin 19:40 queue (3), COORD-20261204-080 (5a)): a one-page capture that keeps the query string.
--   The discovery crawl keeps only the path of its root (security.ondemand_discovery_crawl_v1), and a Firecrawl crawl stored UWA's fee list
--   (https://www.fees.uwa.edu.au/Browse/BrowseCourses) without the query that selects the list. The list pages differ only by their query string.
--   (a) security.ondemand_page_capture_v1(provider, url, reason, via, read) captures exactly one address on the provider's own site or a subdomain,
--       with its query string kept (only a #fragment is dropped). It opens the on-demand request, reserves ondemand.scrape_worst_credits first
--       (page limit 1), records the capture as a pipeline.ondemand_crawls row (page_url, page_read) and dispatches the edge function ondemand-crawl
--       with action "page". read 'direct_first' (default) reads the page directly first ($0, robots.txt respected) and only then through Firecrawl;
--       read 'firecrawl' goes straight to Firecrawl (for a page the direct read cannot render). English only: the page is asked for in English and a
--       page whose <html lang> is another language is not stored (D41). A redirect to another address is not stored.
--   (b) public.svc_ondemand_crawl_page_v1 records a captured page only at the requested address (NOT_THE_REQUESTED_ADDRESS otherwise) and labels
--       how it was read (direct_read or firecrawl_scrape; crawl pages stay firecrawl_crawl). The reservation settles at the credits used (0 for a
--       direct read) through the unchanged public.svc_ondemand_crawl_finish_v1.
-- Replaces: public.svc_ondemand_crawl_page_v1 (md5 298aec62…), in place: two exact replacements, each found once.
-- Retires: nothing (the whole-site crawl stays for discovery).
-- No cron, job or new setting (reads ondemand.crawl_on and ondemand.scrape_worst_credits). Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure)) <> '298aec6244f0bfeaa31e83274cffec01' then
    raise exception 's1614 pre-check: public.svc_ondemand_crawl_page_v1'; end if;
  if to_regprocedure('security.ondemand_page_capture_v1(uuid,text,text,text,text)') is not null then raise exception 's1614 pre-check: capture function exists'; end if;
end $pre$;

alter table pipeline.ondemand_crawls add column if not exists page_url text;
alter table pipeline.ondemand_crawls add column if not exists page_read text check (page_read in ('direct_first', 'firecrawl'));
comment on column pipeline.ondemand_crawls.page_url is 'CF-247 s1614: the one address a page capture reads, query string kept (null for a crawl)';
comment on column pipeline.ondemand_crawls.page_read is 'CF-247 s1614: how a page capture reads: direct_first ($0 direct read, then Firecrawl) or firecrawl (null for a crawl)';

create or replace function security.ondemand_page_capture_v1(p_provider uuid, p_url text, p_reason text, p_via text default 'claude_session', p_read text default 'direct_first')
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_id uuid := gen_random_uuid(); v_req jsonb; v_res jsonb; v_why text; v_site text; v_host text; v_url text; v_limit int; v_map int;
        v_open_via text := case when p_via in ('claude_session', 'admin_screen', 'fi', 'aer', 'desc', 's1') then p_via else 'claude_session' end;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if coalesce(p_read, '') not in ('direct_first', 'firecrawl') then raise exception 'INVALID_INPUT: read is direct_first or firecrawl' using errcode = '22023'; end if;
  v_url := regexp_replace(btrim(coalesce(p_url, '')), '#.*$', '');  -- only the fragment goes; the query string is the page
  if v_url !~* '^https://[^/?#@\s]+([/?][^\s]*)?$' then raise exception 'INVALID_INPUT: the address must be one https address' using errcode = '22023'; end if;
  select lower(regexp_replace(regexp_replace(coalesce(p.website, ''), '^https?://', '', 'i'), '^www\.|[/:?#].*$', '', 'g')) into v_site
    from catalogue.providers p where p.id = p_provider;
  v_host := lower(substring(v_url from '^https://([^/?#]+)'));
  if coalesce(v_site, '') = '' then raise exception 'INVALID_INPUT: the provider has no registered website' using errcode = '22023'; end if;
  if not (v_host = v_site or v_host like '%.' || v_site) then
    raise exception 'INVALID_INPUT: % is not the provider''s own site (%)', v_host, v_site using errcode = '22023';
  end if;
  v_url := 'https://' || v_host || coalesce(substring(v_url from '^https://[^/?#]+([/?].*)$'), '/');
  if length(v_url) > 1000 then raise exception 'INVALID_INPUT: the address is longer than 1,000 characters' using errcode = '22023'; end if;
  select x.version into v_map from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.state in ('qualified', 'active')
   order by x.version desc limit 1;
  v_limit := greatest(ceil(security.pipeline_num_v1('ondemand.scrape_worst_credits', 5))::int, 1);
  v_why := case when security.pipeline_num_v1('ondemand.crawl_on', 0) < 1 then 'HELD:CRAWL_OFF'
                when exists (select 1 from pipeline.ondemand_crawls c where c.page_url = v_url and c.state in ('starting', 'running')) then 'a capture of this address is in progress' end;
  if v_why is null then
    v_req := security.on_demand_open_v1(v_open_via, btrim(p_reason), array[p_provider],
                                        jsonb_build_object('credit_cap', v_limit, 'crawl', v_id, 'page_capture', true, 'url', v_url), null, array['firecrawl']);
    v_res := security.spend_reserve_v1('ondemand-crawl:' || v_id::text, v_limit, 'ondemand_crawl', p_provider, v_url, (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text);
    if not coalesce((v_res->>'reserved')::boolean, false) then v_why := 'spend ' || coalesce(v_res->>'refusal', 'refused'); perform security.on_demand_close_v1((v_req->>'id')::uuid); end if;
  end if;
  insert into pipeline.ondemand_crawls (id, provider_id, mapping_version, request_id, reservation_key, include_paths, page_limit, page_url, page_read, state, refused, reason, requested_via, finished_at)
  values (v_id, p_provider, coalesce(v_map, 0), (v_req->>'id')::uuid, 'ondemand-crawl:' || v_id::text, '{}'::text[], 1, v_url, p_read,
          case when v_why is null then 'starting' else 'refused' end, v_why, btrim(p_reason), coalesce(p_via, 'claude_session'), case when v_why is not null then now() end);
  if v_why is not null then return jsonb_build_object('crawl_id', v_id, 'state', 'refused', 'refused', v_why, 'url', v_url); end if;
  perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', 'page', 'crawl_id', v_id, 'provider_id', p_provider, 'url', v_url, 'read', p_read));
  return jsonb_build_object('crawl_id', v_id, 'state', 'starting', 'url', v_url, 'read', p_read, 'reserved', v_limit, 'request_id', v_req->>'id',
                            'next', 'select state, pages_stored, credits_used, refused from pipeline.ondemand_crawls where id = ''' || v_id || '''');
end $function$;

comment on function security.ondemand_page_capture_v1(uuid, text, text, text, text) is
  'CF-247 s1614: capture one address on the provider''s own site with its query string kept (page limit 1, reserved first, settled at credits used; English only)';
revoke all on function security.ondemand_page_capture_v1(uuid, text, text, text, text) from public, anon, authenticated;  -- as the two crawl starts: postgres only

do $s1614$
declare d text; o text;
begin
  d := pg_get_functiondef('public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure);
  o := $o$  if r.id is null then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_CRAWL'); end if;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1614: the crawl check was not found once'; end if;
  d := replace(d, o, o || $n$
  -- s1614: a page capture records only the address it was asked for (the query string is part of the address)
  if r.page_url is not null and p_url is distinct from r.page_url then return jsonb_build_object('ok', false, 'code', 'NOT_THE_REQUESTED_ADDRESS'); end if;$n$);
  o := $o$'read_via', 'firecrawl_crawl'$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1614: the read_via label was not found once'; end if;
  d := replace(d, o, $n$'read_via', case when r.page_url is null then 'firecrawl_crawl' when p_job like '%:direct' then 'direct_read' else 'firecrawl_scrape' end$n$);
  execute d;
end $s1614$;
