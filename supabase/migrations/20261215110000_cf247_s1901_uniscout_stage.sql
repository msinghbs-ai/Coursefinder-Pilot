-- CF-247 s1901 "Build UniScout into the platform" part 2: the UniScout stage, first in every university workflow.
-- APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 18:40 AEDT in the COORD-S1 chat (RULE 0.1), answering "which changes do
-- you approve?": "Build UniScout into the platform" (a UniScout stage first in every university workflow, plus runs that read fresh pages
-- themselves, lapse E25). Lane S1-Build-Admission. Generic engine work: no university, course, address, pattern, amount, date or period wording;
-- every path, pattern and limit is a setting (G2) and every view, marker and section a mapping block.
--
-- UniScout (COORD-S1 doc "UniScout and rapid on-demand admission", Platform Admin term 18:19): step 0 learns how one university's site works and
-- writes it down as its University Profile before UniFinder captures anything. Today a lane does it by hand and writes the result into the mapping;
-- this makes it a stage, so a whole-university run never starts on an unproven view (the Newcastle run of 11 Dec captured 182 domestic-view pages).
--
-- 1. pipeline.university_profiles: one versioned profile per university (state mapping, sampling, probing, passed or failed), with the run, the
--    mapping version it proved and the profile itself: course_pages, international_view, value_wording, shared_pages, exceptions, probe.
-- 2. security.uniscout_stage_v1 (engine kind 'uniscout', step plan; deterministic, no AI and no Firecrawl JSON extraction), one step per tick:
--    a. mapping: one site map per path in uniscout.map_paths (security.ondemand_site_map_v2, on the university's registered website); course pages
--       are the university's active official course links found in the maps; shared pages are map addresses matching uniscout.shared_page_patterns;
--    b. sampling: uniscout.sample_pages linked course pages spread across study levels;
--    c. probing: uniscout.probe_pages of them captured fresh through the declared view (security.declared_view_url_v1 and
--       security.ondemand_page_capture_v3, as the fetch stage does), read with page_text_v1, and checked for the view's marker and every expected
--       section (the mapping's page_view.sections, else uniscout.expected_sections);
--    d. the profile is passed or failed; a passed profile drafts the mapping blocks it found (sources and discovery.include_paths, plus a uniscout
--       block naming the profile) through security.uni_adapter_mapping_save_v1 as a draft (qualification and activation stay separate steps).
--    A passed profile of the same declared mapping within uniscout.profile_max_age_days is reused as it is.
-- 3. The gate, security.uniscout_gate_v1: when uniscout.required = 1, a whole-university fetch does not start until the university's latest profile
--    passed (a university with an active qualified mapping is held only when uniscout.required_with_active_mapping = 1). The UniScout stage holds a
--    failed probe; the fetch stage holds a run whose template has a UniScout stage and whose fetch has not started (a fetch already under way
--    carries on).
-- 4. Template university.standard version 3: UniScout first, then the version 2 stages in their order. Runs attach to the highest active version.
-- G1: no job (the workflow dispatch runs the stage; the engine kind is catalogued in pipeline.workflow_engine_kinds). G2: uniscout.* settings.
-- G3: no consumer object. No AI model. Nothing dropped or deleted.
-- Guard: the live stage body is md5-checked first (prosrc 6e936fe31a1928176467987b731db898, the body after CF-247 s1900) and its edit is found once.
-- Replaces: security.workflow_stage_v1 (fetch stage: the UniScout gate); in place
-- Retires: template university.standard version 2 for new runs (runs already attached keep their version); the hand-made UniScout probe of the
--   lane prompts, once this is live
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

-- G2
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'uniscout.map_paths', 'UniScout: site map paths', 'One site map of the university''s registered website per path (one plain path each, no wildcards).',
  'list', '["/study", "/courses", "/international"]'::jsonb, null, null, 'paths', 'UniScout', 'security.uniscout_stage_v1', 3900, 'CF-247 s1901 (Platform Admin approval 11 Dec 2026 18:40)'),
 ('pipeline', 'uniscout.sample_pages', 'UniScout: course pages sampled', 'Linked course pages sampled across study levels for the profile.',
  'number', to_jsonb(8), 1, 50, 'pages', 'UniScout', 'security.uniscout_stage_v1', 3901, 'CF-247 s1901 (Platform Admin approval 11 Dec 2026 18:40)'),
 ('pipeline', 'uniscout.probe_pages', 'UniScout: fresh captures in the probe', 'Sampled pages captured fresh through the declared view; every one must show the marker and each expected section.',
  'number', to_jsonb(3), 1, 20, 'pages', 'UniScout', 'security.uniscout_stage_v1', 3902, 'CF-247 s1901 (Platform Admin approval 11 Dec 2026 18:40)'),
 ('pipeline', 'uniscout.required', 'UniScout: probe required before a whole-university fetch', '1: a run with a UniScout stage does not start its fetch until the university''s latest profile passed. 0: the gate is off.',
  'number', to_jsonb(1), 0, 1, 'switch', 'UniScout', 'security.uniscout_gate_v1', 3903, 'CF-247 s1901 (Platform Admin approval 11 Dec 2026 18:40)'),
 ('pipeline', 'uniscout.required_with_active_mapping', 'UniScout: gate also universities with an active qualified mapping', '0: a university with an active qualified mapping is not held by the gate. 1: it is.',
  'number', to_jsonb(0), 0, 1, 'switch', 'UniScout', 'security.uniscout_gate_v1', 3904, 'CF-247 s1901 (Platform Admin approval 11 Dec 2026 18:40)'),
 ('pipeline', 'uniscout.profile_max_age_days', 'UniScout: profile lifetime', 'A passed profile of the same declared mapping is reused for this many days.',
  'number', to_jsonb(30), 1, 365, 'days', 'UniScout', 'security.uniscout_stage_v1, security.uniscout_gate_v1', 3905, 'CF-247 s1901 (Platform Admin approval 11 Dec 2026 18:40)'),
 ('pipeline', 'uniscout.shared_page_patterns', 'UniScout: shared page kinds', 'kind=pattern: a site-map address matching the pattern (case ignored) is a shared page of that kind.',
  'list', '["english=english", "entry=entry-requirements|admission-requirements", "credit=credit", "scholarships=scholarship", "calendar=calendar|key-dates|important-dates", "fees=fees"]'::jsonb,
  null, null, 'patterns', 'UniScout', 'security.uniscout_stage_v1', 3906, 'CF-247 s1901 (Platform Admin approval 11 Dec 2026 18:40)'),
 ('pipeline', 'uniscout.expected_sections', 'UniScout: sections each probe page prints', 'name=pattern: every probe page''s text must match each pattern (case ignored), unless the mapping''s page_view.sections names its own.',
  'list', '["fees=fee", "intakes=intake|start date|commencement", "english=IELTS|English language"]'::jsonb,
  null, null, 'patterns', 'UniScout', 'security.uniscout_stage_v1', 3907, 'CF-247 s1901 (Platform Admin approval 11 Dec 2026 18:40)'),
 ('pipeline', 'uniscout.max_shared_urls', 'UniScout: shared page addresses kept per kind', 'At most this many addresses of each shared page kind are kept in the profile.',
  'number', to_jsonb(10), 1, 100, 'urls', 'UniScout', 'security.uniscout_stage_v1', 3908, 'CF-247 s1901 (Platform Admin approval 11 Dec 2026 18:40)')
on conflict (toolset_key, key) do nothing;

-- 1. the profile
create table if not exists pipeline.university_profiles (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references catalogue.providers(id),
  version integer not null,
  state text not null default 'mapping' check (state in ('mapping', 'sampling', 'probing', 'passed', 'failed')),
  run_id uuid,
  mapping_version integer,
  profile jsonb not null default '{}'::jsonb check (jsonb_typeof(profile) = 'object'),
  reason text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  finished_at timestamptz,
  unique (provider_id, version)
);
comment on table pipeline.university_profiles is 'CF-247 s1901 UniScout: one versioned University Profile per university (course_pages, international_view, value_wording, shared_pages, exceptions, probe), made by the uniscout workflow stage; a whole-university fetch waits for a passed probe (security.uniscout_gate_v1).';
alter table pipeline.university_profiles enable row level security;
revoke all on table pipeline.university_profiles from anon, authenticated;

-- 3. the gate
create or replace function security.uniscout_gate_v1(p_provider uuid)
returns text language sql stable security definer set search_path = '' as $fn$
  select case
    when security.pipeline_num_v1('uniscout.required', 1) < 1 then null
    when exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p_provider and s.active_version is not null)
         and security.pipeline_num_v1('uniscout.required_with_active_mapping', 0) < 1 then null
    when (select u.state = 'passed' and u.finished_at >= now() - make_interval(days => security.pipeline_num_v1('uniscout.profile_max_age_days', 30)::int)
            from pipeline.university_profiles u where u.provider_id = p_provider order by u.version desc limit 1) then null
    else 'UNISCOUT_PROBE_NOT_PASSED' end
$fn$;
comment on function security.uniscout_gate_v1(uuid) is 'CF-247 s1901: null when the university may start a whole-university fetch; else UNISCOUT_PROBE_NOT_PASSED (settings uniscout.required, uniscout.required_with_active_mapping, uniscout.profile_max_age_days).';
revoke all on function security.uniscout_gate_v1(uuid) from public;

-- 2. the stage
create or replace function security.uniscout_stage_v1(p_run uuid, p_kind text, p_config jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  r pipeline.university_runs%rowtype; p pipeline.university_profiles%rowtype;
  v_year int := security.d74_reporting_year_v1();
  v_age int := greatest(1, security.pipeline_num_v1('uniscout.profile_max_age_days', 30)::int);
  v_mver int; v_mapping jsonb; v_host text; x text; v_m jsonb; v_maps jsonb := '[]'::jsonb; v_urls text[]; v_found jsonb; v_shared jsonb := '{}'::jsonb;
  v_kind text; v_rx text; v_sample jsonb; v_pages jsonb := '[]'::jsonb; s jsonb; v_view jsonb; v_res jsonb; a jsonb; v_ids uuid[];
  v_marker text; v_sections jsonb; v_results jsonb := '[]'::jsonb; v_exc jsonb := '[]'::jsonb; v_text text; v_missing jsonb; v_ok boolean; v_all boolean;
  v_n int; v_new jsonb; v_draft jsonb; v_gate text; v_reason text := 'workflow run ' || p_run || ' UniScout (CF-247 s1901)';
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if p_kind <> 'uniscout' then return jsonb_build_object('status', 'held', 'reason', 'Wrong UniScout scope'); end if;
  select * into r from pipeline.university_runs where id = p_run;
  if r.id is null then return jsonb_build_object('status', 'held', 'reason', 'UNKNOWN_RUN'); end if;
  perform pg_advisory_xact_lock(hashtextextended('uniscout:' || r.provider_id, 0));
  -- the declared mapping, as security.declared_view_url_v1 chooses it
  select x2.version, x2.mapping into v_mver, v_mapping from pipeline.uni_adapter_mapping_versions x2
   where x2.provider_id = r.provider_id
     and (x2.state in ('active', 'qualified') or exists (select 1 from pipeline.mapping_module_state ms where ms.provider_id = x2.provider_id and ms.active_version = x2.version))
   order by (x2.state = 'active') desc, x2.version desc limit 1;
  select * into p from pipeline.university_profiles u where u.provider_id = r.provider_id order by u.version desc limit 1;
  -- a passed profile of the same declared mapping, within its lifetime, is used as it is
  if p.state = 'passed' and p.mapping_version is not distinct from v_mver and p.finished_at >= now() - make_interval(days => v_age) then
    return jsonb_build_object('status', 'done', 'n_unchanged', 1, 'detail', jsonb_build_object('profile', p.id, 'version', p.version, 'reused', true));
  end if;
  if p.id is null or p.run_id is distinct from p_run then
    insert into pipeline.university_profiles(provider_id, version, state, run_id, mapping_version, reason)
    values (r.provider_id, coalesce(p.version, 0) + 1, 'mapping', p_run, v_mver, v_reason) returning * into p;
  end if;

  if p.state = 'mapping' then
    if not (p.profile ? 'maps') then
      select lower(regexp_replace(regexp_replace(coalesce(pr.website, ''), '^https?://(www\.)?', '', 'i'), '[/:?#].*$', '')) into v_host from catalogue.providers pr where pr.id = r.provider_id;
      if coalesce(v_host, '') = '' then
        v_exc := jsonb_build_array(jsonb_build_object('reason', 'NO_REGISTERED_WEBSITE'));
        update pipeline.university_profiles set state = 'failed', profile = profile || jsonb_build_object('exceptions', v_exc), updated_at = now(), finished_at = now() where id = p.id;
        p.state := 'failed';
      else
        for x in select jsonb_array_elements_text(case when jsonb_typeof(security.toolset_setting('pipeline', 'uniscout.map_paths')) = 'array'
                                                       then security.toolset_setting('pipeline', 'uniscout.map_paths') else '[]'::jsonb end) loop
          begin
            v_m := security.ondemand_site_map_v2(r.provider_id, v_host, array[x], v_reason || ': site map ' || x, 'claude_session', p_run);
          exception when others then
            v_m := jsonb_build_object('state', 'refused', 'refused', left(sqlerrm, 200));
          end;
          v_maps := v_maps || jsonb_build_array(jsonb_build_object('path', x) || v_m);
        end loop;
        update pipeline.university_profiles set profile = profile || jsonb_build_object('maps', v_maps), updated_at = now() where id = p.id;
        return jsonb_build_object('status', 'wait', 'reason', 'UniScout: site maps running', 'detail', jsonb_build_object('profile', p.id, 'maps', v_maps));
      end if;
    elsif exists (select 1 from jsonb_array_elements(p.profile->'maps') m join pipeline.university_site_maps sm on sm.id = (m->>'map_id')::uuid
                   where m->>'map_id' is not null and sm.state in ('starting', 'running')) then
      return jsonb_build_object('status', 'wait', 'reason', 'UniScout: site maps running', 'detail', jsonb_build_object('profile', p.id));
    else
      v_urls := array(select distinct u from jsonb_array_elements(p.profile->'maps') m
                        join pipeline.site_map_returns sr on sr.map_id = (m->>'map_id')::uuid cross join unnest(sr.urls) u
                       where m->>'map_id' is not null);
      -- course pages: the university's active official course links found in the maps (address without query or trailing slash, case ignored)
      select jsonb_build_object('map_urls', coalesce(cardinality(v_urls), 0), 'linked_courses', count(distinct l.course_id),
               'links_found_in_maps', count(distinct l.course_id) filter (where lower(rtrim(split_part(l.url, '?', 1), '/')) = any (
                  array(select lower(rtrim(split_part(u, '?', 1), '/')) from unnest(v_urls) u))),
               'include_paths', coalesce((select jsonb_agg(distinct m->>'path') from jsonb_array_elements(p.profile->'maps') m
                                            join pipeline.site_map_returns sr on sr.map_id = (m->>'map_id')::uuid
                                           where m->>'map_id' is not null and exists (
                                             select 1 from unnest(sr.urls) u join catalogue.course_links l2 on lower(rtrim(split_part(l2.url, '?', 1), '/')) = lower(rtrim(split_part(u, '?', 1), '/'))
                                               join catalogue.courses c2 on c2.id = l2.course_id and c2.provider_id = r.provider_id and c2.lifecycle_status = 'active'
                                              where l2.status = 'active' and l2.link_type in ('official_course', 'official'))), '[]'::jsonb))
        into v_found
        from catalogue.course_links l join catalogue.courses c on c.id = l.course_id and c.provider_id = r.provider_id and c.lifecycle_status = 'active'
       where l.status = 'active' and l.link_type in ('official_course', 'official');
      -- shared pages: map addresses matching uniscout.shared_page_patterns (kind=pattern)
      for x in select jsonb_array_elements_text(case when jsonb_typeof(security.toolset_setting('pipeline', 'uniscout.shared_page_patterns')) = 'array'
                                                     then security.toolset_setting('pipeline', 'uniscout.shared_page_patterns') else '[]'::jsonb end) loop
        v_kind := split_part(x, '=', 1); v_rx := substr(x, length(v_kind) + 2);
        continue when coalesce(btrim(v_kind), '') = '' or coalesce(v_rx, '') = '' or not security.regex_ok_v1(v_rx);
        v_shared := v_shared || jsonb_build_object(v_kind, coalesce((select jsonb_agg(u order by u) from (select u from unnest(v_urls) u where u ~* v_rx order by length(u), u
                                                      limit greatest(1, security.pipeline_num_v1('uniscout.max_shared_urls', 10)::int)) z), '[]'::jsonb));
      end loop;
      update pipeline.university_profiles set state = 'sampling', updated_at = now(),
             profile = profile || jsonb_build_object('course_pages', v_found, 'shared_pages', v_shared) where id = p.id;
      return jsonb_build_object('status', 'wait', 'reason', 'UniScout: sampling', 'detail', jsonb_build_object('profile', p.id, 'course_pages', v_found));
    end if;
  end if;

  if p.state = 'sampling' then
    -- linked course pages spread across study levels (one of each level first)
    select coalesce(jsonb_agg(jsonb_build_object('course_id', z.course_id, 'url', z.url, 'study_level_id', z.study_level_id) order by z.rn, z.lvl), '[]'::jsonb) into v_sample
      from (select y.*, row_number() over (partition by y.study_level_id order by md5(y.course_id::text || p_run::text)) rn,
                   dense_rank() over (order by y.study_level_id::text) lvl
              from (select distinct on (c.id) c.id course_id, c.study_level_id, l.url from catalogue.courses c join catalogue.course_links l on l.course_id = c.id
                     where c.provider_id = r.provider_id and c.lifecycle_status = 'active' and l.status = 'active' and l.link_type in ('official_course', 'official')
                     order by c.id, l.url) y
             order by rn, lvl limit greatest(1, security.pipeline_num_v1('uniscout.sample_pages', 8)::int)) z;
    if jsonb_array_length(v_sample) = 0 then
      v_exc := v_exc || jsonb_build_array(jsonb_build_object('reason', 'NO_LINKED_COURSES'));
    end if;
    if v_mapping is null or jsonb_typeof(v_mapping->'page_view') <> 'object' then
      v_exc := v_exc || jsonb_build_array(jsonb_build_object('reason', 'NO_DECLARED_VIEW'));
    end if;
    if jsonb_array_length(v_exc) = 0 then
      for s in select e from jsonb_array_elements(v_sample) with ordinality t(e, o) order by o
                limit greatest(1, security.pipeline_num_v1('uniscout.probe_pages', 3)::int) loop
        v_view := security.declared_view_url_v1(r.provider_id, s->>'url', v_year);
        if v_view is null then
          v_pages := v_pages || jsonb_build_array(s || jsonb_build_object('refused', 'NO_BUILDABLE_VIEW'));
          continue;
        end if;
        begin
          v_res := security.ondemand_page_capture_v3(r.provider_id, v_view->>'url', v_reason || ': probe through the declared ' || coalesce(v_view->>'type', 'steps') || ' view',
                     'claude_session', case when jsonb_typeof(v_view->'actions') = 'array' then 'firecrawl' else 'direct_first' end, null,
                     case when jsonb_typeof(v_view->'actions') = 'array' then v_view->'actions' end);
          v_pages := v_pages || jsonb_build_array(s || jsonb_build_object('view_url', v_view->>'url', 'crawl_id', v_res->>'crawl_id', 'capture', v_res->>'state', 'refused', v_res->>'refused'));
        exception when others then
          v_pages := v_pages || jsonb_build_array(s || jsonb_build_object('view_url', v_view->>'url', 'refused', left(sqlerrm, 200)));
        end;
      end loop;
      update pipeline.university_profiles set state = 'probing', updated_at = now(),
             profile = profile || jsonb_build_object('sample', v_sample, 'probe', jsonb_build_object('pages', v_pages)) where id = p.id;
      return jsonb_build_object('status', 'wait', 'reason', 'UniScout: probe captures running', 'detail', jsonb_build_object('profile', p.id, 'probe', v_pages));
    end if;
    update pipeline.university_profiles set state = 'failed', updated_at = now(), finished_at = now(),
           profile = profile || jsonb_build_object('sample', v_sample, 'exceptions', v_exc) where id = p.id;
    p.state := 'failed';
  end if;

  if p.state = 'probing' then
    v_pages := p.profile #> '{probe,pages}';
    if exists (select 1 from jsonb_array_elements(v_pages) e join pipeline.ondemand_crawls c on c.id = (e->>'crawl_id')::uuid
                where e->>'crawl_id' is not null and c.state in ('starting', 'running')) then
      return jsonb_build_object('status', 'wait', 'reason', 'UniScout: probe captures running', 'detail', jsonb_build_object('profile', p.id));
    end if;
    -- each probe page's stored copy, then its page_text_v1 reading
    select coalesce(jsonb_agg(e || jsonb_build_object('evidence_id', pg.evidence_id, 'crawl_state', c.state, 'crawl_refused', c.refused) order by o), '[]'::jsonb) into v_pages
      from jsonb_array_elements(v_pages) with ordinality t(e, o)
      left join pipeline.ondemand_crawls c on c.id = nullif(e->>'crawl_id', '')::uuid
      left join lateral (select x3.evidence_id from pipeline.ondemand_crawl_pages x3 where x3.crawl_id = c.id order by x3.stored_at desc limit 1) pg on true;
    v_ids := array(select (e->>'evidence_id')::uuid from jsonb_array_elements(v_pages) e where e->>'evidence_id' is not null);
    if coalesce(cardinality(v_ids), 0) > 0 then
      a := security.page_text_ensure_v1(r.provider_id, v_ids, v_reason || ': page text of the probe', security.pipeline_num_v1('reader.page_text_ensure_max', 500)::integer);
      if coalesce((a->>'submitted')::int, 0) + coalesce((a->>'in_flight')::int, 0) > 0 then
        return jsonb_build_object('status', 'wait', 'reason', 'UniScout: page text of the probe', 'detail', a);
      end if;
    end if;
    -- the view's marker and every expected section (the mapping's page_view.sections, else the setting)
    v_marker := nullif(btrim(coalesce(v_mapping #>> '{page_view,marker}', '')), '');
    v_sections := case when jsonb_typeof(v_mapping #> '{page_view,sections}') = 'array' and jsonb_array_length(v_mapping #> '{page_view,sections}') > 0
                       then v_mapping #> '{page_view,sections}'
                       when jsonb_typeof(security.toolset_setting('pipeline', 'uniscout.expected_sections')) = 'array'
                       then security.toolset_setting('pipeline', 'uniscout.expected_sections') else '[]'::jsonb end;
    v_all := jsonb_array_length(v_pages) >= greatest(1, security.pipeline_num_v1('uniscout.probe_pages', 3)::int);
    for s in select e from jsonb_array_elements(v_pages) e loop
      v_text := null;
      if s->>'evidence_id' is not null then
        select t.output->>'text' into v_text from pipeline.evidence_artifacts ea
          join pipeline.reader_job_results t on t.evidence_id = ea.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from ea.content_hash
         where ea.id = (s->>'evidence_id')::uuid order by t.recorded_at desc limit 1;
      end if;
      select coalesce(jsonb_agg(split_part(z, '=', 1)), '[]'::jsonb) into v_missing from jsonb_array_elements_text(v_sections) z
       where position('=' in z) > 0 and security.regex_ok_v1(substr(z, position('=' in z) + 1))
         and coalesce(v_text, '') !~* substr(z, position('=' in z) + 1);
      v_ok := coalesce(v_text is not null and v_marker is not null and security.regex_ok_v1(v_marker) and v_text ~* v_marker and jsonb_array_length(v_missing) = 0, false);
      v_results := v_results || jsonb_build_array(jsonb_build_object('course_id', s->'course_id', 'view_url', s->'view_url', 'evidence_id', s->'evidence_id',
                     'stored', s->>'evidence_id' is not null, 'page_text', v_text is not null,
                     'marker', case when v_marker is null then 'NOT_DECLARED' when v_text is null then null else (v_text ~* v_marker)::text end,
                     'missing_sections', v_missing, 'passed', v_ok));
      if not v_ok then
        v_exc := v_exc || jsonb_build_array(jsonb_build_object('course_id', s->'course_id', 'url', coalesce(s->>'view_url', s->>'url'),
                   'reason', case when s->>'evidence_id' is null then coalesce('CAPTURE_' || coalesce(s->>'refused', s->>'crawl_refused', s->>'crawl_state'), 'CAPTURE_FAILED')
                                  when v_text is null then 'NO_PAGE_TEXT'
                                  when v_marker is null then 'NO_MARKER_DECLARED'
                                  when not (v_text ~* v_marker) then 'INTL_MARKER_MISSING'
                                  else 'SECTIONS_MISSING: ' || (select string_agg(m2, ', ') from jsonb_array_elements_text(v_missing) m2) end));
      end if;
      v_all := v_all and v_ok;
    end loop;
    update pipeline.university_profiles set state = case when v_all then 'passed' else 'failed' end, updated_at = now(), finished_at = now(),
           profile = profile || jsonb_build_object(
             'international_view', coalesce(v_mapping->'page_view', 'null'::jsonb),
             'value_wording', jsonb_build_object('year_context', coalesce(v_mapping->'year_context', '[]'::jsonb),
                                                 'patterns', coalesce((select jsonb_agg(k order by k) from jsonb_object_keys(case when jsonb_typeof(v_mapping->'patterns') = 'object' then v_mapping->'patterns' else '{}'::jsonb end) k), '[]'::jsonb),
                                                 'provider_rules', coalesce((select jsonb_agg(rr.field || '.' || rr.rule_key order by rr.field, rr.rule_key) from pipeline.reader_rules rr
                                                                             where rr.scope = 'provider' and rr.provider_id = r.provider_id and rr.state = 'active'), '[]'::jsonb)),
             'exceptions', v_exc,
             'probe', jsonb_build_object('pages', v_results, 'passed', v_all, 'marker', v_marker, 'sections', v_sections))
     where id = p.id returning * into p;
    -- a passed profile drafts the mapping blocks it found (draft only: qualification and activation are separate steps)
    if v_all and v_mapping is not null then
      v_new := v_mapping
        || jsonb_build_object('sources', coalesce((select jsonb_agg(distinct u) from (
                  select jsonb_array_elements_text(case when jsonb_typeof(v_mapping->'sources') = 'array' then v_mapping->'sources' else '[]'::jsonb end) u
                  union select jsonb_array_elements_text(z.value) from jsonb_each(coalesce(p.profile->'shared_pages', '{}'::jsonb)) z where jsonb_typeof(z.value) = 'array') q), '[]'::jsonb))
        || jsonb_build_object('discovery', coalesce(v_mapping->'discovery', '{}'::jsonb) || jsonb_build_object('include_paths', coalesce((select jsonb_agg(distinct u) from (
                  select jsonb_array_elements_text(case when jsonb_typeof(v_mapping #> '{discovery,include_paths}') = 'array' then v_mapping #> '{discovery,include_paths}' else '[]'::jsonb end) u
                  union select jsonb_array_elements_text(coalesce(p.profile #> '{course_pages,include_paths}', '[]'::jsonb))) q), '[]'::jsonb)));
      if (v_new - 'uniscout') is distinct from (v_mapping - 'uniscout') then
        v_draft := security.uni_adapter_mapping_save_v1(r.provider_id, v_new || jsonb_build_object('uniscout', jsonb_build_object('profile_id', p.id, 'profile_version', p.version, 'from_mapping_version', v_mver)),
                     v_reason || ': mapping blocks drafted from the University Profile', jsonb_build_object('uniscout_profile', p.id), 'draft', 'uniscout:' || p.id);
        update pipeline.university_profiles set profile = profile || jsonb_build_object('drafted_mapping', v_draft) where id = p.id;
      end if;
    end if;
    if v_all then
      return jsonb_build_object('status', 'done', 'n_out', 1, 'detail', jsonb_build_object('profile', p.id, 'version', p.version, 'probe', v_results, 'drafted', v_draft));
    end if;
  end if;

  -- a failed profile: held when the gate applies to this university, else reported and the run goes on
  select * into p from pipeline.university_profiles u where u.id = p.id;
  v_gate := security.uniscout_gate_v1(r.provider_id);
  if v_gate is not null then
    return jsonb_build_object('status', 'held', 'reason', 'UNISCOUT_PROBE_FAILED: ' || coalesce(p.profile #>> '{exceptions,0,reason}', 'see the profile'),
                              'detail', jsonb_build_object('profile', p.id, 'version', p.version, 'exceptions', p.profile->'exceptions'));
  end if;
  return jsonb_build_object('status', 'done', 'n_held', 1, 'reason', 'UNISCOUT_PROBE_FAILED (gate off for this university)',
                            'detail', jsonb_build_object('profile', p.id, 'version', p.version, 'exceptions', p.profile->'exceptions'));
end $fn$;
comment on function security.uniscout_stage_v1(uuid, text, jsonb) is 'CF-247 s1901: the UniScout workflow stage (engine kind uniscout): site maps, a sample across study levels, a fresh probe through the declared view (marker and expected sections), the University Profile, and a drafted mapping; no AI.';
revoke all on function security.uniscout_stage_v1(uuid, text, jsonb) from public;

-- the engine kind (the stage catalogue) and template version 3: UniScout first
insert into pipeline.workflow_engine_kinds(kind, step, handler, description)
values ('uniscout', 'plan', 'security.uniscout_stage_v1(uuid,text,jsonb)'::regprocedure,
        'UniScout (CF-247 s1901): map the site, sample course pages across study levels, probe fresh captures through the declared view, write the University Profile and draft the mapping blocks; the fetch waits for a passed probe.')
on conflict do nothing;
insert into pipeline.workflow_templates(template_key, version, label, state, reason, scope_kind, toolset_key, cadence_setting)
select t.template_key, 3, 'University: UniScout, plan, fetch, read, admit, validate, publish, report', 'active',
       'CF-247 s1901 (Platform Admin approval 11 Dec 2026 18:40, "Build UniScout into the platform"): UniScout first', t.scope_kind, t.toolset_key, t.cadence_setting
  from pipeline.workflow_templates t where t.template_key = 'university.standard' and t.version = 2
on conflict (template_key, version) do nothing;
insert into pipeline.workflow_stages(template_key, version, seq, stage_kind, engine_kind, is_on, config, max_age, toolset_key)
values ('university.standard', 3, 1, 'plan', 'uniscout', true, '{}'::jsonb, '02:00:00', 'pipeline')
on conflict (template_key, version, seq) do nothing;
insert into pipeline.workflow_stages(template_key, version, seq, stage_kind, engine_kind, is_on, config, max_age, toolset_key)
select w.template_key, 3, w.seq + 1, w.stage_kind, w.engine_kind, w.is_on, w.config, w.max_age, w.toolset_key
  from pipeline.workflow_stages w where w.template_key = 'university.standard' and w.version = 2
on conflict (template_key, version, seq) do nothing;

-- the gate in the fetch stage
do $do$
declare v_def text; v_n int;
  a text := $a$  elsif p_kind = 'fetch' then
    perform security.fetch_plan_attach_crawl_v1(r.provider_id);  -- s1762: a page a crawl stored is not captured again
$a$;
  b text := $b$  elsif p_kind = 'fetch' then
    -- CF-247 s1901: the UniScout gate. A run whose template has a UniScout stage does not start its whole-university fetch until the university's
    -- latest profile passed its probe (security.uniscout_gate_v1); a fetch already under way in this run carries on
    if exists (select 1 from pipeline.workflow_stages w where w.template_key = r.template_key and w.version = r.template_version and w.engine_kind = 'uniscout')
       and not exists (select 1 from pipeline.university_fetch_plans f where f.provider_id = r.provider_id
                        and (f.last_fetched_at >= r.started_at or (f.state = 'planned' and f.crawl_id is not null)))
       and security.uniscout_gate_v1(r.provider_id) is not null then
      return jsonb_build_object('status', 'held', 'reason', security.uniscout_gate_v1(r.provider_id),
                                'detail', (select jsonb_build_object('profile', u.id, 'version', u.version, 'state', u.state, 'exceptions', u.profile->'exceptions')
                                             from pipeline.university_profiles u where u.provider_id = r.provider_id order by u.version desc limit 1));
    end if;
    perform security.fetch_plan_attach_crawl_v1(r.provider_id);  -- s1762: a page a crawl stored is not captured again
$b$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure) <> '6e936fe31a1928176467987b731db898' then
    raise exception 's1901: security.workflow_stage_v1 is not the expected live body (after CF-247 s1900)';
  end if;
  v_def := pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, a, ''))) / length(a);
  if v_n <> 1 then raise exception 's1901: the edit of security.workflow_stage_v1 is not found exactly once (% time(s))', v_n; end if;
  execute replace(v_def, a, b);
  if position('CF-247 s1901' in (select prosrc from pg_proc where oid = 'security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure)) = 0 then
    raise exception 's1901: security.workflow_stage_v1 did not take the edit';
  end if;
end
$do$;
