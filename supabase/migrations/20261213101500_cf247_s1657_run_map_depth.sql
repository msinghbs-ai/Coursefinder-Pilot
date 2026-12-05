-- CF-247 s1657 (S2-Build, 6 Dec 2026; COORD-20261206-194): the university run maps deep enough to plan the university's course pages.
--   Found (run ec0eb37f, Monash, map 9a66d44a): 1,097 addresses mapped but 32 planned and only 7 course pages, of 582 courses. The map returned
--   fewer addresses than its limit (5,000), so the limit was not the cause: one map from the root of www.monash.edu does not reach the course
--   area (Monash's course pages sit under /study/courses/find-a-course/), and the plan took six study-abroad pages as course pages by a title slug.
--   (a) security.ondemand_site_map_v2(provider, host, include_paths, reason, via, run): the host is the provider's registered website or an
--       approved extra domain that is not a third-party host; the map starts at the host plus the first include path, so a course-area map lists
--       the course area. security.ondemand_site_map_v1 is now v2 on the website host (same arguments, same answer).
--   (b) security.university_run_start_v1 maps every host listed for the university (its website and each approved extra domain) from its root,
--       and the website again from each course-area path: the active fees or intakes mapping's discovery.include_paths when it lists them, else
--       the literal path prefix of its url_pattern (Monash: /study/). One credit each.
--   (c) public.svc_ondemand_site_map_store_v1 keeps the map's own host; a course page must also fit the active mapping's url_pattern when there is
--       one (no study-abroad page by a title slug); and an address also matches a course by the university's own code learned from the course's
--       bound page address (Monash prints m3709 in its addresses while course_code holds the CRICOS code; a token two courses share is not used).
--   (d) New security.university_run_plan_gate_v1(run): once every map of the run has answered, the run is 'planned' only when its plan holds course
--       pages for at least university_run.min_plan_coverage (0.9) of the university's linked courses (active, with a bound course page);
--       otherwise 'failed' with stop PLAN_COVERAGE_BELOW and the figures. A failed map waits for the others and is listed in the report.
-- Replaces: public.svc_ondemand_site_map_store_v1 (md5 943fc29e…), security.ondemand_site_map_v1 (md5 940b7e94…), security.university_run_start_v1
--   (md5 cfb795d1…), whole (S2-Build's own functions).
-- Retires: the single root map of a run; the plan's course match outside the mapping's course-page pattern.
-- New functions (a), (d); one setting (university_run.min_plan_coverage). No table, cron or edge function change. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('public.svc_ondemand_site_map_store_v1(uuid,text[],numeric,text)'::regprocedure)) not like '943fc29e%' then raise exception 's1657 pre-check: store'; end if;
  if md5(pg_get_functiondef('security.ondemand_site_map_v1(uuid,text[],text,text,uuid)'::regprocedure)) not like '940b7e94%' then raise exception 's1657 pre-check: map'; end if;
  if md5(pg_get_functiondef('security.university_run_start_v1(uuid,text)'::regprocedure)) not like 'cfb795d1%' then raise exception 's1657 pre-check: run start'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'university_run.min_plan_coverage', 'University run: least share of linked courses the plan must hold', 'A university run is planned only when its download plan holds course pages for at least this share of the university''s linked courses.',
   'number', to_jsonb(0.9), 0.1, 1, 'share', 3526, 'Job sizes', 'security.university_run_plan_gate_v1 (s1657)', 'CF-247 s1657 (COORD-194)')
on conflict do nothing;

create or replace function security.university_run_plan_gate_v1(p_run uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r pipeline.university_runs%rowtype; v_linked int; v_planned int; v_share numeric; v_min numeric := security.pipeline_num_v1('university_run.min_plan_coverage', 0.9); v_gate jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into r from pipeline.university_runs where id = p_run for update;
  if r.id is null then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_RUN'); end if;
  if exists (select 1 from pipeline.university_site_maps m where m.run_id = p_run and m.state = 'starting') then return jsonb_build_object('ok', true, 'waiting', true); end if;
  select count(distinct g.course_id) into v_linked from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id
   where c.provider_id = r.provider_id and c.lifecycle_status = 'active' and g.status = 'bound';
  select count(distinct g.course_id) into v_planned from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id
   where c.provider_id = r.provider_id and c.lifecycle_status = 'active' and g.status = 'bound'
     and exists (select 1 from pipeline.university_fetch_plans f where f.provider_id = r.provider_id and f.kind = 'course' and f.course_id = g.course_id);
  v_share := round(v_planned::numeric / nullif(v_linked, 0), 4);
  v_gate := jsonb_build_object('linked_courses', v_linked, 'planned_courses', v_planned, 'share', v_share, 'min', v_min, 'passed', coalesce(v_share >= v_min, false));
  if coalesce(v_share >= v_min, false) then
    update pipeline.university_runs set state = 'planned', report = (report - 'stop') || jsonb_build_object('plan_gate', v_gate) where id = p_run;
  else
    update pipeline.university_runs set state = 'failed', ended_at = now(),
           report = report || jsonb_build_object('plan_gate', v_gate, 'stop', 'PLAN_COVERAGE_BELOW: ' || v_planned || ' of ' || v_linked || ' linked courses planned') where id = p_run;
  end if;
  insert into pipeline.university_run_steps (run_id, step, n_in, n_out, detail) values (p_run, 'plan', v_linked, v_planned, jsonb_build_object('gate', v_gate));
  return jsonb_build_object('ok', true) || v_gate;
end $function$;
comment on function security.university_run_plan_gate_v1(uuid) is
  'CF-247 s1657 (COORD-194): once every map of a university run has answered, the run is planned only when its plan holds course pages for university_run.min_plan_coverage of the linked courses';
revoke all on function security.university_run_plan_gate_v1(uuid) from public, anon, authenticated;
grant execute on function security.university_run_plan_gate_v1(uuid) to service_role;

create or replace function public.svc_ondemand_site_map_store_v1(p_map uuid, p_urls text[], p_credits numeric, p_error text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m pipeline.university_site_maps%rowtype; v_site text; v_pat text; v_on text[]; v_planned int := 0; v_stored int := 0; v_counts jsonb;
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
      update pipeline.university_runs set report = report || jsonb_build_object('map_failed', coalesce(report->'map_failed', '{}'::jsonb) || jsonb_build_object(p_map::text, left(p_error, 200))) where id = m.run_id;
      perform security.university_run_plan_gate_v1(m.run_id);  -- s1657
    end if;
    return jsonb_build_object('ok', true, 'state', 'failed');
  end if;
  -- s1657: the map's own host (the website or an approved extra domain), without www or path
  v_site := lower(regexp_replace(regexp_replace(m.root_url, '^https?://(www\.)?', '', 'i'), '[/:?#].*$', ''));
  -- s1657: a course page also fits the course-page pattern of the university's active fees or intakes mapping, when it has one
  v_pat := (select nullif(x.mapping->>'url_pattern', '') from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions x on x.provider_id = s.provider_id and x.version = s.active_version
             where s.provider_id = m.provider_id and s.module in ('fees', 'intakes') and s.active_version is not null order by s.module limit 1);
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
  -- s1657: the university's own course code, learned from the course's bound page address (its last token with a digit, not a year): Monash's
  -- pages carry m3709 where course_code holds the CRICOS code; a token two courses share is not used
  own0 as (select g.course_id, lower(substring(regexp_replace(e.source_url, '[?#].*$', '') from '([A-Za-z0-9]*[0-9][A-Za-z0-9]*)/?$')) oc
             from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e on e.id = g.evidence_id join catalogue.courses co on co.id = g.course_id
            where co.provider_id = m.provider_id and co.lifecycle_status = 'active' and g.status = 'bound'),
  own as (select o.oc, min(o.course_id::text)::uuid course_id from own0 o where o.oc ~ '^[a-z0-9]{4,}$' and o.oc !~ '^(19|20)[0-9]{2}$'
           group by o.oc having count(distinct o.course_id) = 1),
  tok as (select distinct u.u, t.t from u cross join lateral regexp_split_to_table(u.path, '[^a-z0-9]+') t(t) where length(t.t) >= 4),
  seg as (select distinct u.u, s.s from u cross join lateral regexp_split_to_table(regexp_replace(u.path, '[?#].*$', ''), '/') s(s) where s.s <> ''),
  bycode as (select z.u, (array_agg(z.id order by z.l desc, z.id))[1] id
               from (select tok.u, c.id, length(c.code) l from tok join c on c.code = tok.t and c.code ~ '^[a-z0-9]{4,}$'
                     union all select tok.u, own.course_id, length(own.oc) from tok join own on own.oc = tok.t) z group by z.u),
  byslug as (select seg.u, case when count(distinct c.id) = 1 then min(c.id::text)::uuid end id from seg join c on c.slug = seg.s group by seg.u),
  k as (select u.u, case when v_pat is null or u.u ~* v_pat then coalesce(bc.id, bs.id) end course_id,
               case when v_pat is not null and u.u !~* v_pat then null when bc.id is not null then 'code' when bs.id is not null then 'title_slug' end match_by,
               case when (bc.id is not null or bs.id is not null) and (v_pat is null or u.u ~* v_pat) then 'course'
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
    update pipeline.university_runs set report = report || jsonb_build_object('plan', coalesce(report->'plan', '{}'::jsonb) || jsonb_build_object(p_map::text, jsonb_build_object('by_kind', v_counts, 'already_stored', v_stored))) where id = m.run_id;
    perform security.university_run_plan_gate_v1(m.run_id);  -- s1657: once every map of the run has answered
  end if;
  return jsonb_build_object('ok', true, 'state', 'done', 'urls', coalesce(cardinality(p_urls), 0), 'on_site', cardinality(v_on), 'planned', v_planned, 'already_stored', v_stored, 'by_kind', v_counts);
end $function$;

create or replace function security.ondemand_site_map_v2(p_provider uuid, p_host text, p_include_paths text[], p_reason text, p_via text DEFAULT 'claude_session'::text, p_run uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid := gen_random_uuid(); v_web text; v_host text := lower(regexp_replace(regexp_replace(btrim(coalesce(p_host, '')), '^https?://(www\.)?', '', 'i'), '[/:?#].*$', ''));
        v_root text; v_req jsonb; v_res jsonb; v_why text; v_recent record; v_paths text[] := coalesce(p_include_paths, '{}'::text[]);
        v_open_via text := case when p_via in ('claude_session', 'admin_screen', 'fi', 'aer', 'desc', 's1') then p_via else 'claude_session' end;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select lower(regexp_replace(regexp_replace(coalesce(p.website, ''), '^https?://', '', 'i'), '^www\.|[/:?#].*$', '', 'g')) into v_web from catalogue.providers p where p.id = p_provider;
  if coalesce(v_web, '') = '' then raise exception 'INVALID_INPUT: the provider has no registered website' using errcode = '22023'; end if;
  -- the host is the registered website (or a subdomain of it) or an approved extra domain of this provider that is not a third-party host
  if not (v_host = v_web or v_host like '%.' || v_web
          or (exists (select 1 from pipeline.provider_extra_domains x where x.provider_id = p_provider and x.state = 'approved' and (v_host = x.domain or v_host like '%.' || x.domain))
              and not security.third_party_host_v1('https://' || v_host))) then
    raise exception 'INVALID_INPUT: % is not the provider''s own site or an approved extra domain', v_host using errcode = '22023';
  end if;
  v_root := 'https://' || case when v_host = v_web then 'www.' || v_host else v_host end || coalesce(rtrim(v_paths[1], '/'), '');
  -- s1655: a map with no answer after site_map.stale_minutes is closed as failed (its credit settled), so it never blocks a new map
  for v_recent in select m.id from pipeline.university_site_maps m where m.provider_id = p_provider and m.state = 'starting'
                    and m.started_at < now() - make_interval(mins => security.pipeline_num_v1('site_map.stale_minutes', 10)::int) loop
    perform public.svc_ondemand_site_map_store_v1(v_recent.id, null, 1, 'STALE: no answer within site_map.stale_minutes');
  end loop;
  -- one map of this root within fetch.remap_days (D58: plan once); the plan it filled is reused, and joined to the run
  select m.id, m.state, m.planned into v_recent from pipeline.university_site_maps m
   where m.provider_id = p_provider and m.state in ('starting', 'done') and m.root_url = v_root and m.include_paths = v_paths
     and m.started_at > now() - make_interval(days => security.pipeline_num_v1('fetch.remap_days', 30)::int) order by m.started_at desc limit 1;
  if v_recent.id is not null then
    return jsonb_build_object('map_id', v_recent.id, 'state', v_recent.state, 'reused', true, 'planned', v_recent.planned, 'url', v_root);
  end if;
  v_req := security.on_demand_open_v1(v_open_via, btrim(p_reason), array[p_provider], jsonb_build_object('credit_cap', 1, 'site_map', v_id), null, array['firecrawl']);
  v_res := security.spend_reserve_v1('site-map:' || v_id::text, 1, 'course_site_map', p_provider, v_root, (v_req->>'id')::uuid, 'site-map:' || v_id::text);
  if not coalesce((v_res->>'reserved')::boolean, false) then v_why := 'spend ' || coalesce(v_res->>'refusal', 'refused'); perform security.on_demand_close_v1((v_req->>'id')::uuid); end if;
  insert into pipeline.university_site_maps (id, provider_id, run_id, root_url, include_paths, request_id, reservation_key, state, refused, reason, requested_via, finished_at)
  values (v_id, p_provider, p_run, v_root, v_paths, (v_req->>'id')::uuid, 'site-map:' || v_id::text,
          case when v_why is null then 'starting' else 'refused' end, v_why, btrim(p_reason), coalesce(p_via, 'claude_session'), case when v_why is not null then now() end);
  if v_why is not null then return jsonb_build_object('map_id', v_id, 'state', 'refused', 'refused', v_why); end if;
  perform pipeline.svc_pilot_submit_nonce('ondemand-crawl', jsonb_build_object('action', 'map', 'map_id', v_id, 'provider_id', p_provider, 'url', v_root,
                                                                               'site', v_host, 'include_paths', to_jsonb(v_paths), 'limit', security.pipeline_num_v1('site_map.limit', 5000)::int));
  return jsonb_build_object('map_id', v_id, 'state', 'starting', 'url', v_root, 'include_paths', to_jsonb(v_paths), 'reserved', 1, 'request_id', v_req->>'id');
end $function$;
comment on function security.ondemand_site_map_v2(uuid, text, text[], text, text, uuid) is
  'CF-247 s1657 (COORD-194): one Firecrawl map of a provider''s own host (website or approved extra domain) from its root or a course-area path; one credit, at most every fetch.remap_days';
revoke all on function security.ondemand_site_map_v2(uuid, text, text[], text, text, uuid) from public, anon, authenticated;
grant execute on function security.ondemand_site_map_v2(uuid, text, text[], text, text, uuid) to service_role;

create or replace function security.ondemand_site_map_v1(p_provider uuid, p_include_paths text[], p_reason text, p_via text DEFAULT 'claude_session'::text, p_run uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  -- s1657: v1 is v2 on the provider's registered website
  return security.ondemand_site_map_v2(p_provider, (select p.website from catalogue.providers p where p.id = p_provider), p_include_paths, p_reason, p_via, p_run);
end $function$;

create or replace function security.university_run_start_v1(p_provider uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_run uuid := gen_random_uuid(); v_mods jsonb := '{}'::jsonb; m text; v int; v_build text; v_web text; v_pat text; v_disc jsonb;
        v_paths text[] := '{}'; v_hosts text[]; h text; pth text; v_maps jsonb := '[]'::jsonb; v_m jsonb; v_gate jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select lower(regexp_replace(regexp_replace(coalesce(p.website, ''), '^https?://', '', 'i'), '^www\.|[/:?#].*$', '', 'g')) into v_web from catalogue.providers p where p.id = p_provider;
  if v_web is null then raise exception 'INVALID_INPUT: no such provider' using errcode = '22023'; end if;
  if exists (select 1 from pipeline.university_runs r where r.provider_id = p_provider and r.state in ('mapping', 'planned', 'fetching', 'reading', 'admitting')
               and r.started_at > now() - interval '1 day') then  -- fixed: a run older than a day no longer holds the university
    raise exception 'INVALID_INPUT: a run of this university is in progress' using errcode = '22023';
  end if;
  v_build := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
  foreach m in array array['link', 'fees', 'intakes', 'english', 'entry', 'description', 'scholarships'] loop
    v := null;
    select s.active_version into v from pipeline.mapping_module_state s where s.provider_id = p_provider and s.module = m;
    v_mods := v_mods || jsonb_build_object(m, coalesce(to_jsonb(v), to_jsonb('no mapping'::text)));
  end loop;
  -- s1657: the course area from the active fees or intakes mapping: discovery.include_paths, else the literal path prefix of url_pattern
  select x.mapping->>'url_pattern', x.mapping->'discovery' into v_pat, v_disc from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions x on x.provider_id = s.provider_id and x.version = s.active_version
   where s.provider_id = p_provider and s.module in ('fees', 'intakes') and s.active_version is not null order by s.module limit 1;
  if jsonb_typeof(v_disc->'include_paths') = 'array' then
    v_paths := array(select distinct p from jsonb_array_elements_text(v_disc->'include_paths') p where p ~ '^/[A-Za-z0-9/_.-]*$');
  elsif v_pat is not null then
    pth := substring(replace(v_pat, '\.', '.') from '^[^/]*(/[A-Za-z0-9_/-]*)');  -- the literal part after the host, up to the first pattern sign
    pth := substring(coalesce(pth, '') from '^(.*/)');
    if coalesce(pth, '/') <> '/' then v_paths := array[pth]; end if;
  end if;
  v_hosts := array[v_web] || array(select x.domain from pipeline.provider_extra_domains x where x.provider_id = p_provider and x.state = 'approved' order by x.domain);
  insert into pipeline.university_runs (id, provider_id, trigger, reason, build, mapping_versions, state, requested_by, report)
  values (v_run, p_provider, 'on_demand', btrim(p_reason), v_build, v_mods, 'mapping', coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user),
          jsonb_build_object('hosts', to_jsonb(v_hosts), 'course_paths', to_jsonb(v_paths)));
  -- every host from its root, and the website again from each course-area path (one credit each)
  foreach h in array v_hosts loop
    begin
      v_m := security.ondemand_site_map_v2(p_provider, h, null, 'university run ' || v_run || ': ' || btrim(p_reason), 'claude_session', v_run);
    exception when sqlstate '22023' then v_m := jsonb_build_object('state', 'refused', 'refused', sqlerrm, 'host', h); end;
    v_maps := v_maps || jsonb_build_array(v_m);
  end loop;
  foreach pth in array v_paths loop
    v_m := security.ondemand_site_map_v2(p_provider, v_web, array[pth], 'university run ' || v_run || ' course area ' || pth || ': ' || btrim(p_reason), 'claude_session', v_run);
    v_maps := v_maps || jsonb_build_array(v_m);
  end loop;
  -- a reused map belongs to its earlier run; this run records it and the gate decides when nothing is waiting
  update pipeline.university_runs set report = report || jsonb_build_object('maps', v_maps) where id = v_run;
  if not exists (select 1 from jsonb_array_elements(v_maps) x where x->>'state' = 'starting' and not coalesce((x->>'reused')::boolean, false)) then
    v_gate := security.university_run_plan_gate_v1(v_run);
  end if;
  return jsonb_build_object('run', v_run, 'modules', v_mods, 'build', v_build, 'hosts', to_jsonb(v_hosts), 'course_paths', to_jsonb(v_paths), 'maps', v_maps, 'gate', v_gate);
end $function$;
