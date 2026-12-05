-- CF-247 s1659 (S2-Build, 6 Dec 2026; COORD-20261206-197 fault, COORD-20261206-198): every host test reads the provider's host list; a run's plan
--   includes each linked course's own bound address.
--   (a) Fault (ENG-20261206-006): security.ondemand_page_capture_v1 refused CQU's approved extra domain (delivery-cqucontenthub.stylelabs.cloud),
--       because it tested only the registered website. The capture, security.ondemand_site_map_v2 (and v1 through it) and
--       security.ondemand_discovery_crawl_v2 now test the host against security.provider_hosts_v1(provider) (website, host aliases and approved
--       extra domains), keeping the subdomain rule; the map still refuses a third-party host. Read-back: a capture of an added host is accepted.
--   (b) D58 (COORD-198): the plan of a run is the map's addresses plus each linked course's own bound official address (proven by C53): when a run
--       starts, every active course's bound page on one of the provider's hosts and inside the active mapping's url_pattern is planned 'stored'
--       with its evidence (match_by null: the course's own bound address). The map finds new and changed pages, not pages already held.
--   (c) security.university_run_plan_gate_v1 reports the linked courses still unplanned by reason: bound link off the provider's hosts, bound link
--       outside the mapping's url_pattern, or on-host and inside the pattern but not planned; and the active courses with no bound link.
-- Replaces: security.ondemand_page_capture_v1 (md5 c36eb457…), security.ondemand_discovery_crawl_v2 (md5 e9b9aba8…), security.ondemand_site_map_v2
--   (md5 86304e07…), security.university_run_start_v1 (md5 29e70df4…), in place: exact replacements; security.university_run_plan_gate_v1 (md5
--   d7f2e6d3…), whole.
-- Retires: the website-only host test in capture, crawl and map.
-- No table, setting, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.ondemand_page_capture_v1(uuid,text,text,text,text)'::regprocedure)) not like 'c36eb457%' then raise exception 's1659 pre-check: capture'; end if;
  if md5(pg_get_functiondef('security.ondemand_discovery_crawl_v2(uuid,text,text[],text,text,integer)'::regprocedure)) not like 'e9b9aba8%' then raise exception 's1659 pre-check: crawl'; end if;
  if md5(pg_get_functiondef('security.ondemand_site_map_v2(uuid,text,text[],text,text,uuid)'::regprocedure)) not like '86304e07%' then raise exception 's1659 pre-check: map v2'; end if;
  if md5(pg_get_functiondef('security.university_run_start_v1(uuid,text)'::regprocedure)) not like '29e70df4%' then raise exception 's1659 pre-check: run start'; end if;
  if md5(pg_get_functiondef('security.university_run_plan_gate_v1(uuid)'::regprocedure)) not like 'd7f2e6d3%' then raise exception 's1659 pre-check: gate'; end if;
end $pre$;

do $c$
declare d text := pg_get_functiondef('security.ondemand_page_capture_v1(uuid,text,text,text,text)'::regprocedure); o text;
begin
  o := $o$  if not (v_host = v_site or v_host like '%.' || v_site) then
    raise exception 'INVALID_INPUT: % is not the provider''s own site (%)', v_host, v_site using errcode = '22023';
  end if;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1659: capture host test not found once'; end if;
  d := replace(d, o, $n$  -- s1659 (COORD-197): the provider's hosts (website, host aliases, approved extra domains) and their subdomains
  if not exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h where v_host = h or v_host like '%.' || h) then
    raise exception 'INVALID_INPUT: % is not one of the provider''s hosts (%)', v_host, array_to_string(security.provider_hosts_v1(p_provider), ', ') using errcode = '22023';
  end if;$n$);
  execute d;
end $c$;

do $k$
declare d text := pg_get_functiondef('security.ondemand_discovery_crawl_v2(uuid,text,text[],text,text,integer)'::regprocedure); o text;
begin
  o := $o$  if not (v_host = v_site or v_host like '%.' || v_site) then
    raise exception 'INVALID_INPUT: the crawl root % is not the provider''s own site (%)', v_host, v_site using errcode = '22023';$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1659: crawl host test not found once'; end if;
  d := replace(d, o, $n$  if not exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h where v_host = h or v_host like '%.' || h) then  -- s1659
    raise exception 'INVALID_INPUT: the crawl root % is not one of the provider''s hosts (%)', v_host, array_to_string(security.provider_hosts_v1(p_provider), ', ') using errcode = '22023';$n$);
  execute d;
end $k$;

do $m$
declare d text := pg_get_functiondef('security.ondemand_site_map_v2(uuid,text,text[],text,text,uuid)'::regprocedure); o text;
begin
  o := $o$  if not (v_host = v_web or v_host like '%.' || v_web
          or (exists (select 1 from pipeline.provider_extra_domains x where x.provider_id = p_provider and x.state = 'approved' and (v_host = x.domain or v_host like '%.' || x.domain))
              and not security.third_party_host_v1('https://' || v_host))) then$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1659: map host test not found once'; end if;
  d := replace(d, o, $n$  if not (v_host = v_web or v_host like '%.' || v_web  -- s1659: the provider's hosts (website, host aliases, approved extra domains)
          or (exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h where v_host = h or v_host like '%.' || h)
              and not security.third_party_host_v1('https://' || v_host))) then$n$);
  execute d;
end $m$;

do $r$
declare d text := pg_get_functiondef('security.university_run_start_v1(uuid,text)'::regprocedure); o text;
begin
  o := $o$  -- every host from its root, and the website again from each course-area path (one credit each)$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1659: run maps anchor not found once'; end if;
  d := replace(d, o, $n$  -- s1659 (D58, COORD-198): each linked course's own bound address (proven by C53) is in the plan, on the provider's hosts and inside the pattern
  with b as (select distinct on (g.course_id) g.course_id, e.id evidence_id, regexp_replace(e.source_url, '#.*$', '') url, e.content_hash
               from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e on e.id = g.evidence_id join catalogue.courses c on c.id = g.course_id
              where c.provider_id = p_provider and c.lifecycle_status = 'active' and g.status = 'bound' and e.storage_path is not null
              order by g.course_id, g.bound_at desc nulls last),
       ok as (select b.* from b
               where exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) ph(v)
                              where lower(substring(b.url from '^https?://([^/?#:]+)')) = ph.v or lower(substring(b.url from '^https?://([^/?#:]+)')) like '%.' || ph.v)
                 and (v_pat is null or b.url ~* v_pat)),
       ins as (insert into pipeline.university_fetch_plans (provider_id, url, kind, course_id, match_by, evidence_id, last_sha256, state)
               select distinct on (ok.url) p_provider, ok.url, 'course', ok.course_id, null, ok.evidence_id, ok.content_hash, 'stored' from ok order by ok.url, ok.course_id  -- one row per address
               on conflict (provider_id, url) do update set course_id = coalesce(pipeline.university_fetch_plans.course_id, excluded.course_id),
                                                         evidence_id = coalesce(pipeline.university_fetch_plans.evidence_id, excluded.evidence_id), updated_at = now()
               returning 1)
  insert into pipeline.university_run_steps (run_id, step, n_in, n_out, detail)
  select v_run, 'plan', (select count(*) from b), (select count(*) from ins), jsonb_build_object('bound_links', true, 'method', 'plan_fetch_extract');
$n$ || o);
  execute d;
end $r$;

create or replace function security.university_run_plan_gate_v1(p_run uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r pipeline.university_runs%rowtype; v_linked int; v_planned int; v_share numeric; v_min numeric := security.pipeline_num_v1('university_run.min_plan_coverage', 0.9);
        v_gate jsonb; v_pat text; v_why jsonb; v_nolink int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into r from pipeline.university_runs where id = p_run for update;
  if r.id is null then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_RUN'); end if;
  if exists (select 1 from pipeline.university_site_maps m where m.run_id = p_run and m.state = 'starting') then return jsonb_build_object('ok', true, 'waiting', true); end if;
  v_pat := (select nullif(x.mapping->>'url_pattern', '') from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions x on x.provider_id = s.provider_id and x.version = s.active_version
             where s.provider_id = r.provider_id and s.module in ('fees', 'intakes') and s.active_version is not null order by s.module limit 1);
  with l as (select distinct on (g.course_id) g.course_id, regexp_replace(e.source_url, '#.*$', '') url
               from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e on e.id = g.evidence_id join catalogue.courses c on c.id = g.course_id
              where c.provider_id = r.provider_id and c.lifecycle_status = 'active' and g.status = 'bound' order by g.course_id, g.bound_at desc nulls last),
       s as (select l.*, exists (select 1 from pipeline.university_fetch_plans f where f.provider_id = r.provider_id and f.kind = 'course' and f.course_id = l.course_id) planned,
                    exists (select 1 from unnest(security.provider_hosts_v1(r.provider_id)) h
                             where lower(substring(l.url from '^https?://([^/?#:]+)')) = h or lower(substring(l.url from '^https?://([^/?#:]+)')) like '%.' || h) on_host
               from l)
  select count(*), count(*) filter (where planned),
         jsonb_build_object('bound_link_off_host', count(*) filter (where not planned and not on_host),
                            'bound_link_outside_url_pattern', count(*) filter (where not planned and on_host and v_pat is not null and url !~* v_pat),
                            'on_host_in_pattern_not_planned', count(*) filter (where not planned and on_host and (v_pat is null or url ~* v_pat)))
    into v_linked, v_planned, v_why from s;
  select count(*) into v_nolink from catalogue.courses c where c.provider_id = r.provider_id and c.lifecycle_status = 'active'
     and not exists (select 1 from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound');
  v_share := round(v_planned::numeric / nullif(v_linked, 0), 4);
  v_gate := jsonb_build_object('linked_courses', v_linked, 'planned_courses', v_planned, 'share', v_share, 'min', v_min, 'passed', coalesce(v_share >= v_min, false),
                               'unplanned_by_reason', v_why || jsonb_build_object('active_courses_without_bound_link', v_nolink));
  if coalesce(v_share >= v_min, false) then
    update pipeline.university_runs set state = 'planned', report = (report - 'stop') || jsonb_build_object('plan_gate', v_gate) where id = p_run;
  else
    update pipeline.university_runs set state = 'failed', ended_at = now(),
           report = report || jsonb_build_object('plan_gate', v_gate, 'stop', 'PLAN_COVERAGE_BELOW: ' || v_planned || ' of ' || v_linked || ' linked courses planned') where id = p_run;
  end if;
  insert into pipeline.university_run_steps (run_id, step, n_in, n_out, detail) values (p_run, 'plan', v_linked, v_planned, jsonb_build_object('gate', v_gate));
  return jsonb_build_object('ok', true) || v_gate;
end $function$;
