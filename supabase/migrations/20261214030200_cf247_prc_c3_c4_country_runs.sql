-- CF-247 PR-C items C3 and C4 (9 Dec 2026, S2-Build; COORD-20261209-023 and -025; PR-C approved by name by the Platform Admin 9 Dec 17:45 AEDT).
-- C3 (D1, PA-016): the country chain as template rows. C4 (D6, PA-017): the yearly rollover runbook as stage kinds. One file, because the
-- rolled-back dry run runs each file alone and C4's stages live in the same runner as C3's.
-- Every workflow run was a university run (pipeline.university_runs, provider_id required), and the stage kinds register_load and
-- discover_sources answered STAGE_KIND_NOT_BUILT. This adds country runs:
--   - pipeline.country_runs and pipeline.country_run_steps, advanced by the existing workflow dispatcher (security.workflow_dispatch_tick_v1
--     calls security.country_run_tick_v1 inside its own tick budget; no new cron job, G1);
--   - pipeline.country_template_stages: the ordered stages of a country template (workflow_templates rows with scope_kind 'country');
--   - pipeline.country_workflow_schedules: which country follows which country template (configuration rows, set with
--     security.country_workflow_schedule_set_v1; created empty). A schedule with a start month and day starts once a year from that date
--     (Melbourne time); without one it follows the template's cadence setting. security.country_run_start_v1 starts a run on demand.
--   - two templates (engine definitions, not catalogue values):
--       country.chain    = register_load -> discover_sources -> start_runs -> report
--       country.rollover = rollover_links -> rollover_calendars -> rollover_fee_lists -> report
-- Stage kinds (security.country_stage_v1), deterministic, existing routes only:
--   register_load      the country's active Layer 1 sources: each needs a completed run within its own ingestion cadence (else the setting
--                      country.register_fresh_days). A stale source that the automatic-ingestion conditions allow (verification passed, not
--                      stale, variance pass, no failed system run on the same hash) is queued with security.layer1_queue_system_run_v1 (the
--                      route the Layer 1 automatic ingestion calls; verified on live 9 Dec). Done when all are fresh; waits while runs are
--                      queued or running; HELD:NO_REGISTER_SOURCE or HELD:REGISTER_NOT_LOADED (with the reasons) otherwise.
--   discover_sources   HELD:SOURCE_FINDER_OFF when the country is not enabled in pipeline.source_find_countries; else done, with the active
--                      providers that have no active source counted as held (the finder works them on its own schedule).
--   start_runs         HELD:NO_FEE_PROFILE when the country has no pipeline.fee_country_profiles row; else starts the university.standard
--                      runs of the country's providers that have an active module, no open run and no run inside
--                      workflow.university.cadence_days, at most workflow.max_open_runs_per_country open at once.
--   rollover_links     runs security.link_rollover_tick_v1 (rule course_link_year_rollover_v1; $0); done when it sends nothing and has no
--                      call in flight.
--   rollover_calendars the country's providers with active courses and no approved, unwithdrawn calendar decision for the reporting year
--                      are held (listed); the calendar re-read itself stays with its own budgeted job (public.svc_calendar_refresh_v1).
--   rollover_fee_lists the country's providers with active courses and no active, applying fee schedule registration for the reporting year
--                      are held (listed), for configuration.
--   report             the run's steps.
-- A stage older than country.stage_max_age_hours is held STAGE_MAX_AGE. A held stage ends the run (state held, its reason kept).
-- Guards: the dispatcher's live body is md5-checked and its edit points must be found exactly once. G1: no new job. G2: every number is a
-- pipeline setting. G3: no consumer object. No spend beyond the existing routes' own limits. No catalogue value (no country, university or
-- date is written here; schedules are configuration rows). Nothing is dropped or deleted.
-- Replaces: security.workflow_dispatch_tick_v1 (prosrc md5 8d7c7703d1544346599dfe3b4a6aa9fb): it also advances country runs
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the new tables and the function replaces

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason) values
  ('pipeline', 'country.chain.cadence_days', 'Country chain: start again after', 'A country following country.chain without a start date starts a new run this many days after its last one.',
   'number', '7'::jsonb, 1, 90, 'days', 'Workflows', 'security.country_run_tick_v1 (template country.chain cadence)', 3700, 'CF-247 PR-C C3'),
  ('pipeline', 'country.stage_recheck_minutes', 'Country runs: look again after', 'A country run stage that is waiting is looked at again after this many minutes.',
   'number', '30'::jsonb, 5, 1440, 'minutes', 'Workflows', 'security.country_run_tick_v1', 3701, 'CF-247 PR-C C3'),
  ('pipeline', 'country.stage_max_age_hours', 'Country runs: hold a stage after', 'A country run stage still waiting after this many hours is held STAGE_MAX_AGE.',
   'number', '72'::jsonb, 1, 720, 'hours', 'Workflows', 'security.country_run_tick_v1', 3702, 'CF-247 PR-C C3'),
  ('pipeline', 'country.runs_per_tick', 'Country runs advanced per dispatcher tick', 'At most this many country runs are advanced in one tick of the workflow dispatcher (inside its time budget).',
   'number', '5'::jsonb, 1, 50, 'runs', 'Workflows', 'security.country_run_tick_v1', 3703, 'CF-247 PR-C C3'),
  ('pipeline', 'country.register_fresh_days', 'Country register: fresh within (default)', 'A Layer 1 source with no ingestion cadence of its own counts as loaded when its last completed run is within this many days.',
   'number', '30'::jsonb, 1, 365, 'days', 'Workflows', 'security.country_stage_v1 register_load', 3704, 'CF-247 PR-C C3'),
  ('pipeline', 'country.held_list_max', 'Country runs: providers listed per held stage', 'At most this many provider ids are listed in a stage''s held list (all are counted).',
   'number', '200'::jsonb, 10, 2000, 'providers', 'Workflows', 'security.country_stage_v1', 3705, 'CF-247 PR-C C3, C4')
on conflict (toolset_key, key) do nothing;

create table if not exists pipeline.country_template_stages (
  template_key text not null,
  version integer not null,
  seq integer not null check (seq > 0),
  stage_kind text not null check (stage_kind in ('register_load', 'discover_sources', 'start_runs', 'rollover_links', 'rollover_calendars', 'rollover_fee_lists', 'report')),
  config jsonb not null default '{}'::jsonb,
  is_on boolean not null default true,
  primary key (template_key, version, seq),
  foreign key (template_key, version) references pipeline.workflow_templates (template_key, version)
);
comment on table pipeline.country_template_stages is 'CF-247 PR-C C3 and C4: the ordered stages of a country template (pipeline.workflow_templates rows with scope_kind country): a stage kind from the engine''s country set, its config and on/off. Run by security.country_stage_v1.';
alter table pipeline.country_template_stages enable row level security;
revoke all on table pipeline.country_template_stages from public, anon, authenticated;

create table if not exists pipeline.country_workflow_schedules (
  country_id uuid not null references ref.countries (id),
  template_key text not null,
  active boolean not null default true,
  start_month integer check (start_month between 1 and 12),
  start_day integer check (start_day between 1 and 31),
  reason text not null check (btrim(reason) <> ''),
  updated_by uuid,
  updated_at timestamptz not null default now(),
  primary key (country_id, template_key),
  check ((start_month is null) = (start_day is null))
);
comment on table pipeline.country_workflow_schedules is 'CF-247 PR-C C3 and C4: which country follows which country template (configuration rows, set with security.country_workflow_schedule_set_v1). With a start month and day the run starts once a year from that date (Melbourne time); without them it follows the template''s cadence setting.';
alter table pipeline.country_workflow_schedules enable row level security;
revoke all on table pipeline.country_workflow_schedules from public, anon, authenticated;

create table if not exists pipeline.country_runs (
  id uuid primary key default gen_random_uuid(),
  country_id uuid not null references ref.countries (id),
  template_key text not null,
  template_version integer not null,
  trigger text not null check (trigger in ('scheduled', 'on_demand')),
  reason text not null,
  state text not null default 'running' check (state in ('running', 'done', 'held', 'failed')),
  stage_seq integer not null,
  stage_started_at timestamptz not null default now(),
  stage_state jsonb not null default '{}'::jsonb,
  held_reason text,
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  next_at timestamptz not null default now(),
  lease_until timestamptz,
  attempts integer not null default 0
);
comment on table pipeline.country_runs is 'CF-247 PR-C C3 and C4: one run of a country template for one country, advanced stage by stage by security.country_run_tick_v1 (from the workflow dispatcher). A held stage ends the run with its reason. Never deleted.';
create index if not exists country_runs_open_idx on pipeline.country_runs (next_at) where state = 'running';
create unique index if not exists country_runs_one_open_idx on pipeline.country_runs (country_id, template_key) where state = 'running';
alter table pipeline.country_runs enable row level security;
revoke all on table pipeline.country_runs from public, anon, authenticated;

create table if not exists pipeline.country_run_steps (
  id bigserial primary key,
  run_id uuid not null references pipeline.country_runs (id),
  seq integer not null,
  stage_kind text not null,
  status text not null check (status in ('done', 'wait', 'held')),
  reason text,
  n_held integer,
  detail jsonb not null default '{}'::jsonb,
  at timestamptz not null default now()
);
comment on table pipeline.country_run_steps is 'CF-247 PR-C C3 and C4: each answer a country run stage gave (done, wait or held, with its reason, held count and detail). Read by the report stage. Never deleted.';
create index if not exists country_run_steps_run_idx on pipeline.country_run_steps (run_id, id);
alter table pipeline.country_run_steps enable row level security;
revoke all on table pipeline.country_run_steps from public, anon, authenticated;

insert into pipeline.workflow_templates (template_key, version, scope_kind, state, cadence_setting, toolset_key, label, reason) values
  ('country.chain', 1, 'country', 'active', 'country.chain.cadence_days', 'pipeline', 'Country: register, sources, university runs, report', 'CF-247 PR-C C3 (D1, PA-016)'),
  ('country.rollover', 1, 'country', 'active', null, 'pipeline', 'Country: yearly rollover of links, calendars and fee lists', 'CF-247 PR-C C4 (D6, PA-017)')
on conflict do nothing;
insert into pipeline.country_template_stages (template_key, version, seq, stage_kind) values
  ('country.chain', 1, 1, 'register_load'), ('country.chain', 1, 2, 'discover_sources'), ('country.chain', 1, 3, 'start_runs'), ('country.chain', 1, 4, 'report'),
  ('country.rollover', 1, 1, 'rollover_links'), ('country.rollover', 1, 2, 'rollover_calendars'), ('country.rollover', 1, 3, 'rollover_fee_lists'), ('country.rollover', 1, 4, 'report')
on conflict do nothing;

-- a country follows a country template (the Platform Admin signed in, or a direct database session: configuration by COORD)
create or replace function security.country_workflow_schedule_set_v1(p_country_iso text, p_template text, p_active boolean, p_start_month integer, p_start_day integer, p_reason text)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare v_country uuid;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin required' using errcode = '42501'; end if;
  end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select c.id into v_country from ref.countries c where upper(c.iso_alpha2::text) = upper(btrim(p_country_iso));
  if v_country is null then raise exception 'INVALID_INPUT: unknown country %', p_country_iso using errcode = '22023'; end if;
  if not exists (select 1 from pipeline.workflow_templates t where t.template_key = p_template and t.scope_kind = 'country' and t.state = 'active') then
    raise exception 'INVALID_INPUT: no active country template %', p_template using errcode = '22023';
  end if;
  insert into pipeline.country_workflow_schedules as s (country_id, template_key, active, start_month, start_day, reason, updated_by, updated_at)
  values (v_country, p_template, coalesce(p_active, true), p_start_month, p_start_day, btrim(p_reason), auth.uid(), now())
  on conflict (country_id, template_key) do update set active = excluded.active, start_month = excluded.start_month, start_day = excluded.start_day,
    reason = excluded.reason, updated_by = excluded.updated_by, updated_at = excluded.updated_at;
  return (select to_jsonb(s) from pipeline.country_workflow_schedules s where s.country_id = v_country and s.template_key = p_template);
end $function$;
revoke all on function security.country_workflow_schedule_set_v1(text,text,boolean,integer,integer,text) from public,anon,authenticated,service_role;

-- start a country run now (the Platform Admin, the service, or a direct database session)
create or replace function security.country_run_start_v1(p_country_iso text, p_template text, p_reason text, p_trigger text default 'on_demand')
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare v_country uuid; v_ver int; v_seq int; v_id uuid;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if coalesce(auth.role(), '') <> 'service_role' and (auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6) then
      raise exception 'Platform Admin or the service required' using errcode = '42501';
    end if;
  end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select c.id into v_country from ref.countries c where upper(c.iso_alpha2::text) = upper(btrim(p_country_iso));
  if v_country is null then raise exception 'INVALID_INPUT: unknown country %', p_country_iso using errcode = '22023'; end if;
  select max(t.version) into v_ver from pipeline.workflow_templates t where t.template_key = p_template and t.scope_kind = 'country' and t.state = 'active';
  if v_ver is null then raise exception 'INVALID_INPUT: no active country template %', p_template using errcode = '22023'; end if;
  select min(s.seq) into v_seq from pipeline.country_template_stages s where (s.template_key, s.version) = (p_template, v_ver) and s.is_on;
  if v_seq is null then raise exception 'INVALID_INPUT: template % has no stage', p_template using errcode = '22023'; end if;
  if exists (select 1 from pipeline.country_runs r where r.country_id = v_country and r.template_key = p_template and r.state = 'running') then
    return jsonb_build_object('started', false, 'reason', 'a run of this template is open for this country');
  end if;
  insert into pipeline.country_runs (country_id, template_key, template_version, trigger, reason, stage_seq)
  values (v_country, p_template, v_ver, case when p_trigger = 'scheduled' then 'scheduled' else 'on_demand' end, btrim(p_reason), v_seq)
  returning id into v_id;
  return jsonb_build_object('started', true, 'run_id', v_id, 'template', p_template, 'version', v_ver);
end $function$;
revoke all on function security.country_run_start_v1(text,text,text,text) from public,anon,authenticated;
grant execute on function security.country_run_start_v1(text,text,text,text) to service_role;

-- the country stage kinds. Answers {status: done | wait | held, reason, n_held, detail}
create or replace function security.country_stage_v1(p_run uuid, p_kind text, p_config jsonb) returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare r pipeline.country_runs; v_iso text; v_year int; v_cap int; v_list int := ceil(security.pipeline_num_v1('country.held_list_max', 200))::int;
        q record; a jsonb; v_n int := 0; v_held int := 0; v_busy int := 0; v_fresh int := 0; v_total int := 0; v_queued int := 0;
        v_why jsonb := '{}'::jsonb; v_ids jsonb; v_out jsonb := '[]'::jsonb; v_open int; v_run uuid; v_reason text;
begin
  select * into r from pipeline.country_runs where id = p_run;
  if r.id is null then return jsonb_build_object('status', 'held', 'reason', 'UNKNOWN_RUN'); end if;
  select upper(c.iso_alpha2::text) into v_iso from ref.countries c where c.id = r.country_id;
  v_year := extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int;

  if p_kind = 'register_load' then
    for q in select o.source_id, o.verification_status, o.next_verification_at, o.variance_decision, o.last_source_hash,
                    exists (select 1 from pipeline.layer1_run_queue x where x.source_id = o.source_id and x.status = 'completed'
                              and x.completed_at > now() - make_interval(days => coalesce(o.ingestion_cadence_days, ceil(security.pipeline_num_v1('country.register_fresh_days', 30))::int))) fresh,
                    exists (select 1 from pipeline.layer1_run_queue x where x.source_id = o.source_id and x.status in ('queued', 'running')) busy,
                    exists (select 1 from pipeline.layer1_run_queue x where x.source_id = o.source_id and x.source_hash = o.last_source_hash
                              and x.status in ('failed', 'blocked') and x.requested_by = 'c0ffee00-0000-4000-8000-000000000150') failed_same
               from pipeline.layer1_source_operations o join pipeline.sources s on s.id = o.source_id
              where s.country_id = r.country_id and o.active and not o.paused loop
      v_total := v_total + 1;
      if q.fresh then v_fresh := v_fresh + 1; continue; end if;
      if q.busy then v_busy := v_busy + 1; continue; end if;
      v_reason := case when coalesce(q.verification_status, '') not in ('passed', 'warning') then 'verification not passed'
                       when q.next_verification_at is not null and q.next_verification_at <= now() then 'verification stale'
                       when q.variance_decision is distinct from 'pass' then 'variance ' || coalesce(q.variance_decision, 'unknown')
                       when q.failed_same then 'an automatic run already failed on this register copy' end;
      if v_reason is null then
        begin
          a := security.layer1_queue_system_run_v1(q.source_id, 'apply', 0, null, 'country run ' || p_run || ' register_load (CF-247 PR-C C3)');
          v_queued := v_queued + 1; v_busy := v_busy + 1; continue;
        exception when others then v_reason := 'queue refused: ' || left(sqlerrm, 80);
        end;
      end if;
      v_held := v_held + 1; v_why := jsonb_set(v_why, array[v_reason], to_jsonb(coalesce((v_why->>v_reason)::int, 0) + 1));
    end loop;
    a := jsonb_build_object('sources', v_total, 'fresh', v_fresh, 'running', v_busy, 'queued_now', v_queued, 'held_by_reason', v_why);
    if v_total = 0 then return jsonb_build_object('status', 'held', 'reason', 'HELD:NO_REGISTER_SOURCE', 'detail', a); end if;
    if v_fresh = v_total then return jsonb_build_object('status', 'done', 'detail', a); end if;
    if v_busy > 0 then return jsonb_build_object('status', 'wait', 'reason', 'register runs queued or running', 'n_held', v_held, 'detail', a); end if;
    return jsonb_build_object('status', 'held', 'reason', 'HELD:REGISTER_NOT_LOADED', 'n_held', v_held, 'detail', a);

  elsif p_kind = 'discover_sources' then
    if not exists (select 1 from pipeline.source_find_countries f where upper(f.country_code) = v_iso and f.enabled) then
      return jsonb_build_object('status', 'held', 'reason', 'HELD:SOURCE_FINDER_OFF', 'detail', jsonb_build_object('country', v_iso));
    end if;
    select count(*), coalesce(jsonb_agg(x.id) filter (where x.rn <= v_list), '[]'::jsonb) into v_held, v_ids
      from (select p.id, row_number() over (order by p.id) rn from catalogue.providers p
             where p.country_id = r.country_id and p.lifecycle_status = 'active'
               and not exists (select 1 from pipeline.sources s where s.provider_id = p.id and s.status = 'active')) x;
    return jsonb_build_object('status', 'done', 'n_held', v_held, 'detail', jsonb_build_object('providers_without_source', v_held, 'listed', v_ids));

  elsif p_kind = 'start_runs' then
    if not exists (select 1 from pipeline.fee_country_profiles f where upper(f.country_code) = v_iso) then
      return jsonb_build_object('status', 'held', 'reason', 'HELD:NO_FEE_PROFILE', 'detail', jsonb_build_object('country', v_iso));
    end if;
    if not exists (select 1 from pipeline.workflow_templates t where t.template_key = 'university.standard' and t.state = 'active') then
      return jsonb_build_object('status', 'held', 'reason', 'HELD:NO_UNIVERSITY_TEMPLATE');
    end if;
    v_cap := ceil(security.pipeline_num_v1('workflow.max_open_runs_per_country', 3))::int;
    for q in select s.provider_id from (select distinct m.provider_id from pipeline.mapping_module_state m where m.active_version is not null) s
               join catalogue.providers p on p.id = s.provider_id and p.country_id = r.country_id and p.lifecycle_status = 'active'
              where not exists (select 1 from pipeline.university_runs u where u.provider_id = s.provider_id and not u.sandbox and u.state not in ('done', 'failed', 'refused'))
                and not exists (select 1 from pipeline.university_runs u where u.provider_id = s.provider_id and not u.sandbox and u.template_key = 'university.standard'
                                  and u.started_at > now() - make_interval(days => ceil(security.pipeline_num_v1('workflow.university.cadence_days', 7))::int))
              order by md5(s.provider_id::text || to_char(now(), 'YYYYMMDD')) loop
      select count(*) into v_open from pipeline.university_runs u join catalogue.providers x on x.id = u.provider_id
       where not u.sandbox and x.country_id = r.country_id and u.state not in ('done', 'failed', 'refused');
      exit when v_open >= v_cap;
      begin
        a := security.university_run_start_v1(q.provider_id, 'country run ' || p_run || ' start_runs (CF-247 PR-C C3)');
        v_run := coalesce((a->>'run_id')::uuid, (a->>'run')::uuid, (a->>'id')::uuid);
        if v_run is not null then
          update pipeline.university_runs set trigger = 'scheduled' where id = v_run;
          perform security.workflow_attach_v1(v_run, 'university.standard', 'country run ' || p_run);
          v_n := v_n + 1;
        end if;
        v_out := v_out || jsonb_build_object('provider', q.provider_id, 'run', v_run);
      exception when others then
        v_held := v_held + 1; v_out := v_out || jsonb_build_object('provider', q.provider_id, 'refused', left(sqlerrm, 200));
      end;
    end loop;
    return jsonb_build_object('status', 'done', 'n_held', v_held, 'detail', jsonb_build_object('started', v_n, 'runs', v_out, 'open_cap', v_cap));

  elsif p_kind = 'rollover_links' then
    a := security.link_rollover_tick_v1();
    if a ? 'skipped' then return jsonb_build_object('status', 'wait', 'reason', 'link rollover busy', 'detail', a); end if;
    select count(*) into v_held from pipeline.link_rollover_checks k join catalogue.courses c on c.id = k.course_id
      join catalogue.providers p on p.id = c.provider_id where p.country_id = r.country_id and k.outcome = 'not_proved';
    if coalesce((a->>'items_sent')::int, 0) = 0 and not exists (select 1 from pipeline.link_rollover_requests x where x.status = 'sent') then
      return jsonb_build_object('status', 'done', 'n_held', v_held, 'detail', a || jsonb_build_object('country_not_proved', v_held));
    end if;
    return jsonb_build_object('status', 'wait', 'reason', 'link rollover calls in flight', 'detail', a);

  elsif p_kind = 'rollover_calendars' then
    select count(*), coalesce(jsonb_agg(x.id) filter (where x.rn <= v_list), '[]'::jsonb) into v_held, v_ids
      from (select p.id, row_number() over (order by p.id) rn from catalogue.providers p
             where p.country_id = r.country_id and p.lifecycle_status = 'active'
               and exists (select 1 from catalogue.courses c where c.provider_id = p.id and c.lifecycle_status = 'active')
               and not exists (select 1 from pipeline.calendar_qualify_decisions d where d.provider_id = p.id and d.verdict = 'approved'
                                 and d.edition_year = v_year and d.withdrawn_at is null)) x;
    return jsonb_build_object('status', 'done', 'n_held', v_held, 'reason', case when v_held > 0 then 'providers without an approved ' || v_year || ' calendar' end,
                              'detail', jsonb_build_object('year', v_year, 'providers_without_calendar', v_held, 'listed', v_ids, 'reread_route', 'public.svc_calendar_refresh_v1 (its own budgeted job)'));

  elsif p_kind = 'rollover_fee_lists' then
    select count(*), coalesce(jsonb_agg(x.id) filter (where x.rn <= v_list), '[]'::jsonb) into v_held, v_ids
      from (select p.id, row_number() over (order by p.id) rn from catalogue.providers p
             where p.country_id = r.country_id and p.lifecycle_status = 'active'
               and exists (select 1 from catalogue.courses c where c.provider_id = p.id and c.lifecycle_status = 'active')
               and not exists (select 1 from pipeline.fee_schedule_registrations g
                                 join catalogue.provider_registrations pr on pr.provider_id = p.id and pr.status = 'active'
                                  and lower(pr.registration_scheme) = 'cricos' and upper(btrim(pr.registration_code)) = g.provider_cricos
                                where g.fee_year = v_year and g.state = 'active' and not g.capture_only)) x;
    return jsonb_build_object('status', 'done', 'n_held', v_held, 'reason', case when v_held > 0 then 'providers without an active ' || v_year || ' fee list registration' end,
                              'detail', jsonb_build_object('year', v_year, 'providers_without_fee_list', v_held, 'listed', v_ids));

  elsif p_kind = 'report' then
    return jsonb_build_object('status', 'done', 'detail', (select coalesce(jsonb_agg(jsonb_build_object('seq', s.seq, 'stage', s.stage_kind, 'status', s.status, 'reason', s.reason,
                                                                                                        'n_held', s.n_held, 'at', s.at) order by s.id), '[]'::jsonb)
                                                              from pipeline.country_run_steps s where s.run_id = p_run and s.status <> 'wait'));
  end if;
  return jsonb_build_object('status', 'held', 'reason', 'STAGE_KIND_NOT_BUILT: ' || coalesce(p_kind, ''));
end $function$;
revoke all on function security.country_stage_v1(uuid,text,jsonb) from public,anon,authenticated,service_role;

-- start due scheduled country runs, then advance open ones (called by the workflow dispatcher inside its tick budget)
create or replace function security.country_run_tick_v1(p_seconds numeric) returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare t0 timestamptz := clock_timestamp(); s record; r record; st pipeline.country_template_stages; a jsonb; v_started jsonb := '[]'::jsonb; v_adv jsonb := '[]'::jsonb;
        v_next int; v_today date := (now() at time zone 'Australia/Melbourne')::date; v_due boolean; v_iso text;
begin
  if not pg_try_advisory_xact_lock(hashtext('cf247 country runs')) then return jsonb_build_object('skipped', 'another firing is running'); end if;  -- fixed: one tick at a time
  -- 1 due schedules
  for s in select w.*, t.cadence_setting from pipeline.country_workflow_schedules w
             join pipeline.workflow_templates t on t.template_key = w.template_key and t.scope_kind = 'country' and t.state = 'active'
            where w.active and not exists (select 1 from pipeline.country_runs x where x.country_id = w.country_id and x.template_key = w.template_key and x.state = 'running')
            group by w.country_id, w.template_key, w.active, w.start_month, w.start_day, w.reason, w.updated_by, w.updated_at, t.cadence_setting loop
    if s.start_month is not null then
      v_due := v_today >= make_date(extract(year from v_today)::int, s.start_month, least(s.start_day, extract(day from (make_date(extract(year from v_today)::int, s.start_month, 1) + interval '1 month - 1 day'))::int))
               and not exists (select 1 from pipeline.country_runs x where x.country_id = s.country_id and x.template_key = s.template_key
                                 and (x.started_at at time zone 'Australia/Melbourne')::date >= date_trunc('year', v_today)::date);
    else
      v_due := s.cadence_setting is not null and not exists (select 1 from pipeline.country_runs x where x.country_id = s.country_id and x.template_key = s.template_key
                                 and x.started_at > now() - make_interval(days => ceil(security.pipeline_num_v1(s.cadence_setting, 7))::int));
    end if;
    continue when not v_due;
    select upper(c.iso_alpha2::text) into v_iso from ref.countries c where c.id = s.country_id;
    begin
      a := security.country_run_start_v1(v_iso, s.template_key, 'scheduled (' || s.reason || ')', 'scheduled');
      v_started := v_started || a;
    exception when others then v_started := v_started || jsonb_build_object('country', v_iso, 'template', s.template_key, 'refused', left(sqlerrm, 200));
    end;
  end loop;
  -- 2 open runs
  for r in select x.* from pipeline.country_runs x where x.state = 'running' and x.next_at <= now() and (x.lease_until is null or x.lease_until < now())
            order by x.next_at, x.id limit ceil(security.pipeline_num_v1('country.runs_per_tick', 5))::int loop
    exit when extract(epoch from clock_timestamp() - t0) >= greatest(coalesce(p_seconds, 0), 0);
    update pipeline.country_runs set lease_until = now() + interval '10 minutes', attempts = attempts + 1 where id = r.id;  -- fixed: lease while one stage runs
    select * into st from pipeline.country_template_stages c where (c.template_key, c.version, c.seq) = (r.template_key, r.template_version, r.stage_seq);
    if st.seq is null then
      update pipeline.country_runs set state = 'done', ended_at = now(), lease_until = null where id = r.id;
      v_adv := v_adv || jsonb_build_object('run', r.id, 'state', 'done'); continue;
    end if;
    if not st.is_on then
      a := jsonb_build_object('status', 'done', 'reason', 'stage switched off');
    elsif now() - r.stage_started_at > make_interval(hours => ceil(security.pipeline_num_v1('country.stage_max_age_hours', 72))::int) then
      a := jsonb_build_object('status', 'held', 'reason', 'STAGE_MAX_AGE');
    else
      begin
        a := security.country_stage_v1(r.id, st.stage_kind, st.config);
      exception when others then a := jsonb_build_object('status', 'held', 'reason', 'STAGE_ERROR: ' || left(sqlerrm, 200));
      end;
    end if;
    insert into pipeline.country_run_steps (run_id, seq, stage_kind, status, reason, n_held, detail)
    values (r.id, st.seq, st.stage_kind, coalesce(a->>'status', 'held'), a->>'reason', nullif(a->>'n_held', '')::int, coalesce(a->'detail', '{}'::jsonb));
    if a->>'status' = 'done' then
      select min(c.seq) into v_next from pipeline.country_template_stages c where (c.template_key, c.version) = (r.template_key, r.template_version) and c.seq > st.seq;
      if v_next is null then
        update pipeline.country_runs set state = 'done', ended_at = now(), lease_until = null where id = r.id;
      else
        update pipeline.country_runs set stage_seq = v_next, stage_started_at = now(), next_at = now(), lease_until = null where id = r.id;
      end if;
    elsif a->>'status' = 'wait' then
      update pipeline.country_runs set next_at = now() + make_interval(mins => ceil(security.pipeline_num_v1('country.stage_recheck_minutes', 30))::int), lease_until = null where id = r.id;
    else
      update pipeline.country_runs set state = 'held', held_reason = coalesce(a->>'reason', 'held'), ended_at = now(), lease_until = null where id = r.id;
    end if;
    v_adv := v_adv || jsonb_build_object('run', r.id, 'stage', st.stage_kind, 'status', a->>'status', 'reason', a->>'reason');
  end loop;
  return jsonb_build_object('started', v_started, 'advanced', v_adv);
end $function$;
revoke all on function security.country_run_tick_v1(numeric) from public,anon,authenticated,service_role;

do $do$
declare
  v_def text; i int;
  olds text[] := array[
    $o$r record; v_out jsonb := '[]'::jsonb; v_cur jsonb; v_od jsonb;$o$,
    $o$  return jsonb_build_object('ok', true, 'advanced', v_out, 'currency', v_cur, 'ondemand', v_od, 'seconds', round(extract(epoch from clock_timestamp() - t0)::numeric, 1));$o$];
  news text[] := array[
    $n$r record; v_out jsonb := '[]'::jsonb; v_cur jsonb; v_od jsonb; v_cty jsonb;$n$,
    $n$  -- PR-C C3 and C4: country runs, inside what is left of the tick budget; their failure never stops the dispatcher
  if extract(epoch from clock_timestamp() - t0) < v_max then
    begin
      v_cty := security.country_run_tick_v1(v_max - extract(epoch from clock_timestamp() - t0));
    exception when others then
      v_cty := jsonb_build_object('error', left(sqlerrm, 200));
    end;
  end if;
  return jsonb_build_object('ok', true, 'advanced', v_out, 'currency', v_cur, 'ondemand', v_od, 'country', v_cty, 'seconds', round(extract(epoch from clock_timestamp() - t0)::numeric, 1));$n$];
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.workflow_dispatch_tick_v1()'::regprocedure) <> '8d7c7703d1544346599dfe3b4a6aa9fb' then
    raise exception 'C3: security.workflow_dispatch_tick_v1 is not the expected live body';
  end if;
  v_def := pg_get_functiondef('security.workflow_dispatch_tick_v1()'::regprocedure);
  for i in 1 .. array_length(olds, 1) loop
    if (length(v_def) - length(replace(v_def, olds[i], ''))) / length(olds[i]) <> 1 then
      raise exception 'C3: edit point % of workflow_dispatch_tick_v1 is not found exactly once', i;
    end if;
    v_def := replace(v_def, olds[i], news[i]);
  end loop;
  execute v_def;
  if position('security.country_run_tick_v1(' in (select prosrc from pg_proc where oid = 'security.workflow_dispatch_tick_v1()'::regprocedure)) = 0 then
    raise exception 'C3: edit not applied';
  end if;
end
$do$;
