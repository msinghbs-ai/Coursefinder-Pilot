-- CF-247 v7.2 close, items 2 and 8: re-capture a course page through the university's declared international view (self-recovery), and declared clicks
-- in a capture. With the gap decider's edits for items 5 (country rule rows in its fingerprint) and 7 (the stored copy it reads).
-- Approval (RULE 0.1): "v7.2 close: reader gaps and self-recovery", approved by name, in writing, by the Platform Admin on 10 Dec 2026 07:52 AEDT
--   ("build today").
-- Item 2. A D74 refusal INTERNATIONAL_VIEW_UNPROVED or DOMESTIC_VIEW_SELECTED means the stored copy is not the international view. The gap decider could
--   only close it, send it to Layer 4, re-find the page or queue a read of the same copy; none captures the declared view.
--   - pipeline.gap_reason_actions.view_action ('recapture_declared_view' or null): a reason whose row names it re-captures the course page through the
--     university's declared view first; otherwise (no view can be built, a capture within gap.recapture_view_retry_hours) the row's own action stands.
--     A column beside action because widening action's check needs "alter table ... drop constraint", which the deploy refuses. COORD sets the rows.
--   - security.declared_view_url_v1(provider, link, year): the address of the declared view, from the provider's active, qualified or module-active
--     mapping (page_view query: the link with the query, {year} set; data_path: the template with {year} and the link's last segment, when it has no
--     {any}; intl_url: the link with a suffix that is not a fragment; any view that declares actions: the link with those steps), on the provider's own
--     host; null when none can be built.
--   - security.declared_view_capture_v1: at most gap.recapture_view_daily_per_provider captures a provider in 24 hours and one an address within
--     gap.recapture_view_retry_hours; read route gap.recapture_view_read (direct_first or firecrawl; a view with steps is read through Firecrawl);
--     security.ondemand_page_capture_v3 with via 'declared_view'. public.svc_ondemand_crawl_page_v1 queues page_text_v1 and fields_v1 (the reporting year)
--     for the stored page, so D74 judges it with the rest.
--   - security.gap_decide_v1 returns action recapture_declared_view (its own fingerprint, so it runs); security.gap_controller_tick_v1 executes it.
-- Item 8. Some sites show the international or next-year view only after a click (a tab, a year menu, an audience switch kept in browser storage).
--   - A mapping page_view may declare actions: Firecrawl steps click {selector[, all]}, wait {milliseconds | selector}, scroll {direction}; nothing is
--     typed, pressed or submitted, so no sign-in or challenge is passed. security.page_view_actions_check_v1 checks them (at most
--     ondemand.view_actions_max steps, a wait of at most ondemand.view_action_wait_max_ms); security.uni_adapter_mapping_check_v1 refuses a mapping whose
--     steps fail. The selectors are configuration in the mapping.
--   - security.ondemand_page_capture_v3 (v2 plus p_actions): the steps go to the ondemand-crawl edge function, which sends them with one Firecrawl scrape
--     (robots.txt read first; a challenge page refused, never bypassed). The steps are kept on the crawl row (pipeline.ondemand_crawls.page_actions).
-- Replaces: security.gap_decide_v1 (pg_get_functiondef md5 994ed3ff937958731ab12556efe23bb6), security.gap_controller_tick_v1 (fc81543ccdd9620d1a8064dda13c7ebd),
--   security.ondemand_page_capture_v2 (91b7fcdfe248ca6333f8bbdc3dd472d7), public.svc_ondemand_crawl_page_v1 (4a19dd0ae05f62f15d7c3feb557827df),
--   security.uni_adapter_mapping_check_v1 (057af6d16acecb28839ccd4dd42cc301): exact edits, each found once.
-- Retires: nothing (security.ondemand_page_capture_v2 stays the capture; v3 adds the steps and calls it).
-- Guards: md5 pre-checks, edit points found exactly once, read-back below. G1: no job (the existing gap controller job runs it). G2: every number is a
--   setting. G3: no consumer object. Spend: a capture reserves as every on-demand capture does (ondemand.scrape_worst_credits). No catalogue value: no
--   university, address, selector or phrase. Nothing is dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $pre$
declare x record;
begin
  for x in select * from (values
    ('security.gap_decide_v1(uuid,text,integer,jsonb)', '994ed3ff937958731ab12556efe23bb6'),
    ('security.gap_controller_tick_v1()', 'fc81543ccdd9620d1a8064dda13c7ebd'),
    ('security.ondemand_page_capture_v2(uuid,text,text,text,text,text)', '91b7fcdfe248ca6333f8bbdc3dd472d7'),
    ('public.svc_ondemand_crawl_page_v1(text,text,text,text)', '4a19dd0ae05f62f15d7c3feb557827df'),
    ('security.uni_adapter_mapping_check_v1(jsonb)', '057af6d16acecb28839ccd4dd42cc301')) v(sig, m)
  loop
    if md5(pg_get_functiondef(x.sig::regprocedure)) <> x.m then raise exception 'v7.2 close items 2 and 8 pre-check: % is not the expected live body', x.sig; end if;
  end loop;
  -- the gap decider's edits call security.reader_rules_country_fp_v1 (20261214110100) and security.page_copy_rank_v1 (20261214110400), applied before
  -- this file; each file's rolled-back dry run runs alone, and a plpgsql body is not resolved until it runs, so neither is required here
end $pre$;

-- settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
values
  ('pipeline', 'gap.recapture_view_daily_per_provider', 'Gap controller: declared-view re-captures a university in 24 hours',
   'At most this many course pages of one university are re-captured through its declared international view in any 24 hours (each is an on-demand capture). 0 stops them.',
   'number', '20'::jsonb, 0, 1000, 'captures', 3725, 'CF-247 v7.2 close item 2', 'Gap controller', 'security.declared_view_capture_v1 (gap_controller_tick_v1)', now()),
  ('pipeline', 'gap.recapture_view_retry_hours', 'Gap controller: re-capture the same declared view again after',
   'A course page captured through its declared international view is not captured again within this many hours; meanwhile the reason''s own action stands.',
   'number', '168'::jsonb, 1, 2160, 'hours', 3726, 'CF-247 v7.2 close item 2', 'Gap controller', 'security.declared_view_capture_due_v1 (gap_decide_v1)', now()),
  ('pipeline', 'gap.recapture_view_read', 'Gap controller: how a declared view is read',
   'direct_first: the read order of the reader rule all.read_order (robots.txt first); firecrawl: one Firecrawl scrape. A view that declares click or wait steps is always read through Firecrawl.',
   'text', '"direct_first"'::jsonb, null, null, 'route', 3727, 'CF-247 v7.2 close item 2', 'Gap controller', 'security.declared_view_capture_v1', now()),
  ('pipeline', 'ondemand.view_actions_max', 'OnDemand capture: declared steps a page view may take',
   'The most click, wait and scroll steps a mapping page_view may declare for one capture.',
   'number', '8'::jsonb, 1, 20, 'steps', 3472, 'CF-247 v7.2 close item 8', 'Job sizes', 'security.page_view_actions_check_v1 (uni_adapter_mapping_check_v1, ondemand_page_capture_v3)', now()),
  ('pipeline', 'ondemand.view_action_wait_max_ms', 'OnDemand capture: longest declared wait',
   'The longest wait step a mapping page_view may declare, in milliseconds.',
   'number', '10000'::jsonb, 0, 60000, 'milliseconds', 3473, 'CF-247 v7.2 close item 8', 'Job sizes', 'security.page_view_actions_check_v1', now())
on conflict (toolset_key, key) do nothing;

alter table pipeline.gap_reason_actions add column if not exists view_action text
  constraint gap_reason_actions_view_action_check check (view_action is null or view_action in ('recapture_declared_view'));
comment on column pipeline.gap_reason_actions.view_action is
  'CF-247 v7.2 close item 2: recapture_declared_view re-captures the course page through the university''s declared international view before the row''s action (when one can be built and none is recent); null: the row''s action only.';
alter table pipeline.ondemand_crawls add column if not exists page_actions jsonb;
comment on column pipeline.ondemand_crawls.page_actions is
  'CF-247 v7.2 close item 8: the declared Firecrawl steps (click, wait, scroll) a page capture was read with; null for a plain capture.';

-- item 8: the declared steps; null when they may be sent
create or replace function security.page_view_actions_check_v1(p_actions jsonb) returns text
language plpgsql stable security definer set search_path to ''
as $function$
declare
  a jsonb;
  v_max int := security.pipeline_num_v1('ondemand.view_actions_max', 8)::int;
  v_wait int := security.pipeline_num_v1('ondemand.view_action_wait_max_ms', 10000)::int;
  v_sel constant text := '^[A-Za-z0-9_#.:=''"()\[\]>+~*^$|, -]{1,200}$';  -- fixed: the characters of a CSS selector (no markup, no braces)
begin
  if p_actions is null then return null; end if;
  if jsonb_typeof(p_actions) <> 'array' or jsonb_array_length(p_actions) = 0 or jsonb_array_length(p_actions) > v_max then
    return format('page_view.actions is a list of 1 to %s steps', v_max);
  end if;
  for a in select * from jsonb_array_elements(p_actions) loop
    if jsonb_typeof(a) <> 'object' then return 'page_view.actions: each step is an object'; end if;
    if a->>'type' = 'click' then
      if exists (select 1 from jsonb_object_keys(a) k where k not in ('type', 'selector', 'all')) or coalesce(a->>'selector', '') !~ v_sel
         or (a ? 'all' and jsonb_typeof(a->'all') <> 'boolean') then
        return 'page_view.actions: a click names one CSS selector (and all: true or false)';
      end if;
    elsif a->>'type' = 'wait' then
      if exists (select 1 from jsonb_object_keys(a) k where k not in ('type', 'milliseconds', 'selector')) or (a ? 'milliseconds') = (a ? 'selector')
         or (a ? 'milliseconds' and (jsonb_typeof(a->'milliseconds') <> 'number' or (a->>'milliseconds')::numeric <> trunc((a->>'milliseconds')::numeric)
                                     or (a->>'milliseconds')::numeric < 1 or (a->>'milliseconds')::numeric > v_wait))
         or (a ? 'selector' and coalesce(a->>'selector', '') !~ v_sel) then
        return format('page_view.actions: a wait is milliseconds (1 to %s) or one CSS selector', v_wait);
      end if;
    elsif a->>'type' = 'scroll' then
      if exists (select 1 from jsonb_object_keys(a) k where k not in ('type', 'direction')) or coalesce(a->>'direction', 'down') not in ('up', 'down') then
        return 'page_view.actions: a scroll takes direction up or down';
      end if;
    else
      return 'page_view.actions: only click, wait and scroll steps (nothing is typed, pressed or submitted)';
    end if;
  end loop;
  return null;
end $function$;
comment on function security.page_view_actions_check_v1(jsonb) is
  'CF-247 v7.2 close item 8 (Platform Admin approval 10 Dec 2026 07:52 AEDT): null when a page_view''s declared Firecrawl steps may be sent (click a selector, wait milliseconds or for a selector, scroll; at most ondemand.view_actions_max steps, a wait of at most ondemand.view_action_wait_max_ms); otherwise the problem in words. Default access, as security.uni_adapter_mapping_check_v1 (not a definer function) calls it.';

-- item 8: a page capture with declared steps (read through Firecrawl); without steps, v2 unchanged
create or replace function security.ondemand_page_capture_v3(p_provider uuid, p_url text, p_reason text, p_via text default 'claude_session', p_read text default 'direct_first',
                                                              p_cookie text default null, p_actions jsonb default null)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare v_res jsonb; v_why text;
begin
  if p_actions is null then return security.ondemand_page_capture_v2(p_provider, p_url, p_reason, p_via, p_read, p_cookie); end if;
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then  -- fixed: role rule (as v2)
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  v_why := security.page_view_actions_check_v1(p_actions);
  if v_why is not null then raise exception 'INVALID_INPUT: %', v_why using errcode = '22023'; end if;
  if p_cookie is not null then raise exception 'INVALID_INPUT: declared steps are read through Firecrawl; a cookie capture is a direct read only' using errcode = '22023'; end if;
  if coalesce(p_read, '') = 'original_file' then raise exception 'INVALID_INPUT: declared steps apply to a page capture, not to an original file' using errcode = '22023'; end if;
  perform set_config('cf.capture_actions', p_actions::text, true);
  begin
    v_res := security.ondemand_page_capture_v2(p_provider, p_url, p_reason, p_via, 'firecrawl', null);
  exception when others then
    perform set_config('cf.capture_actions', '', true);
    raise;
  end;
  perform set_config('cf.capture_actions', '', true);
  update pipeline.ondemand_crawls set page_actions = p_actions where id = (v_res->>'crawl_id')::uuid;
  return v_res || jsonb_build_object('actions', jsonb_array_length(p_actions));
end $function$;
revoke all on function security.ondemand_page_capture_v3(uuid, text, text, text, text, text, jsonb) from public, anon, authenticated, service_role;
comment on function security.ondemand_page_capture_v3(uuid, text, text, text, text, text, jsonb) is
  'CF-247 v7.2 close item 8: security.ondemand_page_capture_v2 with the declared Firecrawl steps of a page view (checked by security.page_view_actions_check_v1); a capture with steps is one Firecrawl scrape, robots.txt read first, a challenge never passed. Without steps it is v2.';

-- item 2: the address of the declared view (on the provider's own host), with its steps; null when none can be built
create or replace function security.declared_view_url_v1(p_provider uuid, p_link text, p_year integer) returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
declare v record; v_base text; v_q text; v_url text; v_slug text; v_sfx text;
begin
  v_base := regexp_replace(split_part(btrim(coalesce(p_link, '')), '#', 1), '^https?://', 'https://', 'i');
  if v_base !~* '^https://[^/?#@[:space:]]+' then return null; end if;
  select x.mapping->'page_view' pv, x.version into v from pipeline.uni_adapter_mapping_versions x
   where x.provider_id = p_provider and jsonb_typeof(x.mapping->'page_view') = 'object'
     and (x.state in ('active', 'qualified') or exists (select 1 from pipeline.mapping_module_state s where s.provider_id = x.provider_id and s.active_version = x.version))
   order by (x.state = 'active') desc, x.version desc limit 1;
  if v.pv is null then return null; end if;
  if v.pv->>'type' = 'query' and nullif(btrim(ltrim(btrim(coalesce(v.pv->>'query', '')), '?')), '') is not null then
    v_q := replace(btrim(ltrim(btrim(v.pv->>'query'), '?')), '{year}', coalesce(p_year::text, ''));
    v_url := case when position(lower(v_q) in lower(split_part(v_base, '?', 2))) > 0 then v_base
                  else v_base || case when position('?' in v_base) > 0 then '&' else '?' end || v_q end;
  elsif v.pv->>'type' = 'data_path' and position('{any}' in coalesce(v.pv->>'template', '')) = 0 and p_year is not null then
    v_slug := substring(regexp_replace(split_part(v_base, '?', 1), '/+$', '') from '/([^/]+)$');
    if security.page_view_data_path_rx_v1(v.pv->>'template', v_slug) is null then return null; end if;
    v_url := substring(v_base from '^(https://[^/?#]+)') || replace(replace(v.pv->>'template', '{year}', p_year::text), '{slug}', v_slug);
  elsif v.pv->>'type' = 'intl_url' and nullif(btrim(coalesce(v.pv->>'suffix', '')), '') is not null and btrim(v.pv->>'suffix') !~ '^#' then
    v_sfx := replace(btrim(v.pv->>'suffix'), '{year}', coalesce(p_year::text, ''));
    v_url := case when v_sfx ~ '^[?&]' then v_base || case when position('?' in v_base) > 0 then '&' else '?' end || ltrim(v_sfx, '?&')
                  when v_sfx ~ '^/' then regexp_replace(split_part(v_base, '?', 1), '/+$', '') || v_sfx
                  end;
  elsif jsonb_typeof(v.pv->'actions') = 'array' then
    v_url := v_base;
  end if;
  if v_url is null or v_url ~ '[[:space:]]' or length(v_url) > 1000 then return null; end if;  -- fixed: the capture's own address limit
  -- the capture's own form of the address: https, host in lower case, path and query as given
  v_url := 'https://' || lower(substring(v_url from '^https://([^/?#]+)')) || coalesce(substring(v_url from '^https://[^/?#]+([/?].*)$'), '/');
  if security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then return null; end if;
  return jsonb_build_object('url', v_url, 'type', v.pv->>'type', 'mapping_version', v.version)
         || case when jsonb_typeof(v.pv->'actions') = 'array' then jsonb_build_object('actions', v.pv->'actions') else '{}'::jsonb end;
end $function$;
revoke all on function security.declared_view_url_v1(uuid, text, integer) from public, anon, authenticated, service_role;
comment on function security.declared_view_url_v1(uuid, text, integer) is
  'CF-247 v7.2 close item 2: the address (and declared steps) of a course page''s declared international view, from the provider''s active, qualified or module-active mapping page_view (query, data_path without {any}, intl_url with a suffix that is not a fragment, or any view with actions), on the provider''s own host; null when none can be built.';

-- item 2: a declared-view capture of this page is due (one can be built and none was made within gap.recapture_view_retry_hours)
create or replace function security.declared_view_capture_due_v1(p_provider uuid, p_link text, p_year integer) returns boolean
language sql stable security definer set search_path to ''
as $function$
  select coalesce((select not exists (select 1 from pipeline.ondemand_crawls c
                                       where c.provider_id = p_provider and c.page_url = v.d->>'url' and c.requested_via = 'declared_view'
                                         and c.created_at > now() - make_interval(hours => security.pipeline_num_v1('gap.recapture_view_retry_hours', 168)::int))
                     from (select security.declared_view_url_v1(p_provider, p_link, p_year) d) v where v.d is not null), false)
$function$;
revoke all on function security.declared_view_capture_due_v1(uuid, text, integer) from public, anon, authenticated, service_role;
comment on function security.declared_view_capture_due_v1(uuid, text, integer) is
  'CF-247 v7.2 close item 2: true when the course page''s declared international view can be built and was not captured through it within gap.recapture_view_retry_hours.';

-- item 2: re-capture one course page through its declared view (capped per provider in 24 hours); the reads follow the stored copy
create or replace function security.declared_view_capture_v1(p_provider uuid, p_course uuid, p_link text, p_year integer, p_by text) returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare v jsonb; v_read text; v_res jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  v := security.declared_view_url_v1(p_provider, p_link, p_year);
  if v is null then return jsonb_build_object('skipped', 'no_buildable_view'); end if;
  if not security.declared_view_capture_due_v1(p_provider, p_link, p_year) then return jsonb_build_object('skipped', 'recent_capture', 'url', v->>'url'); end if;
  if (select count(*) from pipeline.ondemand_crawls c where c.provider_id = p_provider and c.requested_via = 'declared_view'
        and c.created_at > now() - interval '24 hours')  -- fixed: the cap's own window (the setting is the count a day)
     >= security.pipeline_num_v1('gap.recapture_view_daily_per_provider', 20) then
    return jsonb_build_object('skipped', 'daily_cap', 'url', v->>'url');
  end if;
  v_read := coalesce(security.toolset_setting('pipeline', 'gap.recapture_view_read') #>> '{}', 'direct_first');
  if v_read not in ('direct_first', 'firecrawl') then v_read := 'direct_first'; end if;
  begin
    v_res := security.ondemand_page_capture_v3(p_provider, v->>'url',
               format('v7.2 close item 2: %s re-capture of course %s through its declared %s view (%s)', coalesce(p_by, 'gap'), p_course, v->>'type', p_year),
               'declared_view', v_read, null, v->'actions');
  exception when others then
    return jsonb_build_object('refused', left(sqlerrm, 300), 'url', v->>'url');
  end;
  return jsonb_build_object('capture', v_res, 'url', v->>'url', 'view', v->>'type', 'mapping_version', v->'mapping_version');
end $function$;
revoke all on function security.declared_view_capture_v1(uuid, uuid, text, integer, text) from public, anon, authenticated, service_role;
comment on function security.declared_view_capture_v1(uuid, uuid, text, integer, text) is
  'CF-247 v7.2 close item 2: re-captures a course page through its declared international view (security.ondemand_page_capture_v3, via declared_view; read route gap.recapture_view_read; at most gap.recapture_view_daily_per_provider a provider in 24 hours). The stored page gets page_text_v1 and fields_v1 reads (public.svc_ondemand_crawl_page_v1).';

-- exact edits, each found once
do $edit$
declare e record; v_def text;
begin
  for e in select * from (values
    -- item 8: the mapping check refuses steps that may not be sent
    ('security.uni_adapter_mapping_check_v1(jsonb)',
     $o$    v_err := v_err || 'page_view.template is a path from / with {slug} once, and {year} or {any} as needed (letters, digits, . _ ~ -)'::text;
  end if;
$o$,
     $n$    v_err := v_err || 'page_view.template is a path from / with {slug} once, and {year} or {any} as needed (letters, digits, . _ ~ -)'::text;
  end if;
  -- v7.2 close item 8: declared Firecrawl steps of the view (click, wait, scroll); nothing is typed, pressed or submitted
  if p->'page_view' ? 'actions' and security.page_view_actions_check_v1(p->'page_view'->'actions') is not null then
    v_err := v_err || security.page_view_actions_check_v1(p->'page_view'->'actions');
  end if;
$n$),
    -- item 8: the capture sends the steps v3 set for this call
    ('security.ondemand_page_capture_v2(uuid,text,text,text,text,text)',
     $o$   || case when p_read = 'original_file' then jsonb_build_object('document_max_bytes', security.pipeline_num_v1('entry.pdf_max_bytes', 0)::int) else '{}'::jsonb end);$o$,
     $n$   || case when p_read = 'original_file' then jsonb_build_object('document_max_bytes', security.pipeline_num_v1('entry.pdf_max_bytes', 0)::int) else '{}'::jsonb end
   -- v7.2 close item 8: the declared view's Firecrawl steps, checked and set for this call only by security.ondemand_page_capture_v3
   || case when nullif(current_setting('cf.capture_actions', true), '') is not null then jsonb_build_object('actions', current_setting('cf.capture_actions', true)::jsonb) else '{}'::jsonb end);$n$),
    -- item 2: a declared-view capture gets the page text and fields reads of its stored page
    ('public.svc_ondemand_crawl_page_v1(text,text,text,text)',
     $o$    if r.page_format = 'original_file' and v_ev is not null then
$o$,
     $n$    -- v7.2 close item 2: a re-capture through the declared view gets page text and fields reads (the reporting year); a refused submission is logged
    if r.requested_via = 'declared_view' and v_ev is not null then
      begin
        perform public.svc_ondemand_submit_v1(r.provider_id, x.route, array[v_ev], null, null, security.d74_reporting_year_v1(), 'declared view re-capture ' || r.id::text, null, null)
          from unnest(array['page_text_v1', 'fields_v1']) x(route);
      exception when others then
        insert into pipeline.admin_control_events (area, action, target, detail)
        values ('ondemand_crawl', 'reads_not_queued', r.id::text, jsonb_build_object('evidence_id', v_ev, 'error', left(sqlerrm, 300), 'change_ref', 'CF-247 v7.2 close item 2'));
      end;
    end if;
    if r.page_format = 'original_file' and v_ev is not null then
$n$),
    -- item 7: the stored copy the decider reads or queues: the reader's type, the international view, then the newest
    ('security.gap_decide_v1(uuid,text,integer,jsonb)',
     $o$   order by e.captured_at desc nulls last, e.id limit 1;
  select r.reader_build, r.output, mp.v->>'mapping_version' mv into v_read$o$,
     $n$   order by security.page_copy_rank_v1(v_provider, e.id), e.captured_at desc nulls last, e.id limit 1;  -- v7.2 close item 7
  select r.reader_build, r.output, mp.v->>'mapping_version' mv into v_read$n$),
    -- item 5: the provider's country rule rows are part of the fingerprint (empty while there are none)
    ('security.gap_decide_v1(uuid,text,integer,jsonb)',
     $o$                from pipeline.reader_rules r where r.field in (f.field, coalesce(f.d74_field, f.field), 'all') and (r.provider_id is null or r.provider_id = v_provider));
$o$,
     $n$                from pipeline.reader_rules r where r.field in (f.field, coalesce(f.d74_field, f.field), 'all') and (r.provider_id is null or r.provider_id = v_provider))
             || security.reader_rules_country_fp_v1(v_provider, array[f.field, coalesce(f.d74_field, f.field), 'all']);  -- v7.2 close item 5
$n$),
    -- item 2: the declared-view re-capture before the reason's own action
    ('security.gap_decide_v1(uuid,text,integer,jsonb)',
     $o$    v_reason := 'D74: ' || v_d74.reason;
$o$,
     $n$    v_reason := 'D74: ' || v_d74.reason;
    -- v7.2 close item 2: a reason whose row names view_action recapture_declared_view re-captures the course page through the university's declared
    -- international view first, when one can be built and none was captured within gap.recapture_view_retry_hours; otherwise the row's own action
    if v_map.view_action = 'recapture_declared_view' and security.declared_view_capture_due_v1(v_provider, v_link.url, p_year) then
      v_action := 'recapture_declared_view';
    end if;
$n$),
    ('security.gap_decide_v1(uuid,text,integer,jsonb)',
     $o$       case when f.year_list or v_in_finder is not null then coalesce(p_lists->>'fingerprint', '-') else '-' end)),
$o$,
     $n$       case when f.year_list or v_in_finder is not null then coalesce(p_lists->>'fingerprint', '-') else '-' end)
       || case when v_action = 'recapture_declared_view' then '|declared_view' else '' end),  -- v7.2 close item 2: its own fingerprint, so it runs
$n$),
    -- item 2: the controller executes the re-capture
    ('security.gap_controller_tick_v1()',
     $o$    elsif d->>'action' = 'calendar_decision' and not (p.provider_id = any (v_cal_providers)) and v_l4_left > 0 then
$o$,
     $n$    elsif d->>'action' = 'recapture_declared_view' then
      -- v7.2 close item 2: re-capture through the declared international view; page text and fields reads follow the stored copy
      v_exec := security.declared_view_capture_v1(p.provider_id, p.course_id, d->>'link_url', v_year, 'gap-controller');
      if v_exec->>'skipped' = 'daily_cap' then d := jsonb_set(d, '{fingerprint}', '"capped"'); end if;  -- decided again at its next check
    elsif d->>'action' = 'calendar_decision' and not (p.provider_id = any (v_cal_providers)) and v_l4_left > 0 then
$n$)
  ) x(sig, old_text, new_text)
  loop
    v_def := pg_get_functiondef(e.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, e.old_text, ''))) / length(e.old_text) <> 1 then
      raise exception 'v7.2 close items 2 and 8: an edit point of % is not found exactly once: %', e.sig, left(e.old_text, 80);
    end if;
    execute replace(v_def, e.old_text, e.new_text);
    if position(e.new_text in pg_get_functiondef(e.sig::regprocedure)) = 0 then raise exception 'v7.2 close items 2 and 8: edit not applied to %', e.sig; end if;
  end loop;
end $edit$;

-- read back (in this transaction)
do $post$
begin
  if security.page_view_actions_check_v1('[{"type": "click", "selector": "#tab-x"}, {"type": "wait", "milliseconds": 1500}, {"type": "scroll", "direction": "down"}]'::jsonb) is not null
     or security.page_view_actions_check_v1('[{"type": "write", "text": "x"}]'::jsonb) is null
     or security.page_view_actions_check_v1('[{"type": "press", "key": "Enter"}]'::jsonb) is null
     or security.page_view_actions_check_v1('[{"type": "click", "selector": "<script>"}]'::jsonb) is null
     or security.page_view_actions_check_v1('[{"type": "wait", "milliseconds": 9999999}]'::jsonb) is null
     or security.page_view_actions_check_v1('[]'::jsonb) is null then
    raise exception 'v7.2 close item 8 read-back: the step check does not refuse or accept as written';
  end if;
  if (security.uni_adapter_mapping_check_v1('{"page_view": {"type": "click", "actions": [{"type": "write", "text": "x"}]}, "discovery": {"method": "map"}, "identity": {"rule": "title"}}'::jsonb)->>'ok')::boolean then
    raise exception 'v7.2 close item 8 read-back: the mapping check accepts a typed step';
  end if;
  if exists (select 1 from pipeline.gap_reason_actions g where g.view_action is not null) then
    raise exception 'v7.2 close item 2 read-back: a reason has a view action before configuration';
  end if;
end $post$;
