-- CF-247 s1654 (S2-Build, 6 Dec 2026; COORD-20261205-174, -176, -178, COORD-20261206-186 (3); C73, D58, D59): the university run, part 1.
--   One university run is the platform (D59): map → plan → fetch once → read every module → admit → validate → publish → report. Part 1 builds
--   the run record, the map step, the plan and the hourly lessons job. Fetch once (s1655) and read and admit (s1656) follow.
--   (a) Tables (comment on each): pipeline.university_runs (the run: university, trigger, the mapping version of each module or 'no mapping',
--       build, state, report), pipeline.university_run_steps (one row per step and module: counts in, out, unchanged and held, held by typed reason,
--       credits), pipeline.university_site_maps (each Firecrawl map of a university's own site: its reservation, state, counts and credits) and
--       pipeline.university_fetch_plans (the university's download plan, one row per address: kind course | fee_list | calendar | english_policy,
--       the course it carries by code or exact title slug, the stored evidence when the address is already held, state).
--   (b) security.ondemand_site_map_v1(provider, include_paths, reason, via): the on-demand map entry every lane lacked (COORD-186 (3)). The root is
--       the provider's own registered site; one map no more often than fetch.remap_days unless forced by a new reason (a map within the window is
--       returned); one credit reserved (spend_reserve_v1, settled on the answer), the request opened as on-demand work; the edge ondemand-crawl
--       (action map, Firecrawl /v2/map through fcClient, use case course_site_map) answers through public.svc_ondemand_site_map_store_v1, which
--       keeps only addresses on the provider's own site (and under the include paths when given) and fills the plan (C73: a course page carries the
--       course's own code or its exact title slug; fee lists, calendars and English policy pages by their address words; addresses already stored
--       in evidence are planned 'stored', never fetched again, D58).
--   (c) security.university_run_start_v1(provider, reason): opens a run (trigger on_demand; the daily cycle uses trigger scheduled from s1656),
--       records each module's active mapping version (link, fees, intakes, english, entry, description, scholarships; a module without one is
--       'no mapping', reported, not skipped silently), writes the map step and starts the map (or reuses one within fetch.remap_days and writes the
--       plan step at once). Service role, postgres or Platform Admin.
--   (d) security.lessons_hold_tick_v1() and job lessons-hold (hourly, catalogued, G1): counts typed holds (actions *_hold and *_hold_add with a
--       reason) by area, university and reason over the last hour; any reason whose share of that university's events in the area is above
--       lessons.hold_share_trigger (and at least lessons.hold_min_count events) posts one relay a day to COORD naming the university, reason, count
--       and three examples (COORD-174 B).
-- Replaces: nothing. Retires: nothing (the crawl stays for sites the map cannot list, C73 (4)).
-- New tables (4), functions, settings fetch.remap_days, site_map.limit, lessons.hold_share_trigger, lessons.hold_min_count; new job. Nothing dropped.

create table if not exists pipeline.university_runs (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null,
  trigger text not null check (trigger in ('scheduled', 'on_demand', 'changed_pages')),
  reason text not null,
  build text,
  mapping_versions jsonb not null default '{}'::jsonb,
  state text not null default 'mapping' check (state in ('mapping', 'planned', 'fetching', 'reading', 'admitting', 'done', 'failed', 'refused')),
  report jsonb not null default '{}'::jsonb,
  requested_by text,
  started_at timestamptz not null default now(),
  ended_at timestamptz);
comment on table pipeline.university_runs is 'CF-247 s1654 (D59): one university run: map, plan, fetch once, read every module, admit, validate, publish, report; mapping version per module';
create index if not exists university_runs_provider_idx on pipeline.university_runs (provider_id, started_at desc);

create table if not exists pipeline.university_run_steps (
  id bigint generated always as identity primary key,
  run_id uuid not null references pipeline.university_runs(id),
  step text not null check (step in ('map', 'plan', 'fetch', 'read', 'admit', 'validate', 'publish')),
  module text,
  n_in int not null default 0, n_out int not null default 0, n_unchanged int not null default 0, n_held int not null default 0,
  held_by_reason jsonb not null default '{}'::jsonb,
  credits numeric not null default 0,
  detail jsonb not null default '{}'::jsonb,
  at timestamptz not null default now());
comment on table pipeline.university_run_steps is 'CF-247 s1654 (COORD-178): one row per university run step and module: counts in, out, unchanged and held, held by typed reason, credits';
create index if not exists university_run_steps_run_idx on pipeline.university_run_steps (run_id, at);

create table if not exists pipeline.university_site_maps (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null,
  run_id uuid references pipeline.university_runs(id),
  root_url text not null,
  include_paths text[] not null default '{}',
  request_id uuid,
  reservation_key text,
  state text not null check (state in ('starting', 'done', 'failed', 'refused')),
  refused text,
  urls_total int, urls_on_site int, planned int, already_stored int,
  credits numeric,
  reason text not null,
  requested_via text,
  started_at timestamptz not null default now(),
  finished_at timestamptz);
comment on table pipeline.university_site_maps is 'CF-247 s1654 (C73): each Firecrawl map of a university''s own site (one credit), its reservation, state and counts; the plan rows it filled';
create index if not exists university_site_maps_provider_idx on pipeline.university_site_maps (provider_id, started_at desc);

create table if not exists pipeline.university_fetch_plans (
  id bigint generated always as identity primary key,
  provider_id uuid not null,
  url text not null,
  kind text not null check (kind in ('course', 'fee_list', 'calendar', 'english_policy')),
  course_id uuid,
  match_by text check (match_by in ('code', 'title_slug')),
  map_id uuid references pipeline.university_site_maps(id),
  evidence_id uuid,
  last_sha256 text,
  last_fetched_at timestamptz,
  state text not null default 'planned' check (state in ('planned', 'stored', 'fetched', 'unchanged', 'failed', 'gone')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (provider_id, url));
comment on table pipeline.university_fetch_plans is 'CF-247 s1654 (D58): a university''s download plan from its site map, one row per address (course, fee list, calendar, English policy); stored addresses are never fetched again';

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'fetch.remap_days', 'University run: days between site maps', 'A university''s own site is mapped again (one Firecrawl credit) only after this many days; a map within the window is reused.',
   'number', to_jsonb(30), 1, 365, 'days', 3521, 'Job sizes', 'security.ondemand_site_map_v1, security.university_run_start_v1 (s1654)', 'CF-247 s1654 (D58)'),
  ('pipeline', 'site_map.limit', 'University run: most addresses in one site map', 'The most addresses one Firecrawl map of a university''s site returns.',
   'number', to_jsonb(5000), 100, 30000, 'addresses', 3522, 'Job sizes', 'edge ondemand-crawl action map (s1654)', 'CF-247 s1654 (C73)'),
  ('pipeline', 'lessons.hold_share_trigger', 'Lessons: share of one hold reason that alerts', 'A typed hold reason above this share of one university''s events in an area in the last hour posts a lesson relay to COORD.',
   'number', to_jsonb(0.05), 0.01, 1, 'share', 3523, 'Job sizes', 'security.lessons_hold_tick_v1, job lessons-hold (s1654)', 'CF-247 s1654 (COORD-174 B)'),
  ('pipeline', 'lessons.hold_min_count', 'Lessons: fewest holds of one reason that alert', 'A reason alerts only when it has at least this many holds at the university in the hour.',
   'number', to_jsonb(5), 1, 1000, 'holds', 3524, 'Job sizes', 'security.lessons_hold_tick_v1, job lessons-hold (s1654)', 'CF-247 s1654 (COORD-174 B)')
on conflict do nothing;

create or replace function security.ondemand_site_map_v1(p_provider uuid, p_include_paths text[], p_reason text, p_via text DEFAULT 'claude_session'::text, p_run uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid := gen_random_uuid(); v_site text; v_req jsonb; v_res jsonb; v_why text; v_recent record; v_paths text[] := coalesce(p_include_paths, '{}'::text[]);
        v_open_via text := case when p_via in ('claude_session', 'admin_screen', 'fi', 'aer', 'desc', 's1') then p_via else 'claude_session' end;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select lower(regexp_replace(regexp_replace(coalesce(p.website, ''), '^https?://', '', 'i'), '^www\.|[/:?#].*$', '', 'g')) into v_site
    from catalogue.providers p where p.id = p_provider;
  if coalesce(v_site, '') = '' then raise exception 'INVALID_INPUT: the provider has no registered website' using errcode = '22023'; end if;
  -- one map per university within fetch.remap_days (D58: plan once); the plan it filled is reused
  select m.id, m.state, m.finished_at, m.planned into v_recent from pipeline.university_site_maps m
   where m.provider_id = p_provider and m.state in ('starting', 'done') and m.include_paths = v_paths
     and m.started_at > now() - make_interval(days => security.pipeline_num_v1('fetch.remap_days', 30)::int) order by m.started_at desc limit 1;
  if v_recent.id is not null then
    return jsonb_build_object('map_id', v_recent.id, 'state', v_recent.state, 'reused', true, 'planned', v_recent.planned);
  end if;
  v_req := security.on_demand_open_v1(v_open_via, btrim(p_reason), array[p_provider], jsonb_build_object('credit_cap', 1, 'site_map', v_id), null, array['firecrawl']);
  v_res := security.spend_reserve_v1('site-map:' || v_id::text, 1, 'course_site_map', p_provider, 'https://www.' || v_site, (v_req->>'id')::uuid, 'site-map:' || v_id::text);
  if not coalesce((v_res->>'reserved')::boolean, false) then v_why := 'spend ' || coalesce(v_res->>'refusal', 'refused'); perform security.on_demand_close_v1((v_req->>'id')::uuid); end if;
  insert into pipeline.university_site_maps (id, provider_id, run_id, root_url, include_paths, request_id, reservation_key, state, refused, reason, requested_via, finished_at)
  values (v_id, p_provider, p_run, 'https://www.' || v_site, v_paths, (v_req->>'id')::uuid, 'site-map:' || v_id::text,
          case when v_why is null then 'starting' else 'refused' end, v_why, btrim(p_reason), coalesce(p_via, 'claude_session'), case when v_why is not null then now() end);
  if v_why is not null then return jsonb_build_object('map_id', v_id, 'state', 'refused', 'refused', v_why); end if;
  perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', 'map', 'map_id', v_id, 'provider_id', p_provider, 'url', 'https://www.' || v_site,
                                                                               'site', v_site, 'include_paths', to_jsonb(v_paths), 'limit', security.pipeline_num_v1('site_map.limit', 5000)::int));
  return jsonb_build_object('map_id', v_id, 'state', 'starting', 'url', 'https://www.' || v_site, 'include_paths', to_jsonb(v_paths), 'reserved', 1, 'request_id', v_req->>'id');
end $function$;
comment on function security.ondemand_site_map_v1(uuid, text[], text, text, uuid) is
  'CF-247 s1654 (C73, COORD-186 (3)): one Firecrawl map of a university''s own site (one credit, at most every fetch.remap_days); the edge fills its download plan';
revoke all on function security.ondemand_site_map_v1(uuid, text[], text, text, uuid) from public, anon, authenticated;
grant execute on function security.ondemand_site_map_v1(uuid, text[], text, text, uuid) to service_role;

create or replace function public.svc_ondemand_site_map_store_v1(p_map uuid, p_urls text[], p_credits numeric, p_error text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m pipeline.university_site_maps%rowtype; v_site text; v_on text[]; v_planned int := 0; v_stored int := 0; v_counts jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into m from pipeline.university_site_maps x where x.id = p_map and x.state = 'starting' for update;
  if m.id is null then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_MAP'); end if;
  perform security.spend_settle_v1(m.reservation_key, coalesce(p_credits, case when p_error is null then 1 else 0 end), case when p_error is null then 'site map done' else 'site map failed: ' || left(p_error, 120) end);
  perform security.on_demand_close_v1(m.request_id);
  if p_error is not null then
    update pipeline.university_site_maps set state = 'failed', refused = left(p_error, 300), credits = coalesce(p_credits, 0), finished_at = now() where id = p_map;
    if m.run_id is not null then
      insert into pipeline.university_run_steps (run_id, step, detail) values (m.run_id, 'map', jsonb_build_object('map_id', p_map, 'error', left(p_error, 300)));
      update pipeline.university_runs set state = 'failed', ended_at = now(), report = report || jsonb_build_object('stop', 'MAP_FAILED: ' || left(p_error, 200)) where id = m.run_id;
    end if;
    return jsonb_build_object('ok', true, 'state', 'failed');
  end if;
  v_site := regexp_replace(m.root_url, '^https://www\.', '');
  -- only the university's own site (or its subdomains), under the include paths when given, without fragments
  v_on := array(select distinct regexp_replace(u, '#.*$', '') from unnest(coalesce(p_urls, '{}'::text[])) u
                 where lower(regexp_replace(regexp_replace(u, '^https?://', '', 'i'), '[/:?#].*$', '')) ~ ('(^|\.)' || replace(v_site, '.', '\.') || '$')
                   and (cardinality(m.include_paths) = 0 or exists (select 1 from unnest(m.include_paths) ip where coalesce(substring(u from '^https?://[^/]+(/[^?#]*)'), '/') like ip || '%')));
  -- the plan (C73): a course page carries the course's own code or its exact title slug; fee lists, calendars and English policy pages by their words
  with u as (select x u, lower(x) l from unnest(v_on) x),
  c as (select co.id, lower(nullif(btrim(co.course_code), '')) code,
               nullif(trim(both '-' from regexp_replace(lower(coalesce(co.canonical_title, co.display_title, '')), '[^a-z0-9]+', '-', 'g')), '') slug
          from catalogue.courses co where co.provider_id = m.provider_id and co.lifecycle_status = 'active'),
  hit as (select u.u, u.l,
                 (select c.id from c where c.code ~ '^[a-z0-9]{4,}$' and u.l ~ ('[^a-z0-9]' || c.code || '([^a-z0-9]|$)') order by length(c.code) desc limit 1) by_code,
                 (select case when count(*) = 1 then min(c.id::text)::uuid end from c where c.slug is not null and u.l ~ ('/' || c.slug || '(/|$|\?)')) by_slug
            from u),
  k as (select h.u, coalesce(h.by_code, h.by_slug) course_id, case when h.by_code is not null then 'code' when h.by_slug is not null then 'title_slug' end match_by,
               case when h.by_code is not null or h.by_slug is not null then 'course'
                    when h.l ~ '(fee|tuition)' then 'fee_list'
                    when h.l ~ '(academic-calendar|key-dates|important-dates|term-dates|semester-dates|teaching-periods|calendar)' then 'calendar'
                    when h.l ~ '(english-language|english-requirements|english-proficiency|elp|ielts)' then 'english_policy' end kind
          from hit h),
  ins as (insert into pipeline.university_fetch_plans (provider_id, url, kind, course_id, match_by, map_id, evidence_id, state)
          select m.provider_id, k.u, k.kind, k.course_id, k.match_by, p_map, e.id, case when e.id is null then 'planned' else 'stored' end
            from k left join lateral (select ea.id from pipeline.evidence_artifacts ea where lower(ea.source_url) = lower(k.u) and ea.storage_path is not null
                                       order by ea.captured_at desc nulls last limit 1) e on true
           where k.kind is not null
          on conflict (provider_id, url) do update set map_id = excluded.map_id, course_id = coalesce(excluded.course_id, pipeline.university_fetch_plans.course_id),
                                                    match_by = coalesce(excluded.match_by, pipeline.university_fetch_plans.match_by), updated_at = now()
          returning kind, state)
  select coalesce(jsonb_object_agg(z.kind, z.n), '{}'::jsonb), coalesce(sum(z.n) filter (where true), 0)::int, coalesce(sum(z.s), 0)::int into v_counts, v_planned, v_stored
    from (select kind, count(*) n, count(*) filter (where state = 'stored') s from ins group by kind) z;
  update pipeline.university_site_maps set state = 'done', urls_total = coalesce(cardinality(p_urls), 0), urls_on_site = cardinality(v_on), planned = v_planned,
         already_stored = v_stored, credits = coalesce(p_credits, 1), finished_at = now() where id = p_map;
  if m.run_id is not null then
    insert into pipeline.university_run_steps (run_id, step, n_in, n_out, credits, detail)
    values (m.run_id, 'map', coalesce(cardinality(p_urls), 0), cardinality(v_on), coalesce(p_credits, 1), jsonb_build_object('map_id', p_map, 'method', 'map_filter_scrape')),
           (m.run_id, 'plan', cardinality(v_on), v_planned, 0, jsonb_build_object('map_id', p_map, 'by_kind', v_counts, 'already_stored', v_stored, 'method', 'plan_fetch_extract'));
    update pipeline.university_runs set state = 'planned', report = report || jsonb_build_object('plan', jsonb_build_object('map_id', p_map, 'by_kind', v_counts, 'already_stored', v_stored)) where id = m.run_id;
  end if;
  return jsonb_build_object('ok', true, 'state', 'done', 'urls', coalesce(cardinality(p_urls), 0), 'on_site', cardinality(v_on), 'planned', v_planned, 'already_stored', v_stored, 'by_kind', v_counts);
end $function$;
comment on function public.svc_ondemand_site_map_store_v1(uuid, text[], numeric, text) is
  'CF-247 s1654: the edge ondemand-crawl answers a site map: settles its credit and fills the university''s download plan (C73, D58)';
revoke all on function public.svc_ondemand_site_map_store_v1(uuid, text[], numeric, text) from public, anon, authenticated;
grant execute on function public.svc_ondemand_site_map_store_v1(uuid, text[], numeric, text) to service_role;

create or replace function security.university_run_start_v1(p_provider uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_run uuid := gen_random_uuid(); v_mods jsonb := '{}'::jsonb; m text; v int; v_map jsonb; v_build text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if not exists (select 1 from catalogue.providers p where p.id = p_provider) then raise exception 'INVALID_INPUT: no such provider' using errcode = '22023'; end if;
  if exists (select 1 from pipeline.university_runs r where r.provider_id = p_provider and r.state in ('mapping', 'planned', 'fetching', 'reading', 'admitting')
               and r.started_at > now() - interval '1 day') then  -- fixed: a run older than a day no longer holds the university
    raise exception 'INVALID_INPUT: a run of this university is in progress' using errcode = '22023';
  end if;
  v_build := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
  -- each module's active mapping version, or 'no mapping' (reported, never skipped silently; D59 (2))
  foreach m in array array['link', 'fees', 'intakes', 'english', 'entry', 'description', 'scholarships'] loop
    v := null;
    select s.active_version into v from pipeline.mapping_module_state s where s.provider_id = p_provider and s.module = m;
    v_mods := v_mods || jsonb_build_object(m, coalesce(to_jsonb(v), to_jsonb('no mapping'::text)));
  end loop;
  insert into pipeline.university_runs (id, provider_id, trigger, reason, build, mapping_versions, state, requested_by)
  values (v_run, p_provider, 'on_demand', btrim(p_reason), v_build, v_mods, 'mapping', coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user));
  v_map := security.ondemand_site_map_v1(p_provider, null, 'university run ' || v_run || ': ' || btrim(p_reason), 'claude_session', v_run);
  if v_map->>'state' = 'refused' then
    update pipeline.university_runs set state = 'refused', ended_at = now(), report = jsonb_build_object('stop', 'MAP_REFUSED: ' || (v_map->>'refused')) where id = v_run;
  elsif coalesce((v_map->>'reused')::boolean, false) then
    insert into pipeline.university_run_steps (run_id, step, n_out, detail)
    values (v_run, 'plan', (select count(*) from pipeline.university_fetch_plans f where f.provider_id = p_provider),
            jsonb_build_object('map_id', v_map->>'map_id', 'reused', true, 'by_kind', (select jsonb_object_agg(z.kind, z.n) from (select f.kind, count(*) n from pipeline.university_fetch_plans f where f.provider_id = p_provider group by 1) z)));
    update pipeline.university_runs set state = 'planned' where id = v_run;
  end if;
  return jsonb_build_object('run', v_run, 'modules', v_mods, 'build', v_build, 'map', v_map);
end $function$;
comment on function security.university_run_start_v1(uuid, text) is
  'CF-247 s1654 (D59, COORD-178 (3)): opens a university run on demand: records each module''s mapping version (or no mapping) and maps the site into the plan';
revoke all on function security.university_run_start_v1(uuid, text) from public, anon, authenticated;
grant execute on function security.university_run_start_v1(uuid, text) to service_role;

create or replace function security.lessons_hold_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r record; v_posted int := 0; v_share numeric := security.pipeline_num_v1('lessons.hold_share_trigger', 0.05);
        v_min int := security.pipeline_num_v1('lessons.hold_min_count', 5)::int; v_day text := to_char(now() at time zone 'Australia/Sydney', 'YYYYMMDD');
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  for r in
    with e as (select x.id, x.area, x.action, x.detail,
                      coalesce(nullif(x.detail->>'provider_id', ''), nullif(x.detail->'entity'->>'provider_id', ''),
                               (select c.provider_id::text from catalogue.courses c where c.id::text = coalesce(x.detail->>'course_id', x.detail->'entity'->>'course_id') limit 1)) prov
                 from pipeline.admin_control_events x where x.created_at > now() - interval '1 hour'),  -- fixed: the hourly window of an hourly job
         h as (select e.area, e.prov, e.detail->>'reason' reason, count(*) n, (array_agg(coalesce(e.detail->>'code', e.detail->'entity'->>'course_id', e.id::text)))[1:3] ex
                 from e where e.prov is not null and (e.action ~ '_hold$' or e.action ~ '_hold_add$') and coalesce(e.detail->>'reason', '') <> '' group by 1, 2, 3),
         t as (select e.area, e.prov, count(*) n from e where e.prov is not null group by 1, 2)
    select h.*, t.n total, round(h.n::numeric / greatest(t.n, 1), 3) share from h join t using (area, prov)
     where h.n >= v_min and h.n::numeric / greatest(t.n, 1) > v_share
  loop
    if not exists (select 1 from pipeline.chat_relays y where y.msg_id = 'LESSON-' || v_day || '-' || left(r.prov, 8) || '-' || left(md5(r.area || r.reason), 6)) then
      perform security.relay_post_v1('LESSONS', 'COORD', 'LESSON-' || v_day || '-' || left(r.prov, 8) || '-' || left(md5(r.area || r.reason), 6), null, 'hold reason above share',
        '=== RELAY ===' || chr(10) || 'FROM: LESSONS (job lessons-hold)  TO: COORD  AT: ' || to_char(now() at time zone 'Australia/Sydney', 'YYYY-MM-DD HH24:MI') || ' AEDT (database clock)' || chr(10) ||
        'TYPE: a typed hold reason passed lessons.hold_share_trigger at one university in the last hour (COORD-174 B, D59 (4))' || chr(10) ||
        'AREA: ' || r.area || chr(10) || 'UNIVERSITY: ' || r.prov || ' (' || coalesce((select p.display_name from catalogue.providers p where p.id::text = r.prov), '?') || ')' || chr(10) ||
        'REASON: ' || r.reason || chr(10) || 'COUNT: ' || r.n || ' of ' || r.total || ' events (share ' || r.share || ')' || chr(10) ||
        'EXAMPLES: ' || array_to_string(r.ex, ', ') || chr(10) || 'NEXT: the owning lane''s next mapping item for this reason (D59 (4)).' || chr(10) || '=== END RELAY ===');
      v_posted := v_posted + 1;
    end if;
  end loop;
  return jsonb_build_object('ok', true, 'posted', v_posted);
end $function$;
comment on function security.lessons_hold_tick_v1() is
  'CF-247 s1654 (COORD-174 B): job lessons-hold: a typed hold reason above lessons.hold_share_trigger at one university in the last hour posts one relay a day to COORD';
revoke all on function security.lessons_hold_tick_v1() from public, anon, authenticated;
grant execute on function security.lessons_hold_tick_v1() to service_role;

insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('lessons-hold', 'Platform upkeep', 18, 'Lessons: hold reasons', 'Hourly: counts typed holds by area, university and reason over the last hour; a reason above lessons.hold_share_trigger (and at least lessons.hold_min_count holds) posts one relay a day to COORD naming the university, reason, count and three examples.', 6, true, null)
on conflict (jobname) do nothing;
select cron.schedule('lessons-hold', '41 * * * *', $cmd$select security.lessons_hold_tick_v1();$cmd$);
