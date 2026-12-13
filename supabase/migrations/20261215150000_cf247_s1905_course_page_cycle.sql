-- CF-247 s1905: the course page cycle: the engine re-points, scouts, captures, reads and judges every linked course page on its own schedule.
-- APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 22:56 AEDT (S1-Build-Admission chat): "build into the engine, ahead of the
-- rest of item 6: (1) re-point each course's official link to its own current page (from stored pages proven by CRICOS; where none is stored, from
-- the university's site map and a fresh Firecrawl capture); (2) run UniScout on its own for any university without a proven view; (3) capture
-- every linked course page that has no Firecrawl capture in the last 7 days, on the engine's own schedule; (4) read every captured page with
-- fields_v1 and judge it with D74, recording same, changed or absent in the field check ledger, with no chat step. Global and configuration-driven,
-- with no university settings in code, within the existing scheduler and limits." Also Platform Admin 22:37: no step may depend on a chat overnight.
-- Design posted in the lane mailbox at 23:02. Generic engine work: no university, course, address, pattern, amount, date or period wording.
--
-- security.course_page_cycle_tick_v1, a new target of the existing rollup scheduler (no cron job), one state row per linked course
-- (pipeline.course_page_cycle_state), universities in pipeline.d74_intake_priority order then by linked courses. Each tick, inside gap.run_seconds:
--   1. re-point: security.course_page_refind_v1 (unchanged) for courses whose binding is not proven; on no_proven_page, the university's latest
--      site map gives candidates whose address carries the course's own code or CRICOS code; they are captured fresh (Firecrawl) and their page
--      text read, so a later refind proves them by the CRICOS the page prints; with no site map inside the cadence, one is requested;
--   2. UniScout: a university the UniScout gate holds and with no open run gets one run (security.university_run_start_v1; UniScout is its first
--      stage and its fetch waits for a passed probe);
--   3. capture: linked courses with a proven binding and a buildable declared view and no Firecrawl capture of their link inside the cadence are
--      captured through the declared view (Firecrawl), stopped for the day by the fetch stage's own gate (fetch.daily_firecrawl_credits_max over
--      every page capture of the Sydney day);
--   4. read: stored captures not yet read with fields_v1 are submitted per university ($0); D74 judges them and the field check ledger records the
--      outcome (CF-247 s1902 triggers, unchanged).
-- Limits are the existing settings: fetch.batch_per_tick (re-points and captures a tick), gap.reads_per_run (reads a tick), gap.run_seconds (time),
-- workflow.university.cadence_days (the 7-day cycle), fetch.daily_firecrawl_credits_max (credits a day), uniscout.map_paths (site map paths).
-- New settings: course_cycle.enabled (switch), course_cycle.refind_after_capture_minutes (when a re-point is tried again after a fresh capture).
-- Replaces: nothing (lanes and the hourly scheduled task moved these pages by hand)
-- Retires: nothing
-- G1: a rollup target, catalogued in pipeline.automation_catalogue. Its rollup group is B: the second scheduler lane (CF-247 s1906, the parallel
-- proof and judgement item approved at 23:06) runs group B beside the busy serial lane A; until that lane is live, the existing tick runs it. G2: every size and time is a setting. G3: no consumer object. No AI. Nothing
-- dropped or deleted. Functions are not named d74_*, so the D74 build and judgement keys are unchanged.

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'course_cycle.enabled', 'Course page cycle: on',
  '1: the engine re-points, scouts, captures and reads linked course pages on its own schedule (rollup target course-page-cycle). 0: the cycle does nothing.',
  'number', to_jsonb(1), 0, 1, 'switch', 'Course page cycle', 'security.course_page_cycle_tick_v1', 3930,
  'CF-247 s1905 (Platform Admin approval 11 Dec 2026 22:56)'),
 ('pipeline', 'course_cycle.refind_after_capture_minutes', 'Course page cycle: re-point again after a fresh capture',
  'After the cycle captures site-map candidates for a course, its re-point is tried again this many minutes later (time for the capture and its page-text read).',
  'number', to_jsonb(60), 10, 1440, 'minutes', 'Course page cycle', 'security.course_page_cycle_tick_v1', 3931,
  'CF-247 s1905 (Platform Admin approval 11 Dec 2026 22:56)')
on conflict do nothing;

create table if not exists pipeline.course_page_cycle_state (
  course_id uuid primary key,
  provider_id uuid not null,
  link_url text,
  refind_due_at timestamptz not null default now(),
  refind_at timestamptz,
  refind_outcome text,
  candidates_captured text[],
  candidate_crawls uuid[],
  capture_at timestamptz,
  capture_crawl_id uuid,
  capture_outcome text,
  evidence_id uuid,
  read_at timestamptz,
  read_job jsonb,
  updated_at timestamptz not null default now()
);
comment on table pipeline.course_page_cycle_state is 'CF-247 s1905 (course page cycle): one row per linked course: when its link was last re-pointed and with what outcome, the site-map candidates captured for it, its last Firecrawl capture, the stored copy and when that copy was read with fields_v1.';
create index if not exists course_page_cycle_state_provider_idx on pipeline.course_page_cycle_state (provider_id);
create index if not exists course_page_cycle_state_capture_idx on pipeline.course_page_cycle_state (capture_at nulls first);
alter table pipeline.course_page_cycle_state enable row level security;
revoke all on pipeline.course_page_cycle_state from anon, authenticated;

create table if not exists pipeline.course_page_cycle_runs (
  id bigserial primary key,
  run_at timestamptz not null default now(),
  ms integer,
  counts jsonb not null default '{}'::jsonb,
  detail jsonb not null default '{}'::jsonb
);
comment on table pipeline.course_page_cycle_runs is 'CF-247 s1905 (course page cycle): one row per tick: what the cycle re-pointed, scouted, captured and read, and what held it (credit gate, no view, errors).';
alter table pipeline.course_page_cycle_runs enable row level security;
revoke all on pipeline.course_page_cycle_runs from anon, authenticated;

-- the course's current official link (one per course)
create or replace function security.course_page_cycle_link_v1(p_course uuid)
returns text
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select l.url from catalogue.course_links l
   where l.course_id = p_course and l.link_type = 'official_course' and l.status = 'active'
   order by l.is_primary desc nulls last, l.updated_at desc nulls last limit 1
$$;

-- the latest Firecrawl capture of an address (the page itself or a query view of it), stored
create or replace function security.course_page_cycle_fc_at_v1(p_url text)
returns timestamptz
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select max(e.captured_at) from pipeline.evidence_artifacts e
   where (lower(e.source_url) = lower(split_part(p_url, '#', 1)) or lower(e.source_url) like lower(split_part(split_part(p_url, '#', 1), '?', 1)) || '?%')
     and e.storage_path is not null and e.metadata->>'read_via' = 'firecrawl_scrape'
$$;

create or replace function security.course_page_cycle_tick_v1()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_t0 timestamptz := clock_timestamp();
  v_cut timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('gap.run_seconds', 45));
  v_batch integer := greatest(0, security.pipeline_num_v1('fetch.batch_per_tick', 10)::integer);
  v_reads integer := greatest(0, security.pipeline_num_v1('gap.reads_per_run', 200)::integer);
  v_days integer := greatest(1, security.pipeline_num_v1('workflow.university.cadence_days', 7)::integer);
  v_cap numeric := security.pipeline_num_v1('fetch.daily_firecrawl_credits_max', 1000);
  v_after integer := greatest(1, security.pipeline_num_v1('course_cycle.refind_after_capture_minutes', 60)::integer);
  v_year integer := security.d74_reporting_year_v1();
  v_reason text := 'course page cycle (CF-247 s1905, Platform Admin approval 11 Dec 2026 22:56)';
  v_credits numeric; v_gate_open boolean;
  c record; v_res jsonb; v_view jsonb; v_url text; v_pats text[]; v_codes text[]; v_cands text[]; x text; v_crawls uuid[]; v_map record;
  v_refind integer := 0; v_rebound integer := 0; v_sitemap_caps integer := 0; v_maps integer := 0; v_scouts integer := 0;
  v_caps integer := 0; v_noview integer := 0; v_reads_sub integer := 0; v_ids uuid[]; v_by jsonb := '{}'::jsonb; s record; v_errs jsonb := '[]'::jsonb;
  v_text_ids uuid[]; v_prov uuid[]; v_rk bigint[]; v_open boolean[];
begin
  if security.pipeline_num_v1('course_cycle.enabled', 1) < 1 then return jsonb_build_object('off', true); end if;
  if not pg_try_advisory_xact_lock(hashtext('course-page-cycle')) then return jsonb_build_object('busy', true); end if;

  -- 0. every linked course has its row (new links join; a changed link starts its re-point again)
  insert into pipeline.course_page_cycle_state as t (course_id, provider_id, link_url)
  select c2.id, c2.provider_id, security.course_page_cycle_link_v1(c2.id)
    from catalogue.courses c2
   where c2.lifecycle_status = 'active' and c2.open_to_international
     and exists (select 1 from catalogue.course_links l where l.course_id = c2.id and l.link_type = 'official_course' and l.status = 'active')
     and not exists (select 1 from pipeline.course_page_cycle_state t2 where t2.course_id = c2.id)
  on conflict (course_id) do nothing;

  -- the order of universities: the intake priority list, then the most linked courses
  select array_agg(q.provider_id order by q.rk), array_agg(q.rk order by q.rk), array_agg(q.view_open order by q.rk)
    into v_prov, v_rk, v_open
    from (select t.provider_id, row_number() over (order by min(p.priority_rank) nulls last, count(*) desc, t.provider_id) rk,
                 security.uniscout_gate_v1(t.provider_id) is null view_open
            from pipeline.course_page_cycle_state t left join pipeline.d74_intake_priority p on p.provider_id = t.provider_id
           group by t.provider_id) q;

  -- 1. re-point the links whose binding is not proven
  for c in
    select t.* from pipeline.course_page_cycle_state t join unnest(v_prov, v_rk, v_open) o(provider_id, rk, view_open) using (provider_id)
     where t.refind_due_at <= now()
       and not exists (select 1 from pipeline.coverage_course_pages b where b.course_id = t.course_id and b.status = 'bound'
                         and (coalesce(b.identity_basis, '') in ('cricos_code', 'adapter_code', 'nzqa_code', 'manual') or coalesce(b.basis, '') = 'manual'))
     order by o.rk, t.refind_at nulls first, t.course_id
     limit v_batch
  loop
    exit when clock_timestamp() >= v_cut;
    begin
      v_res := security.course_page_refind_v1(c.course_id, v_reason, true, 'course-page-cycle');
    exception when others then
      v_res := jsonb_build_object('outcome', 'error', 'why', left(sqlerrm, 200));
      v_errs := v_errs || jsonb_build_array(jsonb_build_object('step', 'refind', 'course_id', c.course_id, 'why', left(sqlerrm, 200)));
    end;
    v_refind := v_refind + 1;
    v_rebound := v_rebound + case when v_res->>'outcome' = 'rebound' then 1 else 0 end;
    update pipeline.course_page_cycle_state set refind_at = now(), refind_outcome = v_res->>'outcome', link_url = security.course_page_cycle_link_v1(c.course_id),
           refind_due_at = now() + make_interval(days => v_days), updated_at = now()
     where course_id = c.course_id;
    -- no stored page proves it: the university's site map gives candidates that carry the course's own code; they are captured fresh
    if v_res->>'outcome' = 'no_proven_page' and c.candidates_captured is null then
      select m.id, m.finished_at into v_map from pipeline.university_site_maps m
       where m.provider_id = c.provider_id and m.state = 'done' and m.finished_at > now() - make_interval(days => v_days)
       order by m.finished_at desc limit 1;
      if v_map.id is null then
        if v_maps < 1 and not exists (select 1 from pipeline.university_site_maps m where m.provider_id = c.provider_id
                                          and m.started_at > now() - make_interval(days => v_days) and m.state in ('starting', 'running', 'done')) then
          begin
            perform security.ondemand_site_map_v2(c.provider_id, (select p.website from catalogue.providers p where p.id = c.provider_id),
                      array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'uniscout.map_paths'), '[]'::jsonb))),
                      v_reason || ': site map for re-pointing links', 'course_cycle', null);
            v_maps := v_maps + 1;
          exception when others then
            v_errs := v_errs || jsonb_build_array(jsonb_build_object('step', 'site_map', 'provider_id', c.provider_id, 'why', left(sqlerrm, 200)));
          end;
        end if;
        update pipeline.course_page_cycle_state set refind_due_at = now() + make_interval(mins => v_after) where course_id = c.course_id;
      else
        v_pats := security.course_code_patterns_v1(c.provider_id);
        v_codes := array(select upper(btrim(i.identifier)) from catalogue.course_identifiers i where i.course_id = c.course_id
                         union select upper(btrim(r.registration_code)) from catalogue.course_registrations r where r.course_id = c.course_id);
        v_cands := array(select distinct u from pipeline.site_map_returns sr, unnest(sr.urls) u
                          where sr.map_id = v_map.id
                            and (upper(coalesce(security.course_code_in_url_v1(u, v_pats), '')) = any (v_codes)
                                 or exists (select 1 from unnest(v_codes) k where length(k) >= 4 and upper(u) like '%' || k || '%'))
                          limit 2);  -- fixed: two candidate pages a course (a page and its international view at most)
        v_crawls := '{}';
        if cardinality(v_cands) > 0 then
          select coalesce(sum(k.credits_used), 0) into v_credits from pipeline.ondemand_crawls k
           where k.page_url is not null and k.created_at >= date_trunc('day', now() at time zone 'Australia/Sydney') at time zone 'Australia/Sydney';
          if v_credits < v_cap then
            foreach x in array v_cands loop
              begin
                v_view := security.declared_view_url_v1(c.provider_id, x, v_year);
                v_res := security.ondemand_page_capture_v3(c.provider_id, coalesce(v_view->>'url', x), v_reason || ': site-map candidate for course ' || c.course_id,
                           'course_cycle', 'firecrawl', null, case when v_view->'actions' is not null and jsonb_typeof(v_view->'actions') = 'array' and jsonb_array_length(v_view->'actions') > 0 then v_view->'actions' end);
                if v_res->>'crawl_id' is not null then v_crawls := v_crawls || (v_res->>'crawl_id')::uuid; end if;
                v_sitemap_caps := v_sitemap_caps + 1;
              exception when others then
                v_errs := v_errs || jsonb_build_array(jsonb_build_object('step', 'candidate_capture', 'course_id', c.course_id, 'why', left(sqlerrm, 200)));
              end;
            end loop;
          end if;
        end if;
        update pipeline.course_page_cycle_state set candidates_captured = v_cands, candidate_crawls = v_crawls,
               refind_due_at = case when cardinality(v_cands) > 0 then now() + make_interval(mins => v_after) else refind_due_at end
         where course_id = c.course_id;
      end if;
    end if;
  end loop;

  -- the page text of captured candidates is read, so a later re-point can prove them by the CRICOS they print
  for s in
    select t.provider_id, array_agg(distinct e.id) ids
      from pipeline.course_page_cycle_state t
      join pipeline.ondemand_crawls k on k.id = any (t.candidate_crawls) and k.state = 'done'
      join pipeline.evidence_artifacts e on lower(e.source_url) = lower(regexp_replace(coalesce(k.redirected_to, k.page_url), '#.*$', '')) and e.captured_at >= k.created_at
                                        and e.metadata->>'crawl_id' = k.id::text and e.storage_path is not null
     where t.candidate_crawls is not null and cardinality(t.candidate_crawls) > 0 and t.refind_due_at > now()
       and not exists (select 1 from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1')
     group by t.provider_id
  loop
    exit when clock_timestamp() >= v_cut;
    begin
      perform security.page_text_ensure_v1(s.provider_id, s.ids, v_reason || ': page text of site-map candidates', v_batch);
    exception when others then
      v_errs := v_errs || jsonb_build_array(jsonb_build_object('step', 'candidate_page_text', 'provider_id', s.provider_id, 'why', left(sqlerrm, 200)));
    end;
  end loop;

  -- 2. UniScout for one university without a proven view and with no open run
  if clock_timestamp() < v_cut then
    for c in
      select o.provider_id from unnest(v_prov, v_rk, v_open) o(provider_id, rk, view_open)
       where not o.view_open
         and not exists (select 1 from pipeline.university_runs r where r.provider_id = o.provider_id and not r.sandbox
                           and (r.state not in ('done', 'failed', 'refused') or r.started_at > now() - make_interval(days => v_days)))
       order by o.rk limit 1
    loop
      begin
        perform security.university_run_start_v1(c.provider_id, v_reason || ': UniScout for a university without a proven view');
        v_scouts := v_scouts + 1;
      exception when others then
        v_errs := v_errs || jsonb_build_array(jsonb_build_object('step', 'uniscout', 'provider_id', c.provider_id, 'why', left(sqlerrm, 200)));
      end;
    end loop;
  end if;

  -- 3. capture linked pages with no Firecrawl capture inside the cadence (the fetch stage's own daily credit gate)
  select coalesce(sum(k.credits_used), 0) into v_credits from pipeline.ondemand_crawls k
   where k.page_url is not null and k.created_at >= date_trunc('day', now() at time zone 'Australia/Sydney') at time zone 'Australia/Sydney';
  v_gate_open := v_credits < v_cap;
  if v_gate_open then
    for c in
      select t.* from pipeline.course_page_cycle_state t join unnest(v_prov, v_rk, v_open) o(provider_id, rk, view_open) using (provider_id)
       where t.link_url is not null and (t.capture_at is null or t.capture_at < now() - make_interval(days => v_days))
         and exists (select 1 from pipeline.coverage_course_pages b where b.course_id = t.course_id and b.status = 'bound'
                       and (coalesce(b.identity_basis, '') in ('cricos_code', 'adapter_code', 'nzqa_code', 'manual') or coalesce(b.basis, '') = 'manual'))
         and o.view_open
       order by o.rk, t.capture_at nulls first, t.course_id
       limit v_batch * 3  -- fixed: room for links captured elsewhere inside the cadence, which are only recorded
    loop
      exit when clock_timestamp() >= v_cut or v_caps >= v_batch;
      v_url := security.course_page_cycle_link_v1(c.course_id);
      if v_url is null then continue; end if;
      if security.course_page_cycle_fc_at_v1(v_url) > now() - make_interval(days => v_days) then
        update pipeline.course_page_cycle_state set capture_at = security.course_page_cycle_fc_at_v1(v_url), capture_outcome = 'captured_elsewhere', link_url = v_url, updated_at = now()
         where course_id = c.course_id;
        continue;
      end if;
      v_view := security.declared_view_url_v1(c.provider_id, v_url, v_year);
      if v_view is null then
        v_noview := v_noview + 1;
        update pipeline.course_page_cycle_state set capture_at = now(), capture_outcome = 'no_buildable_view', link_url = v_url, updated_at = now() where course_id = c.course_id;
        continue;
      end if;
      begin
        v_res := security.ondemand_page_capture_v3(c.provider_id, v_view->>'url', v_reason || ': capture of course ' || c.course_id || ' through its declared view',
                   'course_cycle', 'firecrawl', null,
                   case when jsonb_typeof(v_view->'actions') = 'array' and jsonb_array_length(v_view->'actions') > 0 then v_view->'actions' end);
        update pipeline.course_page_cycle_state set capture_at = now(), capture_crawl_id = (v_res->>'crawl_id')::uuid, capture_outcome = 'requested',
               evidence_id = null, read_at = null, link_url = v_url, updated_at = now()
         where course_id = c.course_id;
        v_caps := v_caps + 1;
      exception when others then
        update pipeline.course_page_cycle_state set capture_at = now(), capture_outcome = 'refused: ' || left(sqlerrm, 160), link_url = v_url, updated_at = now()
         where course_id = c.course_id;
        v_errs := v_errs || jsonb_build_array(jsonb_build_object('step', 'capture', 'course_id', c.course_id, 'why', left(sqlerrm, 200)));
      end;
    end loop;
  end if;

  -- 4. read: each stored capture of the cycle not yet read with fields_v1, one submission per university ($0)
  update pipeline.course_page_cycle_state t set evidence_id = e.id, capture_outcome = 'stored', updated_at = now()
    from pipeline.ondemand_crawls k, pipeline.evidence_artifacts e
   where t.capture_crawl_id = k.id and t.evidence_id is null and k.state = 'done'
     and lower(e.source_url) = lower(regexp_replace(coalesce(k.redirected_to, k.page_url), '#.*$', '')) and e.captured_at >= k.created_at
     and e.metadata->>'crawl_id' = k.id::text and e.storage_path is not null;
  update pipeline.course_page_cycle_state t set capture_outcome = 'capture_' || k.state, updated_at = now()
    from pipeline.ondemand_crawls k
   where t.capture_crawl_id = k.id and t.evidence_id is null and k.state in ('failed', 'refused') and t.capture_outcome = 'requested';
  for s in
    select t.provider_id, array_agg(t.evidence_id order by o.rk, t.course_id) ids
      from pipeline.course_page_cycle_state t join unnest(v_prov, v_rk, v_open) o(provider_id, rk, view_open) using (provider_id)
     where t.evidence_id is not null and t.read_at is null
     group by t.provider_id, o.rk order by o.rk
  loop
    exit when clock_timestamp() >= v_cut or v_reads <= 0;
    v_ids := s.ids[1:v_reads];
    begin
      v_res := public.svc_ondemand_submit_v1(s.provider_id, 'fields_v1', v_ids, null, null, v_year,
                 format('%s: %s fresh capture(s) read and judged', v_reason, cardinality(v_ids)));
      update pipeline.course_page_cycle_state set read_at = now(), read_job = v_res->'jobs', updated_at = now()
       where provider_id = s.provider_id and evidence_id = any (v_ids);
      v_reads := v_reads - cardinality(v_ids);
      v_reads_sub := v_reads_sub + cardinality(v_ids);
    exception when others then
      v_errs := v_errs || jsonb_build_array(jsonb_build_object('step', 'read', 'provider_id', s.provider_id, 'why', left(sqlerrm, 200)));
    end;
  end loop;

  insert into pipeline.course_page_cycle_runs(ms, counts, detail)
  values ((extract(epoch from clock_timestamp() - v_t0) * 1000)::integer,
          jsonb_build_object('refinds', v_refind, 'rebound', v_rebound, 'site_maps', v_maps, 'candidate_captures', v_sitemap_caps, 'uniscout_runs', v_scouts,
                             'captures', v_caps, 'no_view', v_noview, 'reads', v_reads_sub),
          jsonb_build_object('credits_today', v_credits, 'credit_cap', v_cap, 'gate_open', v_gate_open, 'errors', v_errs));
  return jsonb_build_object('refinds', v_refind, 'rebound', v_rebound, 'site_maps', v_maps, 'candidate_captures', v_sitemap_caps, 'uniscout_runs', v_scouts,
                            'captures', v_caps, 'no_view', v_noview, 'reads', v_reads_sub, 'credits_today', v_credits, 'gate_open', v_gate_open,
                            'errors', jsonb_array_length(v_errs));
end
$$;
comment on function security.course_page_cycle_tick_v1() is
  'CF-247 s1905 (Platform Admin approval 11 Dec 2026 22:56): one tick of the course page cycle: re-point unproven links (stored pages by CRICOS, else site-map candidates captured fresh), start UniScout for a university without a proven view, capture linked pages with no Firecrawl capture inside workflow.university.cadence_days (fetch.daily_firecrawl_credits_max gate), and submit stored captures to fields_v1 so D74 judges them and the field check ledger records the outcome.';
revoke all on function security.course_page_cycle_tick_v1(), security.course_page_cycle_link_v1(uuid), security.course_page_cycle_fc_at_v1(text) from public, anon, authenticated;

-- seed: every linked course, with its last Firecrawl capture inside the cadence so nothing captured this week is captured again
insert into pipeline.course_page_cycle_state (course_id, provider_id, link_url)
select c.id, c.provider_id, security.course_page_cycle_link_v1(c.id)
  from catalogue.courses c
 where c.lifecycle_status = 'active' and c.open_to_international
   and exists (select 1 from catalogue.course_links l where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active')
on conflict (course_id) do nothing;
with fc as materialized (
  select lower(split_part(split_part(e.source_url, '#', 1), '?', 1)) u, max(e.captured_at) at_
    from pipeline.evidence_artifacts e
   where e.captured_at > now() - make_interval(days => greatest(1, security.pipeline_num_v1('workflow.university.cadence_days', 7)::integer))
     and e.metadata->>'read_via' = 'firecrawl_scrape' and e.storage_path is not null
   group by 1)
update pipeline.course_page_cycle_state t set capture_at = fc.at_, capture_outcome = 'captured_elsewhere'
  from fc where fc.u = lower(split_part(split_part(t.link_url, '#', 1), '?', 1));

-- the scheduler: one target in the existing rollup scheduler, catalogued
insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)
values ('course-page-cycle', null, 'select security.course_page_cycle_tick_v1()', md5('select security.course_page_cycle_tick_v1()'), '2-59/3 * * * *', 'B', 6, true, 'live',
        45000, interval '1 hour',
        'CF-247 s1905 (Platform Admin approval 11 Dec 2026 22:56): the course page cycle: re-point, UniScout, capture (7-day cycle, fetch credit gate) and read every linked course page with no chat step.')
on conflict (target_code) do nothing;
insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('course-page-cycle', 'Platform upkeep', 32, 'Course page cycle: re-point, scout, capture and read every linked course page',
        'Every 3 minutes: re-points links whose page is not proven (stored pages by CRICOS, else site-map candidates captured fresh), starts UniScout for a university without a proven view, captures linked course pages with no Firecrawl capture in the cycle (the fetch stage''s daily credit gate) and submits stored captures to fields_v1, so D74 judges them and the field check ledger records the outcome.',
        6, true, null)
on conflict (jobname) do nothing;
