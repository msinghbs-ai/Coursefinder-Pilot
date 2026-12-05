-- CF-247 s1655 (S2-Build, 6 Dec 2026; COORD-20261206-191 fault in s1654): the site map's answer reaches the plan.
--   Fault: university run ec0eb37f (Monash, 01:37) stayed 'mapping'. Firecrawl's map succeeded (01:38:08), but the edge's answer
--   (public.svc_ondemand_site_map_store_v1) was cancelled by the statement time-out at 01:38:16 (postgres log): the plan matched every address
--   against every course by regular expression (thousands of addresses by about a thousand courses, twice), so nothing was stored, the edge
--   answered 422, and the site-map row stayed 'starting' with its credit reserved.
--   Fix:
--   (a) public.svc_ondemand_site_map_store_v1 builds the plan by equality joins: the address's path tokens against course codes (the same rule:
--       the code stands alone between non-alphanumerics) and its path segments against exact title slugs (one course only, as before).
--   (b) security.ondemand_site_map_v1 first closes a map of the university still 'starting' after site_map.stale_minutes (failed 'STALE', its
--       credit settled at one, its run failed with the code), so a lost answer never blocks a new map or a new run.
--   Re-drive: once live, a new university_run_start_v1 for Monash closes ec0eb37f's map baaa624a as stale and maps again (one credit).
-- Replaces: public.svc_ondemand_site_map_store_v1 (md5 9e1d09b3…) and security.ondemand_site_map_v1 (md5 a0a8ae03…), whole (s1654's own functions).
-- Retires: the regular-expression plan match.
-- One new setting (site_map.stale_minutes). No table, cron or edge function change. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('public.svc_ondemand_site_map_store_v1(uuid,text[],numeric,text)'::regprocedure)) not like '9e1d09b3%' then raise exception 's1655 pre-check: site map store'; end if;
  if md5(pg_get_functiondef('security.ondemand_site_map_v1(uuid,text[],text,text,uuid)'::regprocedure)) not like 'a0a8ae03%' then raise exception 's1655 pre-check: site map'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'site_map.stale_minutes', 'University run: minutes before a site map with no answer is closed', 'A site map still waiting for its answer after this many minutes is closed as failed (its credit settled), so a new map or run can start.',
   'number', to_jsonb(10), 2, 120, 'minutes', 3525, 'Job sizes', 'security.ondemand_site_map_v1 (s1655)', 'CF-247 s1655 (COORD-191)')
on conflict do nothing;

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
  -- s1655: set-based, by equality: the address's path tokens against course codes, its path segments against exact title slugs (one course only)
  with u as (select x u, lower(x) l, regexp_replace(lower(x), '^https?://[^/]+', '') path from unnest(v_on) x),
  c as (select co.id, lower(nullif(btrim(co.course_code), '')) code,
               nullif(trim(both '-' from regexp_replace(lower(coalesce(co.canonical_title, co.display_title, '')), '[^a-z0-9]+', '-', 'g')), '') slug
          from catalogue.courses co where co.provider_id = m.provider_id and co.lifecycle_status = 'active'),
  tok as (select distinct u.u, t.t from u cross join lateral regexp_split_to_table(u.path, '[^a-z0-9]+') t(t) where length(t.t) >= 4),
  seg as (select distinct u.u, s.s from u cross join lateral regexp_split_to_table(regexp_replace(u.path, '[?#].*$', ''), '/') s(s) where s.s <> ''),
  bycode as (select tok.u, (array_agg(c.id order by length(c.code) desc, c.id))[1] id from tok join c on c.code = tok.t and c.code ~ '^[a-z0-9]{4,}$' group by tok.u),
  byslug as (select seg.u, case when count(distinct c.id) = 1 then min(c.id::text)::uuid end id from seg join c on c.slug = seg.s group by seg.u),
  k as (select u.u, coalesce(bc.id, bs.id) course_id, case when bc.id is not null then 'code' when bs.id is not null then 'title_slug' end match_by,
               case when bc.id is not null or bs.id is not null then 'course'
                    when u.l ~ '(fee|tuition)' then 'fee_list'
                    when u.l ~ '(academic-calendar|key-dates|important-dates|term-dates|semester-dates|teaching-periods|calendar)' then 'calendar'
                    when u.l ~ '(english-language|english-requirements|english-proficiency|elp|ielts)' then 'english_policy' end kind
          from u left join bycode bc on bc.u = u.u left join byslug bs on bs.u = u.u),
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
  -- s1655: a map with no answer after site_map.stale_minutes is closed as failed (its credit settled, its run failed), so it never blocks a new map
  for v_recent in select m.id from pipeline.university_site_maps m where m.provider_id = p_provider and m.state = 'starting'
                    and m.started_at < now() - make_interval(mins => security.pipeline_num_v1('site_map.stale_minutes', 10)::int) loop
    perform public.svc_ondemand_site_map_store_v1(v_recent.id, null, 1, 'STALE: no answer within site_map.stale_minutes');
  end loop;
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
