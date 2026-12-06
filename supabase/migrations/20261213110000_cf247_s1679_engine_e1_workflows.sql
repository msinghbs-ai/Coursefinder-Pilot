-- CF-247 s1679 (S2-Build, 6 Dec 2026; D61 "engine once, everything else is configuration", D62, COORD-20261206-220, -222, -226): engine release E1.
--   Workflows are data. A template lists stages (a fixed set of engine kinds), a run is a template instance for one scope, and one dispatcher
--   advances every open run by reading its template. Admin design docs/platform/2026-12-06-D61-D62-ENGINE-DESIGN.md (v0.1 admin #1652; v0.2 D63).
--   (a) Tables: pipeline.workflow_templates, pipeline.workflow_stages, pipeline.module_registry (fees and intakes seeded), pipeline.recovery_rules
--       (filled in E2). pipeline.university_runs is generalised (COORD-226 answer 1): template, scope, stage, next_at, lease, attempts, sandbox.
--       pipeline.university_fetch_plans gains crawl_id (the capture that fetched the row).
--   (b) Stage kinds, one engine function security.workflow_stage_v1(run, kind, config) (fixed set; a new kind is a release):
--       plan     the run's plan gate (security.university_run_plan_gate_v1) until it passes;
--       fetch    the run's planned rows, once each, through security.ondemand_page_capture_v2 (direct read first), at most
--                fetch.batch_per_tick per tick, held at the day's Firecrawl credit cap fetch.daily_firecrawl_credits_max (Tier 2 gate);
--       read     one controller cycle for the university over its stored pages (security.mdg_cycle_start_v1, the run's build), once no other
--                cycle holds it;
--       admit    drives that cycle as the daily cycle does: admit when the reads are done, then step until ended (D57, C23 stop rules);
--       validate the cycle's C23 read-back (security.mdg_cycle_c23_readback_v1);
--       publish  the cycle's revision recheck (security.mdg_cycle_revision_recheck_v1);
--       report   the steps rolled into university_runs.report; the run is done.
--   (c) Jobs, both rollup targets (no new cron job; G1 catalogued):
--       workflow-dispatch  every 2 minutes: security.workflow_dispatch_tick_v1, inside workflow.dispatch_tick_seconds_max;
--       workflow-start     hourly: security.workflow_start_tick_v1 opens a run per university with an active module when its last run is older
--                          than workflow.university.cadence_days (7), at most workflow.max_open_runs_per_country (3) open, staggered by the
--                          university id (COORD-226 answer 2).
--   mdg-daily-cycle stays until two universities have run end to end and the reconciler (E2) is live (COORD-226 answer 3).
-- Replaces: nothing (new engine; the university run's plan steps are reused as they are).
-- Retires: nothing yet (mdg-daily-cycle retires in the E2 change, Decision 260).
-- New tables, columns, functions, settings, two rollup targets and their catalogue rows. No cron job. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.university_run_plan_gate_v1(uuid)'::regprocedure)) not like '1da83eb7%' then raise exception 's1679 pre-check: plan gate'; end if;
  if md5(pg_get_functiondef('security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure)) not like '7724765b%' then raise exception 's1679 pre-check: cycle start'; end if;
  if md5(pg_get_functiondef('security.mdg_cycle_admit_v1(uuid)'::regprocedure)) not like 'd253da6f%' then raise exception 's1679 pre-check: cycle admit'; end if;
  if md5(pg_get_functiondef('security.mdg_cycle_step_v1(uuid)'::regprocedure)) not like '7868419c%' then raise exception 's1679 pre-check: cycle step'; end if;
  if md5(pg_get_functiondef('security.university_run_start_v1(uuid,text)'::regprocedure)) not like '938f7cee%' then raise exception 's1679 pre-check: run start'; end if;
  if md5(pg_get_functiondef('security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure)) not like 'a7a05a5d%' then raise exception 's1679 pre-check: capture v2'; end if;
end $pre$;

-- (a) tables
create table if not exists pipeline.workflow_templates (
  template_key text not null,
  version int not null,
  scope_kind text not null check (scope_kind in ('country', 'university', 'source')),
  state text not null default 'draft' check (state in ('draft', 'active', 'retired')),
  cadence_setting text,
  toolset_key text not null default 'pipeline',
  label text not null,
  reason text not null,
  created_at timestamptz not null default now(),
  primary key (template_key, version));
comment on table pipeline.workflow_templates is 'CF-247 s1679 (D61): a workflow template version for one scope kind; its ordered stages are in workflow_stages; a run is a template instance (university_runs)';

create table if not exists pipeline.workflow_stages (
  template_key text not null,
  version int not null,
  seq int not null,
  stage_kind text not null check (stage_kind in ('discover_sources', 'register_load', 'site_map', 'plan', 'fetch', 'read', 'admit', 'validate', 'publish', 'report')),
  config jsonb not null default '{}'::jsonb,
  toolset_key text not null default 'pipeline',
  is_on boolean not null default true,
  max_age interval,
  primary key (template_key, version, seq),
  foreign key (template_key, version) references pipeline.workflow_templates (template_key, version));
comment on table pipeline.workflow_stages is 'CF-247 s1679 (D61): the ordered stages of a workflow template version: a stage kind from the engine''s fixed set, its config, toolset, on/off and the dead-man age (D62)';

create table if not exists pipeline.module_registry (
  module text primary key,
  label text not null,
  fields jsonb not null default '[]'::jsonb,
  compare_kind text not null check (compare_kind in ('amount_basis', 'date_calendar', 'band_compare', 'matrix_compare', 'text_supported', 'link_identity', 'component_compare')),
  admit_target jsonb not null default '{}'::jsonb,
  qualify jsonb not null default '{}'::jsonb,
  reader_route text,
  state text not null default 'active' check (state in ('draft', 'active', 'retired')),
  reason text not null,
  updated_at timestamptz not null default now());
comment on table pipeline.module_registry is 'CF-247 s1679 (D61): a reader module as data: its fields, compare kind, admit target (what a pass writes and the receipt the validator judges) and qualify thresholds';

create table if not exists pipeline.recovery_rules (
  rule_key text primary key,
  symptom text not null,
  detect jsonb not null default '{}'::jsonb,
  action_kind text not null check (action_kind in ('re_step', 'settle_clean', 'release_lease', 'cut_batch', 'retry_deploy_check', 'request_refresh', 'raise_flag')),
  action jsonb not null default '{}'::jsonb,
  max_attempts int not null default 3,
  is_on boolean not null default true,
  reason text not null,
  updated_at timestamptz not null default now());
comment on table pipeline.recovery_rules is 'CF-247 s1679 (D62): the reconciler''s rules: a symptom, how it is detected, the recovery action kind and its limits (rows added in E2)';

alter table pipeline.university_runs add column if not exists template_key text;
alter table pipeline.university_runs add column if not exists template_version int;
alter table pipeline.university_runs add column if not exists scope_kind text not null default 'university';
alter table pipeline.university_runs add column if not exists scope_id uuid;
alter table pipeline.university_runs add column if not exists stage_seq int;
alter table pipeline.university_runs add column if not exists next_at timestamptz;
alter table pipeline.university_runs add column if not exists lease_until timestamptz;
alter table pipeline.university_runs add column if not exists attempts int not null default 0;
alter table pipeline.university_runs add column if not exists sandbox boolean not null default false;
alter table pipeline.university_runs add column if not exists stage_state jsonb not null default '{}'::jsonb;
comment on column pipeline.university_runs.template_key is 'CF-247 s1679 (D61): the workflow template this run follows (null: a run started before the engine); with template_version, stage_seq, next_at and lease_until the dispatcher advances it';
comment on column pipeline.university_runs.stage_state is 'CF-247 s1679: what the current workflow stage keeps between ticks (for example the controller cycle it started)';
create index if not exists university_runs_open_idx on pipeline.university_runs (next_at) where template_key is not null and state not in ('done', 'failed', 'refused');
alter table pipeline.university_fetch_plans add column if not exists crawl_id uuid;
comment on column pipeline.university_fetch_plans.crawl_id is 'CF-247 s1679: the page capture (pipeline.ondemand_crawls) that fetched this plan row in a workflow fetch stage';

-- seeds
insert into pipeline.workflow_templates (template_key, version, scope_kind, state, cadence_setting, label, reason)
values ('university.standard', 1, 'university', 'active', 'workflow.university.cadence_days', 'University: plan, fetch, read, admit, validate, publish, report',
        'CF-247 s1679 (D59, D61): one university''s run from its plan to published values')
on conflict do nothing;
insert into pipeline.workflow_stages (template_key, version, seq, stage_kind, config, max_age) values
  ('university.standard', 1, 1, 'plan', '{}'::jsonb, interval '2 hours'),
  ('university.standard', 1, 2, 'fetch', '{"read": "direct_first"}'::jsonb, interval '6 hours'),
  ('university.standard', 1, 3, 'read', '{}'::jsonb, interval '2 hours'),
  ('university.standard', 1, 4, 'admit', '{}'::jsonb, interval '12 hours'),
  ('university.standard', 1, 5, 'validate', '{}'::jsonb, interval '1 hour'),
  ('university.standard', 1, 6, 'publish', '{}'::jsonb, interval '1 hour'),
  ('university.standard', 1, 7, 'report', '{}'::jsonb, interval '1 hour')
on conflict do nothing;
insert into pipeline.module_registry (module, label, fields, compare_kind, admit_target, qualify, reader_route, reason) values
  ('fees', 'Tuition fees', '["annual_fee", "total_fee", "fee_year", "currency", "basis"]'::jsonb, 'amount_basis',
   '{"table": "catalogue.course_fees", "receipt": "pilot_write_v1", "domain": "fees"}'::jsonb,
   '{"agreement_setting": "mapping.qualify_min_agreement", "coverage_setting": "mapping.qualify_min_coverage"}'::jsonb, 'fields-v1',
   'CF-247 s1679: the fees module as it runs today (qualify_v2 basis-aware fees, C44, C77)'),
  ('intakes', 'Intakes', '["intake_month", "intake_date", "intake_year"]'::jsonb, 'date_calendar',
   '{"table": "catalogue.course_intakes", "receipt": "pilot_write_v1", "domain": "intakes"}'::jsonb,
   '{"agreement_setting": "mapping.qualify_min_agreement", "coverage_setting": "mapping.qualify_min_coverage"}'::jsonb, 'fields-v1',
   'CF-247 s1679: the intakes module as it runs today (Rule B, calendar)')
on conflict do nothing;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'workflow.university.cadence_days', 'Workflows: days between a university''s runs',
   'workflow-start opens a new run for a university when its last run is older than this.', 'number', to_jsonb(7), 1, 90, 'days', 1130, 'Job sizes',
   'security.workflow_start_tick_v1, job workflow-start (s1679)', 'CF-247 s1679 (COORD-20261206-226)'),
  ('pipeline', 'workflow.max_open_runs_per_country', 'Workflows: open university runs per country',
   'workflow-start opens no new run in a country while this many are open.', 'number', to_jsonb(3), 0, 50, 'runs', 1131, 'Job sizes',
   'security.workflow_start_tick_v1, job workflow-start (s1679)', 'CF-247 s1679 (COORD-20261206-226)'),
  ('pipeline', 'workflow.dispatch_tick_seconds_max', 'Workflows: time a dispatcher firing may spend',
   'A workflow-dispatch firing advances another run only while it has spent less than this. Keep it well below the two-minute cron limit.', 'number', to_jsonb(60), 10, 110, 'seconds', 1132, 'Job sizes',
   'security.workflow_dispatch_tick_v1, job workflow-dispatch (s1679)', 'CF-247 s1679 (D62 time budgets)'),
  ('pipeline', 'workflow.lease_minutes', 'Workflows: lease on a run being advanced',
   'A run is leased while a stage runs, so two firings never advance it at once; a lease that outlives this is free again.', 'number', to_jsonb(10), 2, 60, 'minutes', 1133, 'Job sizes',
   'security.workflow_dispatch_tick_v1 (s1679)', 'CF-247 s1679'),
  ('pipeline', 'workflow.wait_minutes', 'Workflows: wait before a waiting stage is tried again',
   'A stage that is waiting (captures or reads still running) is tried again after this.', 'number', to_jsonb(5), 1, 120, 'minutes', 1134, 'Job sizes',
   'security.workflow_dispatch_tick_v1 (s1679)', 'CF-247 s1679'),
  ('pipeline', 'fetch.batch_per_tick', 'Workflows: page captures a fetch stage starts per firing',
   'A fetch stage starts at most this many captures of a run per dispatcher firing (each a direct read first).', 'number', to_jsonb(10), 1, 100, 'pages', 1135, 'Job sizes',
   'security.workflow_stage_v1 fetch (s1679)', 'CF-247 s1679'),
  ('pipeline', 'fetch.daily_firecrawl_credits_max', 'Workflows: Firecrawl credits page captures may use in a day',
   'The Tier 2 gate: a fetch stage holds (HELD:BUDGET_GATE) once today''s page captures have used this many Firecrawl credits. Set it to the credits the US$5.00 a day cap buys.', 'number', to_jsonb(1000), 0, 100000, 'credits', 1136, 'Job sizes',
   'security.workflow_stage_v1 fetch (s1679)', 'CF-247 s1679 (Authority Charter 2: US$5.00 a day)')
on conflict do nothing;

-- (b) the stage kinds
create or replace function security.workflow_stage_v1(p_run uuid, p_kind text, p_config jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1679 (D61): the engine's stage kinds. Answers {status: done | wait | held, reason, n_in, n_out, n_unchanged, n_held, credits, detail, state}.
declare r pipeline.university_runs%rowtype; a jsonb; v_cycle uuid; v_state text; v_n int := 0; v_out int := 0; v_held int := 0; v_unch int := 0;
        v_cap int; v_credits numeric; q record; v_res jsonb; v_why jsonb := '{}'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into r from pipeline.university_runs where id = p_run;
  if r.id is null then return jsonb_build_object('status', 'held', 'reason', 'UNKNOWN_RUN'); end if;
  if p_kind = 'plan' then
    a := security.university_run_plan_gate_v1(p_run);
    if coalesce((a->>'waiting')::boolean, false) then return jsonb_build_object('status', 'wait', 'reason', 'site map running', 'detail', a); end if;
    -- the gate records its own plan step (no_step) and closes a run below the minimum
    if coalesce((a->>'passed')::boolean, false) then
      return jsonb_build_object('status', 'done', 'no_step', true, 'n_in', a->'linked_courses', 'n_out', a->'planned_courses', 'detail', a);
    end if;
    return jsonb_build_object('status', 'held', 'no_step', true, 'reason', 'PLAN_GATE_BELOW', 'detail', a);
  elsif p_kind = 'fetch' then
    -- settle the captures already started
    for q in select f.id, c.state, c.refused, c.pages_stored, p.evidence_id, p.sha256, f.last_sha256 from pipeline.university_fetch_plans f
               join pipeline.ondemand_crawls c on c.id = f.crawl_id
               left join lateral (select x.evidence_id, x.sha256 from pipeline.ondemand_crawl_pages x where x.crawl_id = c.id order by x.stored_at desc limit 1) p on true
              where f.provider_id = r.provider_id and f.state = 'planned' and f.crawl_id is not null and c.state not in ('starting', 'running') loop
      if q.pages_stored > 0 then
        update pipeline.university_fetch_plans set state = case when q.sha256 = q.last_sha256 then 'unchanged' else 'fetched' end, evidence_id = q.evidence_id,
               last_sha256 = q.sha256, last_fetched_at = now(), updated_at = now() where id = q.id;
        if q.sha256 = q.last_sha256 then v_unch := v_unch + 1; else v_out := v_out + 1; end if;
      elsif q.refused like 'HELD:%' or q.refused like 'spend %' then
        update pipeline.university_fetch_plans set crawl_id = null, updated_at = now() where id = q.id;  -- held before reading: planned again
      else
        update pipeline.university_fetch_plans set state = 'failed', updated_at = now() where id = q.id;
        v_held := v_held + 1; v_why := v_why || jsonb_build_object(coalesce(left(q.refused, 60), 'failed'), coalesce((v_why->>coalesce(left(q.refused, 60), 'failed'))::int, 0) + 1);
      end if;
    end loop;
    -- the Tier 2 gate: today's page-capture Firecrawl credits
    select coalesce(sum(c.credits_used), 0) into v_credits from pipeline.ondemand_crawls c
     where c.page_url is not null and c.created_at >= date_trunc('day', now() at time zone 'Australia/Sydney') at time zone 'Australia/Sydney';
    if v_credits >= security.pipeline_num_v1('fetch.daily_firecrawl_credits_max', 1000) then
      return jsonb_build_object('status', 'held', 'reason', 'HELD:BUDGET_GATE', 'credits', v_credits, 'n_out', v_out, 'n_unchanged', v_unch, 'n_held', v_held, 'held_by_reason', v_why);
    end if;
    v_cap := greatest(1, ceil(security.pipeline_num_v1('fetch.batch_per_tick', 10))::int);
    for q in select f.id, f.url from pipeline.university_fetch_plans f
              where f.provider_id = r.provider_id and f.state = 'planned' and f.crawl_id is null order by f.kind, f.id limit v_cap loop
      v_res := security.ondemand_page_capture_v2(r.provider_id, q.url, 'workflow run ' || p_run || ' fetch', 'claude_session', coalesce(p_config->>'read', 'direct_first'), null);
      update pipeline.university_fetch_plans set crawl_id = (v_res->>'crawl_id')::uuid, updated_at = now() where id = q.id;
      v_n := v_n + 1;
      exit when v_res->>'state' = 'refused' and coalesce(v_res->>'refused', '') like 'HELD:%';
    end loop;
    if exists (select 1 from pipeline.university_fetch_plans f where f.provider_id = r.provider_id and f.state = 'planned') then
      return jsonb_build_object('status', 'wait', 'reason', 'captures running or planned', 'n_in', v_n, 'n_out', v_out, 'n_unchanged', v_unch, 'n_held', v_held, 'held_by_reason', v_why);
    end if;
    return jsonb_build_object('status', 'done', 'n_in', v_n, 'n_out', v_out, 'n_unchanged', v_unch, 'n_held', v_held, 'held_by_reason', v_why,
                              'detail', (select jsonb_object_agg(state, n) from (select f.state, count(*) n from pipeline.university_fetch_plans f where f.provider_id = r.provider_id group by 1) s));
  elsif p_kind = 'read' then
    if exists (select 1 from pipeline.mdg_cycles y where r.provider_id = any (y.provider_ids) and y.state not in ('ended')) then
      return jsonb_build_object('status', 'wait', 'reason', 'another controller cycle holds this university');
    end if;
    begin
      a := security.mdg_cycle_start_v1(array[r.provider_id], 'workflow run ' || p_run || ' read (s1679, D61)', 'fields-v1@' || r.build, null);
    exception when others then
      return jsonb_build_object('status', 'held', 'reason', 'READ_START_REFUSED: ' || left(sqlerrm, 200));
    end;
    v_cycle := (a->>'cycle')::uuid;
    update pipeline.mdg_cycles set requested_by = 'workflow:' || p_run where id = v_cycle;
    return jsonb_build_object('status', 'done', 'state', jsonb_build_object('cycle', v_cycle), 'detail', a);
  elsif p_kind in ('admit', 'validate', 'publish') then
    v_cycle := (r.stage_state->>'cycle')::uuid;
    if v_cycle is null then return jsonb_build_object('status', 'held', 'reason', 'NO_CYCLE'); end if;
    select y.state into v_state from pipeline.mdg_cycles y where y.id = v_cycle;
    if p_kind = 'admit' then
      if v_state = 'reading' then a := security.mdg_cycle_admit_v1(v_cycle); return jsonb_build_object('status', 'wait', 'reason', 'admitting', 'detail', a);
      elsif v_state = 'admitted' then a := security.mdg_cycle_step_v1(v_cycle); return jsonb_build_object('status', 'wait', 'reason', 'stepping', 'detail', a);
      elsif v_state = 'ended' then return jsonb_build_object('status', 'done', 'detail', (select y.report from pipeline.mdg_cycles y where y.id = v_cycle));
      else return jsonb_build_object('status', 'wait', 'reason', 'cycle ' || coalesce(v_state, 'missing')); end if;
    elsif p_kind = 'validate' then
      a := security.mdg_cycle_c23_readback_v1(v_cycle);
      return jsonb_build_object('status', 'done', 'detail', a);
    else
      a := security.mdg_cycle_revision_recheck_v1(v_cycle);
      return jsonb_build_object('status', 'done', 'detail', a);
    end if;
  elsif p_kind = 'report' then
    return jsonb_build_object('status', 'done', 'detail', (select jsonb_agg(jsonb_build_object('step', s.step, 'module', s.module, 'n_in', s.n_in, 'n_out', s.n_out, 'n_unchanged', s.n_unchanged,
                                                                                         'n_held', s.n_held, 'held_by_reason', s.held_by_reason, 'credits', s.credits, 'at', s.at) order by s.id)
                                                            from pipeline.university_run_steps s where s.run_id = p_run));
  end if;
  return jsonb_build_object('status', 'held', 'reason', 'STAGE_KIND_NOT_BUILT: ' || p_kind);
end $function$;
comment on function security.workflow_stage_v1(uuid, text, jsonb) is 'CF-247 s1679 (D61): the engine''s stage kinds (plan, fetch, read, admit, validate, publish, report) run for one workflow run';
revoke all on function security.workflow_stage_v1(uuid, text, jsonb) from public, anon, authenticated, service_role;

-- one run advanced by one stage; the dispatcher calls it
create or replace function security.workflow_advance_v1(p_run uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r pipeline.university_runs%rowtype; s pipeline.workflow_stages%rowtype; a jsonb; v_step text; v_next int; v_wait int := ceil(security.pipeline_num_v1('workflow.wait_minutes', 5))::int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  update pipeline.university_runs set lease_until = now() + make_interval(mins => ceil(security.pipeline_num_v1('workflow.lease_minutes', 10))::int), attempts = attempts + 1
   where id = p_run and template_key is not null and state not in ('done', 'failed', 'refused') and (lease_until is null or lease_until < now())
  returning * into r;
  if r.id is null then return jsonb_build_object('run', p_run, 'skipped', 'leased, closed or not a workflow run'); end if;
  select * into s from pipeline.workflow_stages w where w.template_key = r.template_key and w.version = r.template_version and w.is_on and w.seq >= coalesce(r.stage_seq, 1)
   order by w.seq limit 1;
  if s.seq is null then
    update pipeline.university_runs set state = 'done', ended_at = now(), lease_until = null, next_at = null where id = p_run;
    return jsonb_build_object('run', p_run, 'state', 'done');
  end if;
  begin
    a := security.workflow_stage_v1(p_run, s.stage_kind, s.config);
  exception when others then
    a := jsonb_build_object('status', 'held', 'reason', 'STAGE_ERROR: ' || left(sqlerrm, 300));
  end;
  v_step := case s.stage_kind when 'report' then 'publish' else s.stage_kind end;  -- university_run_steps names seven steps; the report is kept on the run
  if not coalesce((a->>'no_step')::boolean, false)
     and (a->>'status' in ('done', 'held') or coalesce((a->>'n_in')::int, 0) + coalesce((a->>'n_out')::int, 0) + coalesce((a->>'n_held')::int, 0) > 0) then
    insert into pipeline.university_run_steps (run_id, step, module, n_in, n_out, n_unchanged, n_held, held_by_reason, credits, detail)
    values (p_run, v_step, null, coalesce((a->>'n_in')::int, 0), coalesce((a->>'n_out')::int, 0), coalesce((a->>'n_unchanged')::int, 0), coalesce((a->>'n_held')::int, 0),
            coalesce(a->'held_by_reason', '{}'::jsonb), coalesce((a->>'credits')::numeric, 0),
            jsonb_build_object('stage_kind', s.stage_kind, 'seq', s.seq, 'status', a->>'status', 'reason', a->>'reason', 'answer', left(coalesce(a->'detail', '{}'::jsonb)::text, 4000)));
  end if;
  if a->>'status' = 'done' then
    select min(w.seq) into v_next from pipeline.workflow_stages w where w.template_key = r.template_key and w.version = r.template_version and w.is_on and w.seq > s.seq;
    update pipeline.university_runs set stage_seq = coalesce(v_next, s.seq + 1), stage_state = case when a ? 'state' then stage_state || (a->'state') else stage_state end,
           state = case s.stage_kind when 'plan' then 'fetching' when 'fetch' then 'reading' when 'read' then 'admitting' else state end,
           report = case when s.stage_kind = 'report' then coalesce(report, '{}'::jsonb) || jsonb_build_object('steps', a->'detail') else report end,
           next_at = now(), lease_until = null where id = p_run;
  elsif a->>'status' = 'wait' then
    update pipeline.university_runs set next_at = now() + make_interval(mins => v_wait), lease_until = null where id = p_run;
  else
    update pipeline.university_runs set next_at = null, lease_until = null,
           report = coalesce(report, '{}'::jsonb) || jsonb_build_object('held', jsonb_build_object('stage', s.stage_kind, 'reason', a->>'reason', 'at', now())) where id = p_run;
  end if;
  return jsonb_build_object('run', p_run, 'stage', s.stage_kind, 'seq', s.seq, 'answer', a - 'detail');
end $function$;
comment on function security.workflow_advance_v1(uuid) is 'CF-247 s1679 (D61): lease one workflow run, run its current stage kind from the template, record the step and move on, wait or hold';
revoke all on function security.workflow_advance_v1(uuid) from public, anon, authenticated, service_role;

create or replace function security.workflow_dispatch_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1679 (D61): one dispatcher for every open workflow run, inside the tick budget (D62, the s1666 pattern)
declare t0 timestamptz := clock_timestamp(); v_max numeric := security.pipeline_num_v1('workflow.dispatch_tick_seconds_max', 60); r record; v_out jsonb := '[]'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247 workflow dispatch')) then return jsonb_build_object('ok', true, 'skipped', 'another firing is running'); end if;
  for r in select u.id from pipeline.university_runs u
            where u.template_key is not null and u.state not in ('done', 'failed', 'refused') and u.next_at is not null and u.next_at <= now()
              and (u.lease_until is null or u.lease_until < now())
            order by u.next_at, u.id loop
    exit when extract(epoch from clock_timestamp() - t0) >= v_max;
    v_out := v_out || security.workflow_advance_v1(r.id);
  end loop;
  return jsonb_build_object('ok', true, 'advanced', v_out, 'seconds', round(extract(epoch from clock_timestamp() - t0)::numeric, 1));
end $function$;
comment on function security.workflow_dispatch_tick_v1() is 'CF-247 s1679 (D61): job workflow-dispatch: advance every due workflow run by its template, inside workflow.dispatch_tick_seconds_max';
revoke all on function security.workflow_dispatch_tick_v1() from public, anon, authenticated, service_role;

create or replace function security.workflow_attach_v1(p_run uuid, p_template text, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1679: a run started before the engine (or by hand) follows a template from its first stage; the dispatcher takes it from there
declare v_ver int; v_run uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select max(t.version) into v_ver from pipeline.workflow_templates t where t.template_key = p_template and t.state = 'active';
  if v_ver is null then raise exception 'INVALID_INPUT: no active template %', p_template using errcode = '22023'; end if;
  update pipeline.university_runs set template_key = p_template, template_version = v_ver, scope_kind = 'university', scope_id = provider_id, stage_seq = 1, next_at = now(),
         report = coalesce(report, '{}'::jsonb) || jsonb_build_object('attached', jsonb_build_object('template', p_template, 'version', v_ver, 'reason', btrim(p_reason), 'at', now()))
   where id = p_run and template_key is null and state not in ('done', 'failed', 'refused')
  returning id into v_run;
  if v_run is null then raise exception 'INVALID_INPUT: run % is closed or already follows a template', p_run using errcode = '22023'; end if;
  return jsonb_build_object('run', v_run, 'template', p_template, 'version', v_ver);
end $function$;
comment on function security.workflow_attach_v1(uuid, text, text) is 'CF-247 s1679 (D61): an open university run follows a workflow template from its first stage';
revoke all on function security.workflow_attach_v1(uuid, text, text) from public, anon, authenticated, service_role;

create or replace function security.workflow_start_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1679 (D61, COORD-226): job workflow-start: a run per university with an active module whose last run is older than the cadence, at most the
-- open-run limit per country, the order staggered by the university id; the run follows the active university template
declare v_days numeric := security.pipeline_num_v1('workflow.university.cadence_days', 7); v_cap int := ceil(security.pipeline_num_v1('workflow.max_open_runs_per_country', 3))::int;
        v_open int; p record; a jsonb; v_out jsonb := '[]'::jsonb; v_tpl text := 'university.standard'; v_run uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247 workflow start')) then return jsonb_build_object('ok', true, 'skipped', 'another firing is running'); end if;
  if not exists (select 1 from pipeline.workflow_templates t where t.template_key = v_tpl and t.state = 'active') then return jsonb_build_object('ok', true, 'skipped', 'no active template'); end if;
  for p in select s.provider_id, pr.country_id from (select distinct m.provider_id from pipeline.mapping_module_state m where m.active_version is not null) s
             join catalogue.providers pr on pr.id = s.provider_id
            where not exists (select 1 from pipeline.university_runs u where u.provider_id = s.provider_id and u.state not in ('done', 'failed', 'refused'))
              and not exists (select 1 from pipeline.university_runs u where u.provider_id = s.provider_id and u.started_at > now() - make_interval(days => ceil(v_days)::int))
            order by md5(s.provider_id::text || to_char(now(), 'YYYYMMDD')) loop
    select count(*) into v_open from pipeline.university_runs u join catalogue.providers x on x.id = u.provider_id
     where x.country_id is not distinct from p.country_id and u.state not in ('done', 'failed', 'refused');
    continue when v_open >= v_cap;
    begin
      a := security.university_run_start_v1(p.provider_id, 'scheduled university run (workflow-start, s1679)');
      v_run := coalesce((a->>'run_id')::uuid, (a->>'run')::uuid, (a->>'id')::uuid);
      if v_run is not null then
        update pipeline.university_runs set trigger = 'scheduled' where id = v_run;
        perform security.workflow_attach_v1(v_run, v_tpl, 'scheduled (workflow-start)');
      end if;
      v_out := v_out || jsonb_build_object('provider', p.provider_id, 'run', v_run);
    exception when others then
      v_out := v_out || jsonb_build_object('provider', p.provider_id, 'refused', left(sqlerrm, 200));
    end;
  end loop;
  return jsonb_build_object('ok', true, 'started', v_out);
end $function$;
comment on function security.workflow_start_tick_v1() is 'CF-247 s1679 (D61): job workflow-start: open a templated run per university on the cadence, within the open-run limit per country';
revoke all on function security.workflow_start_tick_v1() from public, anon, authenticated, service_role;

-- (c) jobs: rollup targets (no new cron job) and their catalogue rows (G1)
insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, note)
values ('workflow-dispatch', null, 'select security.workflow_dispatch_tick_v1()', 'e592c4b3bb23e9c2e7ccc4a4b78ebac3', '*/2 * * * *', 'A', 3, true, 'live', 60000,
        'CF-247 s1679 (D61): advance every due workflow run by its template'),
       ('workflow-start', null, 'select security.workflow_start_tick_v1()', '82b2d65d4c477c299f62a4a42cc26884', '11 * * * *', 'A', 4, true, 'live', 30000,
        'CF-247 s1679 (D61): open a university run on the cadence, within the open-run limit per country')
on conflict do nothing;
insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('workflow-dispatch', 'Platform upkeep', 18, 'Workflow dispatcher',
        'Every 2 minutes (a rollup-scheduler target): advances each due workflow run by its template''s next stage (plan, fetch, read, admit, validate, publish, report), within workflow.dispatch_tick_seconds_max. Fetches are direct reads first and stop at the day''s Firecrawl credit cap.', 6, true, null),
       ('workflow-start', 'Platform upkeep', 19, 'Workflow starter',
        'Hourly (a rollup-scheduler target): opens a university run for each university with an active module when its last run is older than workflow.university.cadence_days, at most workflow.max_open_runs_per_country open.', 6, true, null)
on conflict do nothing;
