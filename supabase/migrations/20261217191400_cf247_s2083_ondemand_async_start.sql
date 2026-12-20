-- CF-247 s2083 on-demand request starts each university asynchronously: a defect fix inside Engine-OnDemandRunAPI (named by the Platform Admin 20 Dec
-- 2026 12:48 AEDT; COORD-S1 releases 72 and 74: "Record the request and return its id at once. Start or join each university's run asynchronously, one
-- per transaction, through the existing dispatch, so one slow university never blocks or rolls back the others"). Evidence: a 10-university request
-- through the API timed out (503) and rolled back whole, because public.admin_ondemand_run_v1 started every university inside one statement.
--   * pipeline.ondemand_request_starts (new): one row per request and university: pending, started, joined or refused (with the reason), and the run.
--   * security.ondemand_start_one_v1(request, university) (new): the per-university start or join, moved unchanged from admin_ondemand_run_v1
--     (including the s2081 exact-scope join); it records the outcome on the start row and on the request (run_ids, joined_run_ids, refused).
--   * public.admin_ondemand_run_v1 (guarded edit): run records the request and one pending start per university, and returns at once with the request
--     id and the universities starting. Preview, gates, steps and the window are unchanged.
--   * security.workflow_dispatch_tick_v1 (guarded edit): the existing dispatcher (rollup target workflow-dispatch) takes pending starts first, oldest
--     first, each in its own subtransaction inside the tick budget, so a failing university is recorded refused and does not undo the others.
--   * security.ondemand_settle_v1 (guarded edit): a request with a start still pending is not settled.
-- Generic: no catalogue value. G3 untouched. No new job, schedule or setting (the existing dispatcher and its tick budget). Nothing dropped or deleted.
-- Spend: none.
-- Replaces: the synchronous start of every university inside the request call
-- Retires: nothing (registers Throwaway-GitHubRequestRoute as retiring, COORD-S1 release 74)
-- Guards: md5 pre-checks; each edit point found exactly once. Spec: tests/uat/cf-247-s2083-ondemand-async-start-contract.spec.mjs.
-- Rolled-back proof: supabase/tests/s2083_ondemand_async_start.sql (a 10-university request).

set local lock_timeout = '5s';  -- fixed: lock wait for the new table and the function replaces

create table if not exists pipeline.ondemand_request_starts (
  request_id uuid not null references pipeline.ondemand_requests(id),
  provider_id uuid not null,
  state text not null default 'pending' check (state in ('pending', 'started', 'joined', 'refused')),
  reason text,
  run_id uuid,
  queued_at timestamptz not null default now(),
  done_at timestamptz,
  primary key (request_id, provider_id)
);
comment on table pipeline.ondemand_request_starts is 'CF-247 s2083: each on-demand request''s universities, started or joined one per transaction by the workflow dispatcher: pending, started, joined or refused with the reason, and the run.';
create index if not exists ondemand_request_starts_pending_idx on pipeline.ondemand_request_starts (queued_at) where state = 'pending';
alter table pipeline.ondemand_request_starts enable row level security;
revoke all on table pipeline.ondemand_request_starts from public, anon, authenticated;

create or replace function security.ondemand_start_one_v1(p_request uuid, p_provider uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2083: start or join one university's run for one on-demand request (the s1795 and s2081 logic, moved from admin_ondemand_run_v1)
declare q pipeline.ondemand_requests; v_tpl text := 'university.standard'; -- fixed: the university template, as workflow-start uses
        v_stage_steps text[]; v_all boolean; v_reason text; v_open pipeline.university_runs; v_open_steps text[]; a jsonb; v_run uuid; v_state text; v_why text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into q from pipeline.ondemand_requests r where r.id = p_request;
  if q.id is null then raise exception 'INVALID_INPUT: no request' using errcode = '22023'; end if;
  perform 1 from pipeline.ondemand_request_starts s where s.request_id = p_request and s.provider_id = p_provider and s.state = 'pending' for update skip locked;
  if not found then return jsonb_build_object('request', p_request, 'provider_id', p_provider, 'skipped', 'not pending'); end if;
  v_stage_steps := array_remove(q.steps, 'currency_validator');
  v_all := v_stage_steps = (select array_remove(security.ondemand_steps_v1(null), 'currency_validator'));
  v_reason := 'On-demand request ' || q.id || ' (s1795, s2076, s2083)';
  begin
    select * into v_open from pipeline.university_runs u
     where u.provider_id = p_provider and not u.sandbox and u.state not in ('done', 'failed', 'refused') order by u.started_at desc limit 1;
    if v_open.id is not null then
      -- s2081: join only an on-demand run whose own steps are exactly these steps; anything else is refused and the open run is not changed
      if v_open.template_key is null or jsonb_typeof(v_open.stage_state->'ondemand') is distinct from 'object' then
        raise exception 'INCOMPATIBLE_OPEN_RUN: the open run of this university is not an on-demand run (run %)', v_open.id;
      end if;
      v_open_steps := case when jsonb_typeof(v_open.stage_state->'ondemand'->'steps') = 'array'
                           then array(select jsonb_array_elements_text(v_open.stage_state->'ondemand'->'steps')) end;
      if not ((v_open_steps is null and v_all) or (v_open_steps is not null and not v_all and v_open_steps @> v_stage_steps and v_open_steps <@ v_stage_steps)) then
        raise exception 'INCOMPATIBLE_OPEN_RUN: the open run of this university runs other steps (run %, steps %)', v_open.id,
          coalesce(array_to_string(v_open_steps, ', '), 'whole workflow');
      end if;
      update pipeline.university_runs u
         set stage_state = jsonb_set(u.stage_state, '{ondemand,joined_requests}', coalesce(u.stage_state->'ondemand'->'joined_requests', '[]'::jsonb) || jsonb_build_array(q.id)),
             next_at = case when u.next_at is null then null else least(u.next_at, now()) end
       where u.id = v_open.id;
      v_run := v_open.id; v_state := 'joined';
    else
      a := security.university_run_start_v1(p_provider, v_reason);
      v_run := coalesce((a->>'run_id')::uuid, (a->>'run')::uuid, (a->>'id')::uuid);
      if v_run is null then raise exception 'the run did not start'; end if;
      update pipeline.university_runs set trigger = 'on_demand' where id = v_run;
      perform security.workflow_attach_v1(v_run, v_tpl, v_reason);
      update pipeline.university_runs u
         set stage_state = coalesce(u.stage_state, '{}'::jsonb) || jsonb_build_object('ondemand', jsonb_strip_nulls(jsonb_build_object(
               'request', q.id, 'override', true, 'steps', case when v_all then null else to_jsonb(v_stage_steps) end))),
             next_at = now()
       where u.id = v_run;
      v_state := 'started';
    end if;
  exception when others then
    v_state := 'refused'; v_why := left(sqlerrm, 200); v_run := null;
  end;
  update pipeline.ondemand_request_starts s set state = v_state, reason = v_why, run_id = v_run, done_at = now()
   where s.request_id = p_request and s.provider_id = p_provider;
  update pipeline.ondemand_requests r
     set run_ids = case when v_state = 'started' then r.run_ids || v_run else r.run_ids end,
         joined_run_ids = case when v_state = 'joined' then r.joined_run_ids || v_run else r.joined_run_ids end,
         refused = case when v_state = 'refused' then r.refused || jsonb_build_array(jsonb_build_object('provider_id', p_provider, 'refused', v_why)) else r.refused end
   where r.id = p_request;
  return jsonb_build_object('request', p_request, 'provider_id', p_provider, 'state', v_state, 'run', v_run, 'refused', v_why);
end $function$;
comment on function security.ondemand_start_one_v1(uuid, uuid) is
  'CF-247 s2083: starts or joins (exact scope only, s2081) one university''s run for one on-demand request and records it; called by the workflow dispatcher, one per subtransaction.';
revoke all on function security.ondemand_start_one_v1(uuid, uuid) from public, anon, authenticated;

-- guarded edits: an exact fragment, or the text between two markers, each found exactly once in the definition read with its md5
create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2083 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2083 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;
create or replace function pg_temp.cf_edit_between(p_sig regprocedure, p_md5 text, p_from text, p_to text, p_new text)
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); a int; b int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2083 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  if (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from) <> 1 or (length(v_def) - length(replace(v_def, p_to, ''))) / length(p_to) <> 1 then
    raise exception 's2083 pre-check: %: a marker is not found exactly once', p_sig; end if;
  a := strpos(v_def, p_from); b := strpos(v_def, p_to);
  if b <= a then raise exception 's2083 pre-check: %: markers out of order', p_sig; end if;
  execute substr(v_def, 1, a - 1) || p_new || substr(v_def, b);
end $f$;

-- admin_ondemand_run_v1: the per-university loop becomes pending starts; the call returns at once
select pg_temp.cf_edit_between('public.admin_ondemand_run_v1(jsonb,text[],text)'::regprocedure, '96c2681c65ca845b23df89e292b415f8',
$ma$  if cardinality(v_stage_steps) > 0 then
    foreach p in array v_providers loop$ma$,
$mb$  update pipeline.ondemand_requests set run_ids = v_runs, joined_run_ids = v_joined, refused = v_refused, window_id = (v_win->>'id')::uuid where id = v_req;$mb$,
$na$  -- CF-247 s2083 (COORD-S1 release 72): each university is started or joined by the workflow dispatcher, one per transaction
  -- (security.ondemand_start_one_v1), so the request is recorded and answered at once and a slow university never rolls back the others
  if cardinality(v_stage_steps) > 0 then
    insert into pipeline.ondemand_request_starts (request_id, provider_id) select v_req, x from unnest(v_providers) x on conflict do nothing;
  end if;
$na$);
select pg_temp.cf_edit_def('public.admin_ondemand_run_v1(jsonb,text[],text)'::regprocedure,
  md5(replace(pg_get_functiondef('public.admin_ondemand_run_v1(jsonb,text[],text)'::regprocedure), chr(13), '')),
  array[$oa$                            'window', v_win, 'steps', to_jsonb(v_steps), 'stored_only', v_stored, 'route', v_route,$oa$],
  array[$na$                            'window', v_win, 'steps', to_jsonb(v_steps), 'stored_only', v_stored, 'route', v_route,
                            'starting', case when cardinality(v_stage_steps) > 0 then to_jsonb(v_providers) else '[]'::jsonb end,  -- CF-247 s2083$na$]);

-- the dispatcher takes pending starts first, each in its own subtransaction, inside its tick budget
select pg_temp.cf_edit_def('security.workflow_dispatch_tick_v1()'::regprocedure, '988ef252246db650826ced09e64569ab',
  array[$oa$  perform security.workflow_stage_error_watch_v1();$oa$],
  array[$na$  perform security.workflow_stage_error_watch_v1();
  -- CF-247 s2083: pending on-demand starts first, oldest first, one per subtransaction inside the tick budget
  for r in select s.request_id, s.provider_id from pipeline.ondemand_request_starts s where s.state = 'pending' order by s.queued_at, s.request_id, s.provider_id loop
    exit when extract(epoch from clock_timestamp() - t0) >= v_max;
    begin
      v_out := v_out || security.ondemand_start_one_v1(r.request_id, r.provider_id);
    exception when others then
      v_out := v_out || jsonb_build_object('start', r.request_id, 'provider_id', r.provider_id, 'error', left(sqlerrm, 200));
    end;
  end loop;$na$]);

-- settle: a request with a start still pending is not settled
select pg_temp.cf_edit_def('security.ondemand_settle_v1(uuid)'::regprocedure, '41d8ecdd0f2af382b397d936b819b4ae',
  array[$oa$              and not exists (select 1 from pipeline.university_runs u where u.id = any(r.run_ids || r.joined_run_ids) and u.state not in ('done', 'failed', 'refused'))$oa$],
  array[$na$              and not exists (select 1 from pipeline.university_runs u where u.id = any(r.run_ids || r.joined_run_ids) and u.state not in ('done', 'failed', 'refused'))
              and not exists (select 1 from pipeline.ondemand_request_starts s where s.request_id = r.id and s.state = 'pending')  -- CF-247 s2083$na$]);

-- COORD-S1 release 74: the GitHub request route is Throwaway-GitHubRequestRoute (admin repository workflow and script, outside the engine), retiring at
-- the UNTETHER-01 cutover; recorded here so the component register lists it. (Throwaway-BasicAdmitNow registers its own rows in its own migration.)
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, note)
values ('job', 'admin workflow On-demand request (ondemand-request.yml, scripts/ondemand-request.py)', 'L3 publish', 'Admission',
        'Throwaway-GitHubRequestRoute: runs lane request files through the ondemand-run API for lanes without network access', 'retiring', '{}'::text[],
        'ondemand-run API (Engine-OnDemandRunAPI)', 'Throwaway-GitHubRequestRoute',
        'COORD-S1 release 74 (Platform Admin 20 Dec 2026 14:47): temporary, outside the engine and the core inventory; retires at the UNTETHER-01 cutover')
on conflict (kind, name) do update set status = 'retiring', replaced_by = excluded.replaced_by, introduced_in = excluded.introduced_in, note = excluded.note, updated_at = now();
