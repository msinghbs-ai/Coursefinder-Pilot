-- CF-247 s2163 Engine-ReaderGateMaintenance: the on-demand preview names what the start will do with the university's open run
-- (COORD-S1 release 122 §7 preview wording, 22 Dec 2026; deferred QA list, release 124 item 4).
--   * Fault (cosmetic, no value written). security.ondemand_preview_v1 (s1795) says "joins the open run" for any run of the university that is not
--     done, failed or refused. Since s2102 and s2103 the start (security.ondemand_start_one_v1, then security.university_run_start_v1) joins only
--     an open on-demand run with the same steps; it refuses an open on-demand run with other steps (INCOMPATIBLE_OPEN_RUN) and an open run whose
--     admission cycle is still running (STOP_NOT_VERIFIED); every other open run (a planned scheduled or UniScout run of any age) is stopped
--     through the governed stop (SUPERSEDED, run_stopped receipt) and a new run starts. A run whose ended_at is set is history and is not open.
--     At UNSW on 22 Dec 02:30 the preview said "joins the open run" for a run planned 14 hours earlier, which the start would have stopped.
--   * Fix: the preview reads the open run as the start does (ended_at null; the newest open on-demand run first) and names one of:
--       'starts a run' (no open run), 'joins the open run' (open on-demand run, same steps),
--       'refused: the open on-demand run runs other steps', 'refused: the open run has an admission cycle still running',
--       'stops the open run and starts a run' (any other open run, through the governed stop).
--     open_run carries 'on_demand' and, when it would be stopped, 'stop' = 'governed stop (SUPERSEDED)'. totals.joins counts only the joins;
--     totals.stops and totals.refused are added. Every other key of the preview is unchanged.
--   * Live definition replaced: security.ondemand_preview_v1(uuid[], text[]), prosrc md5 41a52323504a6d1882cd4e6785c2d0cd (read 22 Dec 2026
--     21:31 AEDT); the migration stops if the live body differs.
-- No catalogue value: no university, address, course code, amount or date in this file. G3 untouched (security schema, admin preview only).
-- Nothing dropped or deleted. No setting, job or schedule.
-- Replaces: the s1795 preview action that said "joins the open run" for every open run (security.ondemand_preview_v1)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2163-ondemand-preview-open-run-contract.spec.mjs; supabase/tests/s2163_stale_planned_run_admit_now.sql (rolled back)

do $g$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.ondemand_preview_v1(uuid[],text[])'::regprocedure)
     is distinct from '41a52323504a6d1882cd4e6785c2d0cd' then
    raise exception 's2163: the live security.ondemand_preview_v1 is not the definition this migration replaces';
  end if;
end $g$;

create or replace function security.ondemand_preview_v1(p_providers uuid[], p_steps text[])
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
-- s1795: what an on-demand run would do and cost, and what it goes past, per university and in total. Records nothing.
-- s2163 (release 122 §7): the action is what the start does with the open run (s2102 join or refuse, s2103 governed stop), read as the start reads it
declare
  v_days numeric := security.pipeline_num_v1('workflow.university.cadence_days', 7);
  v_ccap int := ceil(security.pipeline_num_v1('workflow.max_open_runs_per_country', 3))::int;
  v_batch numeric := security.pipeline_num_v1('fetch.batch_per_tick', 10);
  v_odbatch numeric := security.pipeline_num_v1('ondemand.fetch_batch_per_tick', 50);
  v_cmax numeric := security.pipeline_num_v1('fetch.daily_firecrawl_credits_max', 1000);
  v_cpp numeric := security.pipeline_num_v1('ondemand.firecrawl_credits_per_page', 1);
  v_spp numeric := security.pipeline_num_v1('ondemand.container_seconds_per_page', 6);
  v_upp numeric := security.pipeline_num_v1('ondemand.ai_usd_per_page', 0);
  v_fetch boolean := 'fetch' = any(p_steps); v_read boolean := 'read' = any(p_steps);
  v_stage text[] := array_remove(coalesce(p_steps, '{}'::text[]), 'currency_validator');
  v_all boolean;
  v_used numeric; v_unis jsonb;
begin
  v_all := v_stage = (select array_remove(security.ondemand_steps_v1(null), 'currency_validator'));
  select coalesce(sum(c.credits_used), 0) into v_used from pipeline.ondemand_crawls c
   where c.page_url is not null and c.created_at >= date_trunc('day', now() at time zone 'Australia/Sydney') at time zone 'Australia/Sydney';
  with u0 as (
    select p.id, p.display_name, p.country_id, rc.iso_alpha2 country,
           exists (select 1 from pipeline.mapping_module_state m where m.provider_id = p.id and m.active_version is not null) module_active,
           (select count(*) from catalogue.courses c where c.provider_id = p.id and c.lifecycle_status = 'active' and c.open_to_international) courses,
           (select count(distinct l.course_id) from catalogue.course_links l join catalogue.courses c on c.id = l.course_id
             where c.provider_id = p.id and c.lifecycle_status = 'active' and l.status = 'active' and l.link_type in ('official_course', 'official')) linked,
           (select coalesce(jsonb_object_agg(f.state, f.n), '{}'::jsonb) from (select f.state, count(*) n from pipeline.university_fetch_plans f where f.provider_id = p.id group by f.state) f) plans,
           (select count(*) from pipeline.university_fetch_plans f where f.provider_id = p.id and f.state = 'planned') to_capture,
           (select count(*) from pipeline.university_fetch_plans f where f.provider_id = p.id and f.kind = 'course' and f.state <> 'failed') to_read,
           -- s2163: the open run as the start reads it: not ended; the newest open on-demand run first (it is joined or refuses), else the newest open run
           (select r from pipeline.university_runs r
             where r.provider_id = p.id and not r.sandbox and r.state not in ('done', 'failed', 'refused') and r.ended_at is null
             order by coalesce(r.template_key is not null and jsonb_typeof(r.stage_state -> 'ondemand') = 'object', false) desc, r.started_at desc limit 1) orun,
           (select max(r.started_at) from pipeline.university_runs r where r.provider_id = p.id and not r.sandbox and r.template_key = 'university.standard') last_standard,
           (select count(*) from pipeline.university_runs r join catalogue.providers x on x.id = r.provider_id
             where not r.sandbox and x.country_id is not distinct from p.country_id and r.state not in ('done', 'failed', 'refused')) country_open,
           (select count(*) from pipeline.currency_notes n where n.provider_id = p.id and n.closed_at is null) open_notes
      from catalogue.providers p left join ref.countries rc on rc.id = p.country_id
     where p.id = any(p_providers)
  ),
  u1 as (
    select u0.*,
           (u0.orun).id is not null has_open,
           coalesce((u0.orun).template_key is not null and jsonb_typeof((u0.orun).stage_state -> 'ondemand') = 'object', false) od,
           case when jsonb_typeof((u0.orun).stage_state -> 'ondemand' -> 'steps') = 'array'
                then array(select jsonb_array_elements_text((u0.orun).stage_state -> 'ondemand' -> 'steps')) end od_steps,
           -- the run start's own test (s2103): an open run whose admission cycle is still running is never stopped
           exists (select 1 from pipeline.mdg_cycles y
                    where (y.id = case when pg_input_is_valid((u0.orun).stage_state ->> 'cycle', 'uuid') then ((u0.orun).stage_state ->> 'cycle')::uuid end
                           or y.requested_by = 'workflow:' || (u0.orun).id::text)
                      and y.state not in ('ended', 'held')) cycle_running
      from u0
  ),
  u as (
    select u1.*,
           case when (u1.orun).id is null then null
                else jsonb_build_object('run_id', (u1.orun).id, 'template', (u1.orun).template_key, 'state', (u1.orun).state, 'trigger', (u1.orun).trigger,
                                        'started_at', (u1.orun).started_at, 'on_demand', u1.od,
                                        'stage', (select coalesce(w.engine_kind, w.stage_kind) from pipeline.workflow_stages w
                                                   where w.template_key = (u1.orun).template_key and w.version = (u1.orun).template_version and w.seq = (u1.orun).stage_seq)) end open_run,
           case when not u1.has_open then 'starts a run'
                when u1.od and ((u1.od_steps is null and v_all) or (u1.od_steps is not null and not v_all and u1.od_steps @> v_stage and u1.od_steps <@ v_stage))
                  then 'joins the open run'
                when u1.od then 'refused: the open on-demand run runs other steps'
                when u1.cycle_running then 'refused: the open run has an admission cycle still running'
                else 'stops the open run and starts a run' end action
      from u1
  )
  select jsonb_agg(jsonb_build_object(
           'provider_id', u.id, 'name', u.display_name, 'country', u.country, 'module_active', u.module_active,
           'courses', u.courses, 'courses_with_official_link', u.linked, 'fetch_plans', u.plans, 'open_notes', u.open_notes,
           'action', u.action,
           'open_run', case when u.action = 'stops the open run and starts a run' then u.open_run || jsonb_build_object('stop', 'governed stop (SUPERSEDED)')
                            else u.open_run end,
           'last_standard_run_at', u.last_standard,
           'estimate', jsonb_build_object(
              'pages_to_capture', case when v_fetch then u.to_capture else 0 end,
              'firecrawl_credits_max', case when v_fetch then u.to_capture * v_cpp else 0 end,
              'container_items', case when v_read then u.to_read else 0 end,
              'container_minutes', case when v_read then round(u.to_read * v_spp / 60.0, 1) else 0 end,
              'ai_calls', case when v_read and v_upp > 0 then u.to_read else 0 end,
              'ai_usd', case when v_read then round(u.to_read * v_upp, 2) else 0 end),
           'overrides', jsonb_strip_nulls(jsonb_build_object(
              'cadence', case when u.open_run is null and u.last_standard > now() - make_interval(secs => v_days * 86400) -- fixed: seconds a day
                              then jsonb_build_object('setting', 'workflow.university.cadence_days', 'value', v_days, 'last_standard_run_at', u.last_standard) end,
              'open_run_cap', case when u.open_run is null and u.country_open >= v_ccap
                                   then jsonb_build_object('setting', 'workflow.max_open_runs_per_country', 'value', v_ccap, 'open_in_country', u.country_open) end,
              'fetch_batch_per_tick', case when v_fetch then jsonb_build_object('setting', 'fetch.batch_per_tick', 'from', v_batch, 'to', v_odbatch) end,
              'daily_firecrawl_credits', case when v_fetch then jsonb_build_object('setting', 'fetch.daily_firecrawl_credits_max', 'limit', v_cmax, 'used_today', v_used,
                                                                                   'effect', 'reported, not held') end,
              'queue_order', 'advanced first in each controller tick')),
           'notes', case when not u.module_active then 'No active module: the run plans and fetches, but reading and admission wait for an adapter.' end)
         order by u.display_name) into v_unis
    from u;
  return jsonb_build_object(
    'observed_at', now(), 'steps', to_jsonb(p_steps),
    'available_steps', to_jsonb(security.ondemand_steps_v1(null)),
    'universities', coalesce(v_unis, '[]'::jsonb),
    'totals', jsonb_build_object(
       'universities', jsonb_array_length(coalesce(v_unis, '[]'::jsonb)),
       'courses', (select coalesce(sum((x->>'courses')::int), 0) from jsonb_array_elements(v_unis) x),
       'pages_to_capture', (select coalesce(sum((x#>>'{estimate,pages_to_capture}')::numeric), 0) from jsonb_array_elements(v_unis) x),
       'firecrawl_credits_max', (select coalesce(sum((x#>>'{estimate,firecrawl_credits_max}')::numeric), 0) from jsonb_array_elements(v_unis) x),
       'container_items', (select coalesce(sum((x#>>'{estimate,container_items}')::numeric), 0) from jsonb_array_elements(v_unis) x),
       'container_minutes', (select coalesce(sum((x#>>'{estimate,container_minutes}')::numeric), 0) from jsonb_array_elements(v_unis) x),
       'ai_calls', (select coalesce(sum((x#>>'{estimate,ai_calls}')::numeric), 0) from jsonb_array_elements(v_unis) x),
       'ai_usd', (select coalesce(sum((x#>>'{estimate,ai_usd}')::numeric), 0) from jsonb_array_elements(v_unis) x),
       'joins', (select count(*) from jsonb_array_elements(v_unis) x where x->>'action' = 'joins the open run'),
       'stops', (select count(*) from jsonb_array_elements(v_unis) x where x->>'action' = 'stops the open run and starts a run'),
       'refused', (select count(*) from jsonb_array_elements(v_unis) x where x->>'action' like 'refused:%')),
    'credit_left', security.on_demand_credit_left_v1(),
    'will_not_do', jsonb_build_array(
       'Bypass robots.txt, a crawl delay or a challenge page',
       'Change Website v2 or Zoho v2 (G3)',
       'Change a manually locked value',
       'Admit a row without D74 proof and its quote on the page',
       'Skip Layer 4 for expanded titles or ambiguous matches',
       'Go past the account limits (Firecrawl plan, OpenRouter credit floor)',
       'Switch a mapping on (D56 stays a Platform Admin step or autoswitch)',
       'Relink, qualify a draft or run a brain playbook: not on demand in this release',
       'Read only some courses or one module: a run covers its whole university'));
end $function$;
comment on function security.ondemand_preview_v1(uuid[], text[]) is
  'CF-247 s1795, s2163: what an on-demand run would do and cost per university, and what the start does with the open run (join, refuse, or governed stop and start).';
revoke all on function security.ondemand_preview_v1(uuid[], text[]) from public, anon, authenticated;
