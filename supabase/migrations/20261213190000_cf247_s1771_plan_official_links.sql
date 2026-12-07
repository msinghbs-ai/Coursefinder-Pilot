-- CF-247 s1771 (S2-Build, 7 Dec 2026; engine defect 9, COORD-20261207-349): the plan stage plans every active official course link and bound course page.
--   Live (10:46): of the 48 university runs started at 10:27, 16 failed at the plan stage with PLAN_COVERAGE_BELOW (ANU 0 of 367, UWA 0 of 295,
--   Wollongong 0 of 247, SCU 3 of 120, Macquarie 95 of 251, UNSW 325 of 499 and others). The gate counts a linked course (a bound course page) as
--   planned only when a course fetch plan exists, and plans came only from old site maps; nothing turned the university's active official course
--   links or bound pages into plans. ANU has 656 such own-host addresses and 0 plans.
--   security.university_run_plan_links_v1(provider): plans each active official course link (official_course, official) and each bound course page
--   of the university's active courses, at its exact address (fragment removed), on the provider's own host; a stored copy of that exact address
--   makes the plan stored. An existing plan is never changed, except that a course plan with no course takes the course. Then the stored crawl
--   pages are attached to their plans (s1762). security.university_run_plan_gate_v1 runs it before the coverage check; the 0.9 gate is unchanged.
-- Replaces: security.university_run_plan_gate_v1 (1da83eb7…), one exact insertion.
-- Retires: nothing.
-- One new function. No table, setting, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.university_run_plan_gate_v1(uuid)'::regprocedure)) not like '1da83eb7%' then raise exception 's1771 pre-check: plan gate'; end if;
end $pre$;

create or replace function security.university_run_plan_links_v1(p_provider uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1771: the university's active official course links and bound course pages become course fetch plans (exact address, own host)
declare v_planned int; v_attached int;
begin
  with u as (
    select distinct on (x.url) x.course_id, x.url from (
      select l.course_id, regexp_replace(l.url, '#.*$', '') url, 1 pri
        from catalogue.course_links l join catalogue.courses c on c.id = l.course_id
       where c.provider_id = p_provider and c.lifecycle_status = 'active' and l.status = 'active' and l.link_type in ('official_course', 'official')
      union all
      select g.course_id, regexp_replace(e.source_url, '#.*$', ''), 2
        from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e on e.id = g.evidence_id join catalogue.courses c on c.id = g.course_id
       where c.provider_id = p_provider and c.lifecycle_status = 'active' and g.status = 'bound'
    ) x
    where x.url ~ '^https?://' and security.provider_page_host_v1(p_provider, x.url) = 'own'
    order by x.url, x.pri, x.course_id
  ), ins as (
    insert into pipeline.university_fetch_plans (provider_id, url, kind, course_id, evidence_id, last_sha256, state)
    select p_provider, u.url, 'course', u.course_id, e.id, e.content_hash, case when e.id is null then 'planned' else 'stored' end
      from u left join lateral (select ea.id, ea.content_hash from pipeline.evidence_artifacts ea
                                 where ea.source_url = u.url and ea.storage_path is not null and ea.content_hash ~ '^[0-9a-f]{64}$'
                                   and (ea.valid_to is null or ea.valid_to > now())
                                 order by ea.captured_at desc nulls last, ea.id limit 1) e on true
    on conflict (provider_id, url) do update set course_id = excluded.course_id, updated_at = now()
      where pipeline.university_fetch_plans.kind = 'course' and pipeline.university_fetch_plans.course_id is null
    returning 1
  ) select count(*) into v_planned from ins;
  v_attached := security.fetch_plan_attach_crawl_v1(p_provider);
  return jsonb_build_object('planned_from_links', v_planned, 'attached_crawl_pages', v_attached);
end $function$;
comment on function security.university_run_plan_links_v1(uuid) is 'CF-247 s1771: active official course links and bound course pages become course fetch plans (exact address, own host); then stored crawl pages attach (s1762)';
revoke all on function security.university_run_plan_links_v1(uuid) from public, anon, authenticated, service_role;

do $p$
declare d text := pg_get_functiondef('security.university_run_plan_gate_v1(uuid)'::regprocedure);
  o text := $o$  if exists (select 1 from pipeline.university_site_maps m where m.run_id = p_run and m.state = 'starting') then return jsonb_build_object('ok', true, 'waiting', true); end if;
$o$;
  n text := $n$  if exists (select 1 from pipeline.university_site_maps m where m.run_id = p_run and m.state = 'starting') then return jsonb_build_object('ok', true, 'waiting', true); end if;
  perform security.university_run_plan_links_v1(r.provider_id);  -- s1771: official links and bound pages are planned before the coverage check
$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1771: gate anchor not found once'; end if;
  execute replace(d, o, n);
end $p$;
