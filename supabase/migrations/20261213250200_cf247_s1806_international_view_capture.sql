-- CF-247 s1806 (S1-Build, 8 Dec 2026; COORD-20261208-426 item 10, handed to S1-Build by COORD-20261208-439; Platform Admin "Yes to all"
--   8 Dec 2026 09:24): the international view of a course page is captured the way the university's mapping declares it (page_view).
--   - La Trobe v8 (intl_url "#/overview?studentType=int"): a client-side route. A plain read gets the domestic view, and
--     ondemand_page_capture_v2 drops the fragment.
--   - UTS v9 (cookie student-type=international): cookie names with "-" were refused.
--   - Sydney v18 (local_storage page-course-search.personalisation): there was no way to set it.
--   - Melbourne v13 (query residency=international): the page shows the domestic view until it is rendered.
--   The university-run fetch stage captured every planned course address with no view at all.
--   1. security.page_view_capture_v1(provider, year) turns the provider's declared page_view into a checked capture view:
--      - the mapping is the active one first, then qualified, then the newest draft;
--      - cookie: a cookie name of RFC 6265 token characters, sent on the direct read only, never to another host;
--      - fragment (from an intl_url suffix with "#"), local_storage (key and value, {year} filled with the reporting year) and query:
--        a rendered Firecrawl read, waiting ondemand.view_wait_ms;
--      - the declared marker, if any.
--      An unknown or malformed page_view gives no view, so the capture is made as before.
--   2. security.ondemand_page_capture_view_v1 is ondemand_page_capture_v2 plus a view. The view is kept on the capture
--      (pipeline.ondemand_crawls.request_view, a new column) before the edge call leaves, because the call is sent on commit.
--      ondemand-crawl v1.12.0 reads it with public.svc_ondemand_crawl_view_v1.
--      A page whose text does not show the view's marker is refused INTERNATIONAL_VIEW_NOT_SHOWN and never stored.
--      Local storage is set by a fixed Firecrawl script built from the checked key and value (no other script is ever sent).
--   3. security.workflow_stage_v1 (fetch) captures course addresses with the provider's view. Calendars, fee lists and policies are
--      captured as before. One guarded in-place edit, live md5 checked.
-- Replaces: security.workflow_stage_v1 as live on 8 Dec 2026 (prosrc md5 7b6448a561ca73f44fe3eaa4d316c684): the fetch stage's capture call.
-- Retires: nothing.
-- G1: no job. G2: the wait after rendering is the setting ondemand.view_wait_ms (Settings › Pipeline settings). G3: no consumer object.
-- Nothing dropped or deleted. Spend: a rendered view is a Firecrawl read (the read order already puts Firecrawl first).
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

alter table pipeline.ondemand_crawls add column if not exists request_view jsonb;
comment on column pipeline.ondemand_crawls.request_view is 'CF-247 s1806: the international view this capture applies (security.page_view_capture_v1): cookie, fragment, local_storage or query, with its marker and wait. Null: the page is captured as it is served.';

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'ondemand.view_wait_ms', 'On demand: wait after rendering an international view',
        'A course page whose international view is a client-side route, local storage or a query is rendered by Firecrawl; it waits this long after loading (and after setting local storage and reloading) before the page is read.',
        'number', '3000'::jsonb, 0, 30000, 'ms', 1955, 'CF-247 s1806 seed (COORD-20261208-426 item 10)', 'On-demand runs', 'security.page_view_capture_v1 (ondemand-crawl v1.12.0)')
on conflict (toolset_key, key) do nothing;

create or replace function security.page_view_capture_v1(p_provider uuid, p_year integer default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
-- s1806: the provider's declared international view (mapping page_view) as a checked capture view, or null (capture as served)
declare pv jsonb; t text; v jsonb; mk text; nm text; val text; sfx text; frag text; k text; lsv text;
  w int := greatest(0, least(security.pipeline_num_v1('ondemand.view_wait_ms', 3000)::int, 30000));  -- fixed: Firecrawl allows at most 30 s of wait (fire guard)
  yr int := coalesce(p_year, security.d74_reporting_year_v1());
begin
  select x.mapping -> 'page_view' into pv from pipeline.uni_adapter_mapping_versions x
   where x.provider_id = p_provider and x.state in ('active', 'qualified', 'draft') and jsonb_typeof(x.mapping -> 'page_view') = 'object'
   order by case x.state when 'active' then 1 when 'qualified' then 2 else 3 end, x.version desc limit 1;
  if pv is null then return null; end if;
  t := pv ->> 'type';
  mk := nullif(btrim(coalesce(pv ->> 'marker', '')), '');
  if mk is not null and length(mk) > 200 then mk := null; end if;
  if t = 'cookie' then
    nm := pv ->> 'name'; val := coalesce(pv ->> 'value', '');
    if nm !~ '^[!#$%&''*+.^_`|~0-9A-Za-z-]{1,100}$' or val !~ '^[^;\s,"\\]{0,200}$' then return null; end if;
    v := jsonb_build_object('type', 'cookie', 'cookie', nm || '=' || val);
  elsif t = 'intl_url' then
    sfx := coalesce(pv ->> 'suffix', '');
    if position('#' in sfx) = 0 then
      v := jsonb_build_object('type', 'query', 'render', true, 'wait_ms', w);  -- the planned address already carries the view
    else
      frag := substring(sfx from position('#' in sfx) + 1);
      if length(frag) > 300 or frag !~ '^[^\s<>"''`\\]+$' then return null; end if;  -- fixed: a regular expression repeats at most 255 times
      v := jsonb_build_object('type', 'fragment', 'fragment', frag, 'render', true, 'wait_ms', w);
    end if;
  elsif t = 'local_storage' then
    k := pv ->> 'key';
    lsv := case jsonb_typeof(pv -> 'value') when 'string' then pv ->> 'value' when 'object' then (pv -> 'value')::text end;
    if k !~ '^[^\s]{1,200}$' or lsv is null then return null; end if;
    lsv := replace(lsv, '{year}', yr::text);
    if length(lsv) > 2000 then return null; end if;
    v := jsonb_build_object('type', 'local_storage', 'ls_key', k, 'ls_value', lsv, 'render', true, 'wait_ms', w);
  elsif t = 'query' then
    v := jsonb_build_object('type', 'query', 'render', true, 'wait_ms', w);
  else
    return null;
  end if;
  return v || case when mk is not null then jsonb_build_object('marker', mk) else '{}'::jsonb end;
end $function$;
revoke all on function security.page_view_capture_v1(uuid, integer) from public, anon, authenticated;

create or replace function security.ondemand_page_capture_view_v1(p_provider uuid, p_url text, p_reason text, p_via text, p_read text, p_view jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- s1806: ondemand_page_capture_v2 with a capture view (security.page_view_capture_v1). The view is kept on the capture before the edge call
-- leaves (it is sent on commit), and ondemand-crawl reads it with public.svc_ondemand_crawl_view_v1. No view: exactly ondemand_page_capture_v2.
declare v_res jsonb;
begin
  v_res := security.ondemand_page_capture_v2(p_provider, p_url, p_reason, p_via, p_read, null);
  if p_view is not null and v_res ->> 'state' = 'starting' then
    update pipeline.ondemand_crawls c set request_view = p_view where c.id = (v_res ->> 'crawl_id')::uuid;
    v_res := v_res || jsonb_build_object('view', p_view ->> 'type');
  end if;
  return v_res;
end $function$;
revoke all on function security.ondemand_page_capture_view_v1(uuid, text, text, text, text, jsonb) from public, anon, authenticated;

create or replace function public.svc_ondemand_crawl_view_v1(p_crawl uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
-- s1806: the capture view of one page capture, for ondemand-crawl (service role only)
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return (select c.request_view from pipeline.ondemand_crawls c where c.id = p_crawl);
end $function$;
revoke all on function public.svc_ondemand_crawl_view_v1(uuid) from public, anon, authenticated;
grant execute on function public.svc_ondemand_crawl_view_v1(uuid) to service_role;

do $m$
declare
  d text;
  a1_old constant text := $o$    for q in select f.id, f.url from pipeline.university_fetch_plans f$o$;
  a1_new constant text := $o$    for q in select f.id, f.url, f.kind from pipeline.university_fetch_plans f  -- s1806: the kind decides the view$o$;
  a2_old constant text := $o$        v_res := security.ondemand_page_capture_v2(r.provider_id, q.url, 'workflow run ' || p_run || ' fetch', 'claude_session', coalesce(p_config->>'read', 'direct_first'), null);$o$;
  a2_new constant text := $o$        v_res := security.ondemand_page_capture_view_v1(r.provider_id, q.url, 'workflow run ' || p_run || ' fetch', 'claude_session', coalesce(p_config->>'read', 'direct_first'),
                   case when q.kind = 'course' then security.page_view_capture_v1(r.provider_id) end);  -- s1806 (item 10): a course page in its international view$o$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.workflow_stage_v1'::regproc) <> '7b6448a561ca73f44fe3eaa4d316c684' then
    raise exception 's1806 pre-check: workflow_stage_v1 changed';
  end if;
  d := pg_get_functiondef('security.workflow_stage_v1'::regproc);
  if (length(d) - length(replace(d, a1_old, ''))) / length(a1_old) <> 1 then raise exception 's1806: anchor a1 not found exactly once'; end if;
  if (length(d) - length(replace(d, a2_old, ''))) / length(a2_old) <> 1 then raise exception 's1806: anchor a2 not found exactly once'; end if;
  execute replace(replace(d, a1_old, a1_new), a2_old, a2_new);
  if position('security.ondemand_page_capture_view_v1(r.provider_id' in (select prosrc from pg_proc where oid = 'security.workflow_stage_v1'::regproc)) = 0 then
    raise exception 's1806 post-check: the fetch edit is not in the live body';
  end if;
end $m$;

-- read back: the four declared views become capture views; a provider with none gives none
do $rb$
declare v jsonb;
begin
  v := security.page_view_capture_v1('9d22a19e-c3f7-4012-b738-17bc0b481e7f');  -- UTS
  if v is not null and v ->> 'cookie' is distinct from 'student-type=international' then raise exception 's1806 read-back: UTS cookie view is %', v; end if;
  v := security.page_view_capture_v1('4f86e09a-557c-4544-a0a3-3eb5dc8468a9');  -- La Trobe
  if v is not null and (v ->> 'type' <> 'fragment' or v ->> 'fragment' <> '/overview?studentType=int') then raise exception 's1806 read-back: La Trobe view is %', v; end if;
  v := security.page_view_capture_v1('68022bdf-43e8-44b3-ac14-e9eed9f71e83');  -- Sydney
  if v is not null and (v ->> 'type' <> 'local_storage' or v ->> 'ls_key' <> 'page-course-search.personalisation' or v ->> 'ls_value' like '%{year}%') then
    raise exception 's1806 read-back: Sydney view is %', v; end if;
end $rb$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'security.page_view_capture_v1', 'Layer 1', 'Capture', 'The provider''s declared international view as a checked capture view (cookie, fragment, local storage, query)', 'active', 's1806', 'COORD-20261208-426 item 10'),
  ('function', 'security.ondemand_page_capture_view_v1', 'Layer 1', 'Capture', 'A page capture with an international view', 'active', 's1806', 'COORD-20261208-426 item 10'),
  ('function', 'public.svc_ondemand_crawl_view_v1', 'Layer 1', 'Capture', 'The capture view of one page capture, for ondemand-crawl', 'active', 's1806', 'COORD-20261208-426 item 10'),
  ('setting', 'pipeline.ondemand.view_wait_ms', 'Layer 1', 'Capture', 'Wait after rendering an international view', 'active', 's1806', 'COORD-20261208-426 item 10')
on conflict do nothing;
