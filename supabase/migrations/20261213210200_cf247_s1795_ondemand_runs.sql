-- CF-247 s1795 (S1-Build, 7 Dec 2026; admin docs/platform/2026-12-07-ondemand-flow.md section 6, COORD-20261207-382 and -383): on-demand runs,
-- and engine defects 14 and 15.
--   6.1 pipeline.ondemand_requests: who asked, the scope, the steps, the preview shown, the overrides used, the runs started or joined, the
--       on-demand toolset window, and the result.
--   6.2 public.admin_ondemand_run_v1(scope, steps, mode): 'preview' (Pipeline Operator and above) returns the warning and records nothing; 'run'
--       (Platform Admin) records the request, opens the on-demand window (security.on_demand_open_v1, via admin_screen) and, per university,
--       joins its open run or starts one (university_run_start_v1, trigger on_demand, then workflow_attach_v1 university.standard) with the
--       override flag and the chosen steps. Scope: provider_id or provider_ids, course_ids (run at their university), or country (every
--       university with an active module); at most ondemand.max_universities.
--   6.3 The controller honours the flag: an on-demand run is advanced first in each dispatch tick; its fetch takes ondemand.fetch_batch_per_tick
--       pages a tick and is reported, not held, by the daily page-capture credit limit (D51, D52); the cadence and the per-country open-run
--       cap do not apply because the run is started directly. The step subset is kept on the run (stage_state.ondemand.steps) and the
--       controller skips the stages not chosen; no new template per subset.
--   6.4 security.ondemand_settle_v1: when every run of a request has ended, the request gets rows admitted and held by reason (cycle bursts and
--       D74 row dispositions), notes closed (the currency validator is run for its universities when chosen), container items and minutes,
--       and the window's actual spend against the preview; the window closes. Called by the workflow-dispatch tick.
--   Read: public.admin_ondemand_requests_v1(request) for the Run now panel, Jobs and Workflow & automations.
--   6.6 Defect 14: the scheduled start counts only non-sandbox university.standard runs (any trigger) in its cadence window, so test,
--       refused, requalify and template-less runs no longer block the daily cycle. The open-run and per-country caps are unchanged.
--   6.7 Defect 15: a stage that keeps answering wait with no recorded progress (no run step) for workflow.stage_stuck_minutes is held as
--       STAGE_STUCK; the s1765 path then closes the run as failed and opens one typed stall gap (UTS and Swinburne in mapping since
--       6 Dec 20:42; TAFE Queensland and Le Cordon Bleu in fetching since 6 Dec 23:22).
--   COORD-20261207-386 (in this release): (a) a read refused because a burst of the same domain and country is draining makes the run wait and
--       retry after workflow.wait_minutes (it is not stuck and never closes); (b) mdg_burst_start_v2 blocks only on a draining burst that reads
--       one of the same universities (bursts record their universities in pipeline.mdg_bursts.provider_ids), so different universities in a
--       country read in parallel up to the reader slots once the Platform Admin's paste file (admin docs/paste/PASTE-s1795-mdg-bursts-parallel.sql)
--       drops the index mdg_bursts_one_draining; until then a second burst in a country is refused as before and its run waits.
--   Never overridden (section 5): robots.txt and crawl delay, challenge pages, G3, the manual locks, D74 row proof, Layer 4, account limits,
--   D56 switch-on.
-- Replaces: security.workflow_start_tick_v1 (9d9eb1af…, one exact replacement), security.workflow_advance_v1 (bba3ac49…, three exact
--   replacements), security.workflow_stage_v1 (a112f6d8…, three exact replacements), security.workflow_dispatch_tick_v1 (04428208…, s1790; the
--   on-demand order and the settle call), security.mdg_burst_start_v2 (9d9a60ca…, two exact replacements).
-- Retires: nothing.
-- One new table and one new column (pipeline.mdg_bursts.provider_ids; RLS on, closed to the app), seven settings, one catalogue row, seven new
-- functions, five replaced. No cron job, edge function
-- or consumer API change. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.workflow_start_tick_v1()'::regprocedure)) not like '9d9eb1af%' then raise exception 's1795 pre-check: start tick'; end if;
  if md5(pg_get_functiondef('security.workflow_advance_v1(uuid)'::regprocedure)) not like 'bba3ac49%' then raise exception 's1795 pre-check: advance'; end if;
  if md5(pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure)) not like 'a112f6d8%' then raise exception 's1795 pre-check: stage'; end if;
  if md5(pg_get_functiondef('security.workflow_dispatch_tick_v1()'::regprocedure)) not like '04428208%' then raise exception 's1795 pre-check: dispatch tick'; end if;
  if md5(pg_get_functiondef('security.university_run_start_v1(uuid,text)'::regprocedure)) not like 'ff2024cc%' then raise exception 's1795 pre-check: run start'; end if;
  if md5(pg_get_functiondef('security.workflow_attach_v1(uuid,text,text)'::regprocedure)) not like 'dcc9eda2%' then raise exception 's1795 pre-check: attach'; end if;
  if md5(pg_get_functiondef('security.mdg_burst_start_v2(text,uuid,uuid[],text,timestamp with time zone)'::regprocedure)) not like '9d9a60ca%' then raise exception 's1795 pre-check: burst start'; end if;
end $pre$;

-- 1. The request record (6.1)
create table pipeline.ondemand_requests (
  id uuid primary key default gen_random_uuid(),
  requested_by uuid,
  requested_at timestamptz not null default now(),
  scope jsonb not null,
  provider_ids uuid[] not null,
  steps text[] not null,
  preview jsonb not null,
  overrides jsonb not null default '{}'::jsonb,
  state text not null default 'running' check (state in ('running', 'closed')),
  accepted_at timestamptz,
  run_ids uuid[] not null default '{}',
  joined_run_ids uuid[] not null default '{}',
  refused jsonb not null default '[]'::jsonb,
  window_id uuid references pipeline.on_demand_requests(id),
  result jsonb,
  closed_at timestamptz
);
comment on table pipeline.ondemand_requests is 'CF-247 s1795 (on-demand flow section 6.1): one row per accepted on-demand run: who asked, the scope and its universities, the steps, the preview shown, the overrides used, the university runs started or joined, the on-demand toolset window, and the result (rows admitted and held by reason, notes closed, actual cost).';
create index ondemand_requests_running_idx on pipeline.ondemand_requests (requested_at) where state = 'running';
create index ondemand_requests_requested_idx on pipeline.ondemand_requests (requested_at desc);
alter table pipeline.ondemand_requests enable row level security;
revoke all on table pipeline.ondemand_requests from anon, authenticated;

-- 2. Settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
('pipeline', 'workflow.stage_stuck_minutes', 'Workflow: a stage with no progress is stuck after',
  'A workflow stage that keeps answering wait with no recorded progress for this long is held as stuck; the run then closes and opens a stall gap.',
  'number', '360', 30, 2880, 'minutes', 1135, 'Job sizes', 'security.workflow_advance_v1 (workflow-dispatch)', 's1795 defect 15, COORD-20261207-383'),
('pipeline', 'ondemand.fetch_batch_per_tick', 'On demand: pages captured a tick for an accepted run',
  'An accepted on-demand run captures up to this many pages each controller tick, in place of fetch.batch_per_tick.',
  'number', '50', 1, 500, 'pages', 1950, 'On-demand runs', 'security.workflow_stage_v1 (fetch)', 's1795 on-demand flow 6.3'),
('pipeline', 'ondemand.max_universities', 'On demand: most universities in one request',
  'The most universities one on-demand request may start or join.',
  'number', '10', 1, 60, 'universities', 1951, 'On-demand runs', 'public.admin_ondemand_run_v1', 's1795 on-demand flow 6.2'),
('pipeline', 'ondemand.firecrawl_credits_per_page', 'On demand preview: Firecrawl credits a page to capture (upper bound)',
  'The preview counts this many credits for each page with no stored copy. Plain HTTP is tried first and costs nothing.',
  'number', '1', 0, 10, 'credits', 1952, 'On-demand runs', 'security.ondemand_preview_v1', 's1795 on-demand flow 6.2'),
('pipeline', 'ondemand.container_seconds_per_page', 'On demand preview: container seconds a page',
  'The preview counts this many reader-container seconds for each page to read (page text and fields).',
  'number', '6', 1, 120, 'seconds', 1953, 'On-demand runs', 'security.ondemand_preview_v1', 's1795 on-demand flow 6.2'),
('pipeline', 'ondemand.ai_usd_per_page', 'On demand preview: AI spend a page (US$)',
  'The preview counts this much AI spend for each page to read. The mapped readers are deterministic, so the default is none.',
  'number', '0', 0, 1, 'US$', 1954, 'On-demand runs', 'security.ondemand_preview_v1', 's1795 on-demand flow 6.2'),
('pipeline', 'ondemand.requests_listed', 'On demand: requests listed',
  'The most recent on-demand requests the Admin lists.',
  'number', '50', 5, 500, 'requests', 1955, 'On-demand runs', 'public.admin_ondemand_requests_v1', 's1795 on-demand flow 6.5')
on conflict do nothing;

-- 3. Catalogue (G1): settles inside workflow-dispatch; no cron job of its own (D82)
insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('ondemand-runs', 'Platform upkeep', 27, 'On-demand runs',
        'Platform Admin "Run now": a university run started or joined on demand with the chosen steps, ahead of the queue. workflow-dispatch advances it and, when every run has ended, writes the result (rows admitted and held, notes closed, actual cost) and closes the on-demand window.',
        6, false, null)
on conflict do nothing;

-- 4. Defect 14: the cadence counts only university.standard runs
do $start$
declare
  d text := pg_get_functiondef('security.workflow_start_tick_v1()'::regprocedure);
  o text := $o$              and not exists (select 1 from pipeline.university_runs u where u.provider_id = s.provider_id and not u.sandbox and u.started_at > now() - make_interval(days => ceil(v_days)::int))$o$;
  n text := $n$              -- s1795 (defect 14): only non-sandbox university.standard runs (any trigger) count in the cadence window
              and not exists (select 1 from pipeline.university_runs u where u.provider_id = s.provider_id and not u.sandbox and u.template_key = v_tpl and u.started_at > now() - make_interval(days => ceil(v_days)::int))$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1795: the cadence check of workflow_start_tick_v1 is not the expected one'; end if;
  execute replace(d, o, n);
end $start$;

-- 5. Step subsets (6.3) and defect 15 in the run advance
do $advance$
declare
  d text := pg_get_functiondef('security.workflow_advance_v1(uuid)'::regprocedure);
  o1 text := $o$  select * into s from pipeline.workflow_stages w where w.template_key = r.template_key and w.version = r.template_version and w.is_on and w.seq >= coalesce(r.stage_seq, 1)
   order by w.seq limit 1;$o$;
  n1 text := $n$  -- s1795: an on-demand run with chosen steps skips the stages not chosen (stage_state.ondemand.steps; none means every stage)
  select * into s from pipeline.workflow_stages w where w.template_key = r.template_key and w.version = r.template_version and w.is_on and w.seq >= coalesce(r.stage_seq, 1)
     and (r.stage_state #> '{ondemand,steps}' is null or coalesce(w.engine_kind, w.stage_kind) in (select jsonb_array_elements_text(r.stage_state #> '{ondemand,steps}')))
   order by w.seq limit 1;$n$;
  o2 text := $o$    select min(w.seq) into v_next from pipeline.workflow_stages w where w.template_key = r.template_key and w.version = r.template_version and w.is_on and w.seq > s.seq;$o$;
  n2 text := $n$    select min(w.seq) into v_next from pipeline.workflow_stages w where w.template_key = r.template_key and w.version = r.template_version and w.is_on and w.seq > s.seq
       and (r.stage_state #> '{ondemand,steps}' is null or coalesce(w.engine_kind, w.stage_kind) in (select jsonb_array_elements_text(r.stage_state #> '{ondemand,steps}')));$n$;
  o3 text := $o$  v_step := case s.stage_kind when 'report' then 'publish' else s.stage_kind end;$o$;
  n3 text := $n$  -- s1795 (defect 15): a stage that keeps answering wait with no recorded progress past workflow.stage_stuck_minutes is held as stuck,
  -- so the held path below parks it, closes the run and opens a stall gap (s1765)
  if a->>'status' = 'wait' and coalesce((a->>'n_in')::int, 0) + coalesce((a->>'n_out')::int, 0) + coalesce((a->>'n_held')::int, 0) = 0
     and coalesce(a->>'reason', '') not like 'read waits:%' -- a read waiting for a draining burst waits on a bounded queue (mdg.burst_max_minutes)
     and greatest(r.started_at,
                  case when pg_input_is_valid(r.report #>> '{attached,at}', 'timestamp with time zone') then (r.report #>> '{attached,at}')::timestamptz end,
                  (select max(x.at) from pipeline.university_run_steps x where x.run_id = p_run))
         < now() - make_interval(mins => ceil(security.pipeline_num_v1('workflow.stage_stuck_minutes', 360))::int) then
    a := jsonb_build_object('status', 'held', 'reason', 'STAGE_STUCK: ' || coalesce(s.engine_kind, s.stage_kind)
                            || ' answered wait with no progress past workflow.stage_stuck_minutes (last: ' || coalesce(a->>'reason', 'wait') || ')');
  end if;
  v_step := case s.stage_kind when 'report' then 'publish' else s.stage_kind end;$n$;
begin
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 's1795: the stage pick of workflow_advance_v1 is not the expected one'; end if;
  if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then raise exception 's1795: the next stage of workflow_advance_v1 is not the expected one'; end if;
  if (length(d) - length(replace(d, o3, ''))) / length(o3) <> 1 then raise exception 's1795: the step name line of workflow_advance_v1 is not the expected one'; end if;
  execute replace(replace(replace(d, o1, n1), o2, n2), o3, n3);
end $advance$;

-- 6. The override flag in the fetch stage (6.3)
do $stage$
declare
  d text := pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure);
  o1 text := $o$    if v_credits >= security.pipeline_num_v1('fetch.daily_firecrawl_credits_max', 1000) then$o$;
  n1 text := $n$    -- s1795: an accepted on-demand run is reported, not held, by the daily page-capture limit (D51, D52); account limits still apply
    if v_credits >= security.pipeline_num_v1('fetch.daily_firecrawl_credits_max', 1000) and r.stage_state #> '{ondemand,override}' is distinct from 'true'::jsonb then$n$;
  o2 text := $o$    v_cap := greatest(1, ceil(security.pipeline_num_v1('fetch.batch_per_tick', 10))::int);$o$;
  n2 text := $n$    -- s1795: the per-tick capture batch is raised for an accepted on-demand run only
    v_cap := greatest(1, ceil(case when r.stage_state #> '{ondemand,override}' = 'true'::jsonb then security.pipeline_num_v1('ondemand.fetch_batch_per_tick', 50)
                                   else security.pipeline_num_v1('fetch.batch_per_tick', 10) end)::int);$n$;
  o3 text := $o$      return jsonb_build_object('status', 'held', 'reason', 'READ_START_REFUSED: ' || left(sqlerrm, 200));$o$;
  n3 text := $n$      -- s1795 (COORD-386 a): a read refused because a burst of the same domain is draining waits and retries; it never closes the run
      if sqlstate = '55000' and sqlerrm like 'HELD:%draining%' then
        return jsonb_build_object('status', 'wait', 'reason', 'read waits: ' || left(substr(sqlerrm, 6), 200));
      end if;
      return jsonb_build_object('status', 'held', 'reason', 'READ_START_REFUSED: ' || left(sqlerrm, 200));$n$;
begin
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 's1795: the budget gate of workflow_stage_v1 is not the expected one'; end if;
  if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then raise exception 's1795: the fetch batch of workflow_stage_v1 is not the expected one'; end if;
  if (length(d) - length(replace(d, o3, ''))) / length(o3) <> 1 then raise exception 's1795: the read refusal of workflow_stage_v1 is not the expected one'; end if;
  execute replace(replace(replace(d, o1, n1), o2, n2), o3, n3);
end $stage$;

-- 6b. COORD-386 (b): bursts record their universities; a draining burst blocks only the universities it reads
alter table pipeline.mdg_bursts add column if not exists provider_ids uuid[];
comment on column pipeline.mdg_bursts.provider_ids is 'CF-247 s1795 (COORD-20261207-386): the universities a burst reads (mdg_burst_start_v2); null for a country-wide burst. A draining burst blocks only bursts of the same domain and country that read one of these universities.';
do $burst$
declare
  d text := pg_get_functiondef('security.mdg_burst_start_v2(text,uuid,uuid[],text,timestamp with time zone)'::regprocedure);
  o1 text := $o$  if exists (select 1 from pipeline.mdg_bursts b where b.domain = p_domain and b.country_id is not distinct from p_country and b.state = 'draining') then$o$;
  n1 text := $n$  -- s1795 (COORD-386 b): a draining burst blocks only the universities it reads (a burst with no list blocks the whole country)
  if exists (select 1 from pipeline.mdg_bursts b where b.domain = p_domain and b.country_id is not distinct from p_country and b.state = 'draining'
               and (b.provider_ids is null or b.provider_ids && p_providers)) then$n$;
  o2 text := $o$  insert into pipeline.mdg_bursts (id, domain, country_id, state, watermark, cohort_size, started_at, max_until, requested_by)
  values (v_id, p_domain, p_country, 'draining', v_now, 0, v_now, v_now + make_interval(mins => security.pipeline_num_v1('mdg.burst_max_minutes', 240)::int), p_requested_by);$o$;
  n2 text := $n$  begin
    insert into pipeline.mdg_bursts (id, domain, country_id, state, watermark, cohort_size, started_at, max_until, requested_by, provider_ids)
    values (v_id, p_domain, p_country, 'draining', v_now, 0, v_now, v_now + make_interval(mins => security.pipeline_num_v1('mdg.burst_max_minutes', 240)::int), p_requested_by, p_providers);
  exception when unique_violation then
    -- s1795: until the Platform Admin's paste file drops mdg_bursts_one_draining, one burst a domain and country drains at a time
    return jsonb_build_object('refused', 'a burst of this domain and country is draining');
  end;$n$;
begin
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 's1795: the draining check of mdg_burst_start_v2 is not the expected one'; end if;
  if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then raise exception 's1795: the burst insert of mdg_burst_start_v2 is not the expected one'; end if;
  execute replace(replace(d, o1, n1), o2, n2);
end $burst$;

-- 7. Scope and steps
create or replace function security.ondemand_scope_providers_v1(p_scope jsonb)
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1795: the active universities a scope names: provider_id or provider_ids, the universities of course_ids, or every university with an active
-- module in a country (ISO alpha-2)
declare v uuid[]; v_c text;
begin
  if p_scope is null or jsonb_typeof(p_scope) <> 'object' then raise exception 'INVALID_INPUT: the scope is an object' using errcode = '22023'; end if;
  v_c := upper(nullif(btrim(coalesce(p_scope->>'country', '')), ''));
  begin
    select array_agg(distinct x.id order by x.id) into v from (
      select e::uuid id from jsonb_array_elements_text(case when jsonb_typeof(p_scope->'provider_ids') = 'array' then p_scope->'provider_ids' else '[]'::jsonb end) e
      union select (p_scope->>'provider_id')::uuid where nullif(p_scope->>'provider_id', '') is not null
      union select c.provider_id from catalogue.courses c
             where c.id in (select e::uuid from jsonb_array_elements_text(case when jsonb_typeof(p_scope->'course_ids') = 'array' then p_scope->'course_ids' else '[]'::jsonb end) e)
      union select m.provider_id from pipeline.mapping_module_state m join catalogue.providers p on p.id = m.provider_id join ref.countries rc on rc.id = p.country_id
             where v_c is not null and rc.iso_alpha2 = v_c and m.active_version is not null
    ) x join catalogue.providers p on p.id = x.id where p.lifecycle_status = 'active';
  exception when invalid_text_representation then
    raise exception 'INVALID_INPUT: a provider or course id is not a uuid' using errcode = '22023';
  end;
  if coalesce(cardinality(v), 0) = 0 then raise exception 'INVALID_INPUT: the scope names no active university' using errcode = '22023'; end if;
  if cardinality(v) > security.pipeline_num_v1('ondemand.max_universities', 10) then
    raise exception 'INVALID_INPUT: the scope names more universities than ondemand.max_universities' using errcode = '22023';
  end if;
  return v;
end $function$;
comment on function security.ondemand_scope_providers_v1(jsonb) is 'CF-247 s1795: the active universities an on-demand scope names (provider ids, course ids or a country), at most ondemand.max_universities.';

create or replace function security.ondemand_steps_v1(p_steps text[])
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1795: the steps of an on-demand run, in workflow order: the stages of the active university.standard template (by engine kind or stage kind)
-- and currency_validator. 'workflow' or none means every stage and the validator. Admit, validate and publish follow read; report is always kept.
declare v_tpl text := 'university.standard'; -- fixed: the university template, as workflow-start uses
        v_keys text[]; v_bad text[]; v_out text[];
begin
  select array_agg(coalesce(w.engine_kind, w.stage_kind) order by w.seq) into v_keys
    from pipeline.workflow_stages w
   where w.template_key = v_tpl and w.is_on
     and w.version = (select max(t.version) from pipeline.workflow_templates t where t.template_key = v_tpl and t.state = 'active');
  if v_keys is null then raise exception 'INVALID_INPUT: no active university template' using errcode = '22023'; end if;
  if p_steps is null or cardinality(p_steps) = 0 or 'workflow' = any(p_steps) then return v_keys || array['currency_validator']; end if;
  select array_agg(x) into v_bad from unnest(p_steps) x where x <> all(v_keys || array['currency_validator']);
  if v_bad is not null then
    raise exception 'INVALID_INPUT: unknown steps %; choose from workflow, %, currency_validator', v_bad, array_to_string(v_keys, ', ') using errcode = '22023';
  end if;
  if (p_steps && array['admit', 'validate', 'publish']) and not ('read' = any(p_steps)) then
    raise exception 'INVALID_INPUT: admit, validate and publish follow read; add read' using errcode = '22023';
  end if;
  select array_agg(k order by o) into v_out from unnest(v_keys) with ordinality u(k, o)
   where k = any(p_steps) or (k = 'report' and p_steps && v_keys);
  if 'currency_validator' = any(p_steps) then v_out := coalesce(v_out, '{}') || array['currency_validator']; end if;
  return v_out;
end $function$;
comment on function security.ondemand_steps_v1(text[]) is 'CF-247 s1795: the steps of an on-demand run in workflow order (template stages and currency_validator), checked.';

-- 8. The warning (6.2, section 3 step 2)
create or replace function security.ondemand_preview_v1(p_providers uuid[], p_steps text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1795: what an on-demand run would do and cost, and what it goes past, per university and in total. Records nothing.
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
  v_used numeric; v_unis jsonb;
begin
  select coalesce(sum(c.credits_used), 0) into v_used from pipeline.ondemand_crawls c
   where c.page_url is not null and c.created_at >= date_trunc('day', now() at time zone 'Australia/Sydney') at time zone 'Australia/Sydney';
  with u as (
    select p.id, p.display_name, p.country_id, rc.iso_alpha2 country,
           exists (select 1 from pipeline.mapping_module_state m where m.provider_id = p.id and m.active_version is not null) module_active,
           (select count(*) from catalogue.courses c where c.provider_id = p.id and c.lifecycle_status = 'active' and c.open_to_international) courses,
           (select count(distinct l.course_id) from catalogue.course_links l join catalogue.courses c on c.id = l.course_id
             where c.provider_id = p.id and c.lifecycle_status = 'active' and l.status = 'active' and l.link_type in ('official_course', 'official')) linked,
           (select coalesce(jsonb_object_agg(f.state, f.n), '{}'::jsonb) from (select f.state, count(*) n from pipeline.university_fetch_plans f where f.provider_id = p.id group by f.state) f) plans,
           (select count(*) from pipeline.university_fetch_plans f where f.provider_id = p.id and f.state = 'planned') to_capture,
           (select count(*) from pipeline.university_fetch_plans f where f.provider_id = p.id and f.kind = 'course' and f.state <> 'failed') to_read,
           (select jsonb_build_object('run_id', r.id, 'template', r.template_key, 'state', r.state, 'trigger', r.trigger, 'started_at', r.started_at,
                                      'stage', (select coalesce(w.engine_kind, w.stage_kind) from pipeline.workflow_stages w where w.template_key = r.template_key and w.version = r.template_version and w.seq = r.stage_seq))
              from pipeline.university_runs r where r.provider_id = p.id and not r.sandbox and r.state not in ('done', 'failed', 'refused') order by r.started_at desc limit 1) open_run,
           (select max(r.started_at) from pipeline.university_runs r where r.provider_id = p.id and not r.sandbox and r.template_key = 'university.standard') last_standard,
           (select count(*) from pipeline.university_runs r join catalogue.providers x on x.id = r.provider_id
             where not r.sandbox and x.country_id is not distinct from p.country_id and r.state not in ('done', 'failed', 'refused')) country_open,
           (select count(*) from pipeline.currency_notes n where n.provider_id = p.id and n.closed_at is null) open_notes
      from catalogue.providers p left join ref.countries rc on rc.id = p.country_id
     where p.id = any(p_providers)
  )
  select jsonb_agg(jsonb_build_object(
           'provider_id', u.id, 'name', u.display_name, 'country', u.country, 'module_active', u.module_active,
           'courses', u.courses, 'courses_with_official_link', u.linked, 'fetch_plans', u.plans, 'open_notes', u.open_notes,
           'action', case when u.open_run is not null then 'joins the open run' else 'starts a run' end, 'open_run', u.open_run,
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
       'joins', (select count(*) from jsonb_array_elements(v_unis) x where x->'open_run' is not null and x->'open_run' <> 'null'::jsonb)),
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
comment on function security.ondemand_preview_v1(uuid[], text[]) is 'CF-247 s1795: the on-demand warning per university and in total: courses, pages, container items and minutes, Firecrawl credits, AI calls and US$, open runs joined, settings gone past, and what it never does.';

-- 9. Preview and run (6.2)
create or replace function public.admin_ondemand_run_v1(p_scope jsonb, p_steps text[] default null, p_mode text default 'preview')
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1795: 'preview' returns the warning and records nothing (Pipeline Operator and above); 'run' records the request, opens the on-demand window and
-- starts or joins a university run per university with the override flag and the chosen steps (Platform Admin).
declare
  v_tpl text := 'university.standard'; -- fixed: the university template, as workflow-start uses
  v_rank int := coalesce(security.current_role_rank(), 0);
  v_providers uuid[]; v_steps text[]; v_stage_steps text[]; v_all boolean; v_preview jsonb;
  v_req uuid := gen_random_uuid(); v_win jsonb; p uuid; v_open pipeline.university_runs; a jsonb; v_run uuid;
  v_runs uuid[] := '{}'; v_joined uuid[] := '{}'; v_refused jsonb := '[]'::jsonb; v_reason text;
begin
  if auth.uid() is null or v_rank < 4 then -- fixed: Pipeline Operator and above see the preview
    raise exception 'Signed Pipeline Operator or higher required' using errcode = '42501';
  end if;
  if p_mode not in ('preview', 'run') then raise exception 'INVALID_INPUT: mode is preview or run' using errcode = '22023'; end if;
  v_providers := security.ondemand_scope_providers_v1(p_scope);
  v_steps := security.ondemand_steps_v1(p_steps);
  v_preview := security.ondemand_preview_v1(v_providers, v_steps);
  if p_mode = 'preview' then return v_preview || jsonb_build_object('mode', 'preview', 'can_run', v_rank >= 6); end if; -- fixed: Platform Admin runs

  if v_rank < 6 then raise exception 'Signed Platform Admin required to run' using errcode = '42501'; end if; -- fixed: Platform Admin runs
  v_stage_steps := array_remove(v_steps, 'currency_validator');
  v_all := v_stage_steps = (select array_remove(security.ondemand_steps_v1(null), 'currency_validator'));
  v_reason := 'On-demand request ' || v_req || ' (Platform Admin, s1795)';
  insert into pipeline.ondemand_requests (id, requested_by, scope, provider_ids, steps, preview, overrides, state, accepted_at)
  values (v_req, auth.uid(), p_scope, v_providers, v_steps, v_preview,
          coalesce((select jsonb_object_agg(x->>'provider_id', x->'overrides') from jsonb_array_elements(v_preview->'universities') x), '{}'::jsonb),
          'running', now());
  v_win := security.on_demand_open_v1('admin_screen', v_reason, v_providers, v_preview->'totals', auth.uid(), array['firecrawl', 'openrouter']);

  if cardinality(v_stage_steps) > 0 then
    foreach p in array v_providers loop
      begin
        select * into v_open from pipeline.university_runs u
         where u.provider_id = p and not u.sandbox and u.state not in ('done', 'failed', 'refused') order by u.started_at desc limit 1;
        if v_open.id is not null then
          -- join the open run: it keeps its own steps, and is advanced first with the override flag
          if v_open.template_key is null then perform security.workflow_attach_v1(v_open.id, v_tpl, v_reason); end if;
          update pipeline.university_runs u
             set stage_state = coalesce(u.stage_state, '{}'::jsonb) || jsonb_build_object('ondemand', jsonb_build_object('request', v_req, 'override', true, 'joined', true)),
                 next_at = case when u.next_at is null and u.template_key is not null and v_open.template_key is not null then null else now() end
           where u.id = v_open.id;
          v_joined := v_joined || v_open.id;
        else
          a := security.university_run_start_v1(p, v_reason);
          v_run := coalesce((a->>'run_id')::uuid, (a->>'run')::uuid, (a->>'id')::uuid);
          if v_run is null then raise exception 'the run did not start'; end if;
          update pipeline.university_runs set trigger = 'on_demand' where id = v_run;
          perform security.workflow_attach_v1(v_run, v_tpl, v_reason);
          update pipeline.university_runs u
             set stage_state = coalesce(u.stage_state, '{}'::jsonb) || jsonb_build_object('ondemand', jsonb_strip_nulls(jsonb_build_object(
                   'request', v_req, 'override', true, 'steps', case when v_all then null else to_jsonb(v_stage_steps) end))),
                 next_at = now()
           where u.id = v_run;
          v_runs := v_runs || v_run;
        end if;
      exception when others then
        v_refused := v_refused || jsonb_build_object('provider_id', p, 'refused', left(sqlerrm, 200));
      end;
      v_open := null;
    end loop;
  end if;
  update pipeline.ondemand_requests set run_ids = v_runs, joined_run_ids = v_joined, refused = v_refused, window_id = (v_win->>'id')::uuid where id = v_req;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('on_demand', 'run', 'pipeline.ondemand_requests',
          jsonb_build_object('request', v_req, 'providers', to_jsonb(v_providers), 'steps', to_jsonb(v_steps), 'runs', to_jsonb(v_runs),
                             'joined', to_jsonb(v_joined), 'refused', v_refused, 'window', v_win->'id', 'estimate', v_preview->'totals'), auth.uid());
  -- a validator-only request (or one whose runs were all refused) settles at the next controller tick (the validator runs as the service)
  return jsonb_build_object('mode', 'run', 'request', v_req, 'runs', to_jsonb(v_runs), 'joined', to_jsonb(v_joined), 'refused', v_refused,
                            'window', v_win, 'steps', to_jsonb(v_steps),
                            'state', (select r.state from pipeline.ondemand_requests r where r.id = v_req));
end $function$;
comment on function public.admin_ondemand_run_v1(jsonb, text[], text) is 'CF-247 s1795 (on-demand flow 6.2): preview (signed Pipeline Operator and above; records nothing) or run (signed Platform Admin; records the request, opens the on-demand window, starts or joins the university runs with the override flag and the chosen steps).';
revoke all on function public.admin_ondemand_run_v1(jsonb, text[], text) from public, anon;
grant execute on function public.admin_ondemand_run_v1(jsonb, text[], text) to authenticated;

-- 10. The result (6.4)
create or replace function security.ondemand_settle_v1(p_request uuid default null)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1795: a running request whose runs have all ended gets its result (rows admitted and held by reason, notes closed, container use, the window's
-- actual spend against the preview), runs the currency validator for its universities when chosen, and closes its on-demand window
declare q pipeline.ondemand_requests; p uuid; v_runs jsonb; v_res jsonb; v_win jsonb; v_out jsonb := '[]'::jsonb;
begin
  if coalesce(auth.role(), '') = 'anon' then raise exception 'service_role required' using errcode = '42501'; end if;
  for q in select r.* from pipeline.ondemand_requests r
            where r.state = 'running' and (p_request is null or r.id = p_request)
              and not exists (select 1 from pipeline.university_runs u where u.id = any(r.run_ids || r.joined_run_ids) and u.state not in ('done', 'failed', 'refused'))
            order by r.requested_at for update skip locked loop
    if 'currency_validator' = any(q.steps) then
      foreach p in array q.provider_ids loop perform security.currency_validate_v1(p, 'on_demand'); end loop;
    end if;
    select coalesce(jsonb_agg(jsonb_build_object(
             'run_id', u.id, 'provider_id', u.provider_id, 'joined', u.id = any(q.joined_run_ids), 'state', u.state,
             'started_at', u.started_at, 'ended_at', u.ended_at, 'closed_held', u.report->'closed_held',
             'steps', (select jsonb_agg(jsonb_build_object('step', s.step, 'status', s.detail->>'status', 'reason', s.detail->>'reason', 'n_in', s.n_in,
                                                           'n_out', s.n_out, 'n_held', s.n_held, 'held_by_reason', s.held_by_reason, 'credits', s.credits, 'at', s.at) order by s.id)
                         from pipeline.university_run_steps s where s.run_id = u.id),
             'bursts', y.report->'bursts',
             'container', (select jsonb_build_object('jobs', count(*), 'items', coalesce(sum(j.items_total), 0), 'items_done', coalesce(sum(j.items_done), 0),
                                                     'items_failed', coalesce(sum(j.items_failed), 0), 'minutes', round(coalesce(sum(j.wall_ms), 0) / 60000.0, 1),
                                                     'estimated_usd', coalesce(sum(j.estimated_usd), 0))
                             from pipeline.reader_jobs j where y.id is not null and j.id::text in (select jsonb_array_elements_text(y.jobs)))) order by u.started_at), '[]'::jsonb)
      into v_runs
      from pipeline.university_runs u left join pipeline.mdg_cycles y on y.id = case when pg_input_is_valid(u.stage_state->>'cycle', 'uuid') then (u.stage_state->>'cycle')::uuid end
     where u.id = any(q.run_ids || q.joined_run_ids);
    if q.window_id is not null then
      begin v_win := security.on_demand_close_v1(q.window_id); exception when others then v_win := jsonb_build_object('close_refused', left(sqlerrm, 200)); end;
    end if;
    v_res := jsonb_build_object(
      'settled_at', now(), 'runs', v_runs,
      'admitted', jsonb_build_object(
         'cycle_rows', (select coalesce(sum((b.value->>'delivered')::numeric), 0) from jsonb_array_elements(v_runs) r, jsonb_each(case when jsonb_typeof(r->'bursts') = 'object' then r->'bursts' else '{}'::jsonb end) b
                         where jsonb_typeof(b.value) = 'object' and b.value->>'delivered' ~ '^[0-9]+$'),
         'd74_rows', (select count(*) from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
                       where b.provider_id = any(q.provider_ids) and b.created_at >= q.accepted_at and d.receipt_id is not null)),
      'held', jsonb_build_object(
         'cycle_rows', (select coalesce(sum((b.value->>'held')::numeric), 0) from jsonb_array_elements(v_runs) r, jsonb_each(case when jsonb_typeof(r->'bursts') = 'object' then r->'bursts' else '{}'::jsonb end) b
                         where jsonb_typeof(b.value) = 'object' and b.value->>'held' ~ '^[0-9]+$'),
         'd74_by_reason', (select coalesce(jsonb_object_agg(x.reason, x.n), '{}'::jsonb) from (
                            select coalesce(d.reason, 'unrecorded') reason, count(*) n from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
                             where b.provider_id = any(q.provider_ids) and b.created_at >= q.accepted_at and d.receipt_id is null group by 1) x),
         'steps_by_reason', (select coalesce(jsonb_object_agg(x.k, x.n), '{}'::jsonb) from (
                              select e.key k, sum(e.value::numeric) n from jsonb_array_elements(v_runs) r, jsonb_array_elements(case when jsonb_typeof(r->'steps') = 'array' then r->'steps' else '[]'::jsonb end) s,
                                     jsonb_each_text(case when jsonb_typeof(s->'held_by_reason') = 'object' then s->'held_by_reason' else '{}'::jsonb end) e
                               where e.value ~ '^[0-9]+$' group by e.key) x)),
      'notes', jsonb_build_object(
         'closed', (select count(*) from pipeline.currency_notes n where n.provider_id = any(q.provider_ids) and n.closed_at >= q.accepted_at and n.close_reason = 'passed'),
         'opened', (select count(*) from pipeline.currency_notes n where n.provider_id = any(q.provider_ids) and n.opened_at >= q.accepted_at),
         'open_now', (select count(*) from pipeline.currency_notes n where n.provider_id = any(q.provider_ids) and n.closed_at is null)),
      'cost', jsonb_build_object(
         'window', v_win,
         'run_credits', (select coalesce(sum((s->>'credits')::numeric), 0) from jsonb_array_elements(v_runs) r, jsonb_array_elements(case when jsonb_typeof(r->'steps') = 'array' then r->'steps' else '[]'::jsonb end) s
                          where s->>'credits' ~ '^[0-9.]+$'),
         'container_items', (select coalesce(sum((r#>>'{container,items}')::numeric), 0) from jsonb_array_elements(v_runs) r where r#>>'{container,items}' ~ '^[0-9.]+$'),
         'container_minutes', (select coalesce(sum((r#>>'{container,minutes}')::numeric), 0) from jsonb_array_elements(v_runs) r where r#>>'{container,minutes}' ~ '^[0-9.]+$'),
         'container_estimated_usd', (select coalesce(sum((r#>>'{container,estimated_usd}')::numeric), 0) from jsonb_array_elements(v_runs) r where r#>>'{container,estimated_usd}' ~ '^[0-9.]+$'),
         'preview', q.preview->'totals'));
    update pipeline.ondemand_requests set state = 'closed', closed_at = now(), result = v_res where id = q.id;
    v_out := v_out || jsonb_build_object('request', q.id, 'closed', true);
  end loop;
  return jsonb_build_object('settled', v_out);
end $function$;
comment on function security.ondemand_settle_v1(uuid) is 'CF-247 s1795 (on-demand flow 6.4): writes the result of each on-demand request whose runs have all ended and closes its on-demand window. Service only.';

-- 11. The read for the Run now panel, Jobs and Workflow & automations (6.5)
create or replace function public.admin_ondemand_requests_v1(p_request uuid default null)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1795: recent on-demand requests (or one) with their runs' live stage and state, and the result once settled
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 4 then -- fixed: Pipeline Operator and above
    raise exception 'Signed Pipeline Operator or higher required' using errcode = '42501';
  end if;
  return jsonb_build_object('observed_at', now(), 'requests', coalesce((select jsonb_agg(x.j order by x.requested_at desc) from (
    select r.requested_at, jsonb_build_object(
             'request', r.id, 'state', r.state, 'requested_at', r.requested_at, 'requested_by', r.requested_by, 'scope', r.scope, 'steps', to_jsonb(r.steps),
             'universities', (select jsonb_agg(jsonb_build_object('provider_id', p.id, 'name', p.display_name) order by p.display_name) from catalogue.providers p where p.id = any(r.provider_ids)),
             'estimate', r.preview->'totals', 'overrides', r.overrides, 'refused', r.refused, 'window_id', r.window_id,
             'runs', (select jsonb_agg(jsonb_build_object('run_id', u.id, 'provider_id', u.provider_id, 'joined', u.id = any(r.joined_run_ids), 'state', u.state,
                                                         'stage', (select coalesce(w.engine_kind, w.stage_kind) from pipeline.workflow_stages w
                                                                    where w.template_key = u.template_key and w.version = u.template_version and w.seq = u.stage_seq),
                                                         'next_at', u.next_at, 'started_at', u.started_at, 'ended_at', u.ended_at,
                                                         'last_step', (select jsonb_build_object('step', s.step, 'status', s.detail->>'status', 'reason', s.detail->>'reason', 'n_in', s.n_in, 'n_out', s.n_out, 'at', s.at)
                                                                         from pipeline.university_run_steps s where s.run_id = u.id order by s.id desc limit 1)) order by u.started_at)
                        from pipeline.university_runs u where u.id = any(r.run_ids || r.joined_run_ids)),
             'result', r.result, 'closed_at', r.closed_at) j
      from pipeline.ondemand_requests r
     where p_request is null or r.id = p_request
     order by r.requested_at desc
     limit ceil(security.pipeline_num_v1('ondemand.requests_listed', 50))::int) x), '[]'::jsonb));
end $function$;
comment on function public.admin_ondemand_requests_v1(uuid) is 'CF-247 s1795 (on-demand flow 6.5): recent on-demand requests with their runs'' live stage and state and the settled result. Signed Pipeline Operator and above; read only.';
revoke all on function public.admin_ondemand_requests_v1(uuid) from public, anon;
grant execute on function public.admin_ondemand_requests_v1(uuid) to authenticated;

revoke all on function security.ondemand_scope_providers_v1(jsonb) from public, anon, authenticated;
revoke all on function security.ondemand_steps_v1(text[]) from public, anon, authenticated;
revoke all on function security.ondemand_preview_v1(uuid[], text[]) from public, anon, authenticated;
revoke all on function security.ondemand_settle_v1(uuid) from public, anon, authenticated;
grant execute on function security.ondemand_settle_v1(uuid) to service_role;

-- 12. The controller: on-demand runs first, then the currency tick (s1790) and the on-demand settle (6.3, 6.4)
CREATE OR REPLACE FUNCTION security.workflow_dispatch_tick_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1679 (D61): one dispatcher for every open workflow run, inside the tick budget (D62, the s1666 pattern)
-- s1790: then the currency validator (security.currency_tick_v1) when the tick budget is not spent; its failure never stops the dispatcher
-- s1795: accepted on-demand runs are advanced first; then the on-demand requests whose runs have ended are settled
declare t0 timestamptz := clock_timestamp(); v_max numeric := security.pipeline_num_v1('workflow.dispatch_tick_seconds_max', 60); r record; v_out jsonb := '[]'::jsonb; v_cur jsonb; v_od jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247 workflow dispatch')) then return jsonb_build_object('ok', true, 'skipped', 'another firing is running'); end if;
  perform security.workflow_stage_error_watch_v1();
  for r in select u.id from pipeline.university_runs u
            where u.template_key is not null and u.state not in ('done', 'failed', 'refused') and u.next_at is not null and u.next_at <= now()
              and (u.lease_until is null or u.lease_until < now())
            order by (u.stage_state #> '{ondemand,override}' = 'true'::jsonb) desc nulls last, u.next_at, u.id loop
    exit when extract(epoch from clock_timestamp() - t0) >= v_max;
    v_out := v_out || security.workflow_advance_v1(r.id);
  end loop;
  if extract(epoch from clock_timestamp() - t0) < v_max then
    begin
      v_cur := security.currency_tick_v1();
    exception when others then
      v_cur := jsonb_build_object('error', left(sqlerrm, 200));
    end;
  end if;
  if extract(epoch from clock_timestamp() - t0) < v_max then
    begin
      v_od := security.ondemand_settle_v1(null);
    exception when others then
      v_od := jsonb_build_object('error', left(sqlerrm, 200));
    end;
  end if;
  return jsonb_build_object('ok', true, 'advanced', v_out, 'currency', v_cur, 'ondemand', v_od, 'seconds', round(extract(epoch from clock_timestamp() - t0)::numeric, 1));
end $function$;

-- 13. Register and release record
insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('table', 'pipeline.ondemand_requests', 'Operations', 'On demand', 'Accepted on-demand runs: scope, steps, preview, overrides, runs, window and result', 'active', 's1795', 'COORD-20261207-383'),
  ('function', 'public.admin_ondemand_run_v1', 'Operations', 'On demand', 'Run now: preview (Pipeline Operator) and run (Platform Admin)', 'active', 's1795', 'COORD-20261207-383'),
  ('function', 'public.admin_ondemand_requests_v1', 'Operations', 'On demand', 'On-demand requests with live run progress and results', 'active', 's1795', 'COORD-20261207-383'),
  ('function', 'security.ondemand_preview_v1', 'Operations', 'On demand', 'The on-demand warning: scope, estimates, overrides, joins, never-overrides', 'active', 's1795', 'COORD-20261207-383'),
  ('function', 'security.ondemand_settle_v1', 'Operations', 'On demand', 'Writes on-demand results and closes the window (inside workflow-dispatch)', 'active', 's1795', 'COORD-20261207-383'),
  ('function', 'security.ondemand_scope_providers_v1', 'Operations', 'On demand', 'The universities an on-demand scope names', 'active', 's1795', 'COORD-20261207-383'),
  ('function', 'security.ondemand_steps_v1', 'Operations', 'On demand', 'The checked steps of an on-demand run', 'active', 's1795', 'COORD-20261207-383')
on conflict do nothing;

insert into pipeline.release_records (release, migration_version, functions)
select 's1795', '20261213210200', jsonb_object_agg(f, md5(pg_get_functiondef(f::regprocedure)))
  from unnest(array[
    'security.workflow_start_tick_v1()',
    'security.workflow_advance_v1(uuid)',
    'security.workflow_stage_v1(uuid,text,jsonb)',
    'security.workflow_dispatch_tick_v1()',
    'security.mdg_burst_start_v2(text,uuid,uuid[],text,timestamp with time zone)',
    'security.ondemand_scope_providers_v1(jsonb)',
    'security.ondemand_steps_v1(text[])',
    'security.ondemand_preview_v1(uuid[],text[])',
    'security.ondemand_settle_v1(uuid)',
    'public.admin_ondemand_run_v1(jsonb,text[],text)',
    'public.admin_ondemand_requests_v1(uuid)']) f;
