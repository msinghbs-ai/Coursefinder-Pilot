-- CF-247 s2197 Untether-Cutover (UNTETHER-01 §6, approved by name by the Platform Admin 19 Dec 2026 20:15; phase 5 switch and phase 7 guards;
-- COORD-S1 release 243 §1). Generic platform machinery only: no country, university, address, course code, amount, date or object list.
--   The switch is one fenced, compare-and-set activation of a manifest built from the reviewed inventory (scripts/untether/cutover-manifest.mjs):
--   it switches off the non-core scheduled jobs the manifest names (each must still be in the state the manifest expects), and marks the RETIRE
--   and CONFIG-SOURCE objects it names `retiring` in pipeline.component_register (replaced_by, retire_after = hygiene.retire_after_days). Every
--   prior state is recorded first, in pipeline.untether_cutovers. Only one switch can be live at a time.
--   The rollback returns every job and register row to its recorded prior state, but only where the current state is still what the switch
--   set (compare-and-set), so a later change made by someone else is never overwritten; a mismatch stops the rollback and changes nothing.
--   The rollback also lists every write receipt (pipeline.admin_control_events) between the switch and the rollback, for a person to check
--   each against its page or reverse it through its governed route (release 244 §4); it reverses no value itself.
--   Nothing is dropped: drops come after the 14-day window, by paste file, after a per-object usage check (phase 6).
--   This migration switches nothing on by itself: it only creates the routes. The switch is called once, by S1-Build, at the cutover.
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: untouched (G3). The switch refuses any object in pipeline.consumer_api_baseline.

create table if not exists pipeline.untether_cutovers (
  id             bigserial primary key,
  direction      text not null check (direction in ('switch', 'rollback')),
  of_cutover     bigint references pipeline.untether_cutovers(id),
  manifest_md5   text not null,
  inventory_run  text,
  reason         text not null,
  by_actor       text not null,
  at             timestamptz not null default now(),
  prior          jsonb not null default '{}'::jsonb,
  counts         jsonb not null default '{}'::jsonb,
  rolled_back_at timestamptz
);
comment on table pipeline.untether_cutovers is 'CF-247 s2197 Untether-Cutover (UNTETHER-01 phase 5): one row per switch or rollback. A switch row records the manifest md5, the inventory run it came from, and the prior state of every scheduled job and component register row it changed, so the rollback restores exactly that state (compare-and-set). Written only by security.untether_cutover_switch_v1 and security.untether_cutover_rollback_v1; read with security.untether_cutover_state_v1.';
alter table pipeline.untether_cutovers enable row level security;
revoke all on table pipeline.untether_cutovers from public, anon, authenticated;
revoke all on sequence pipeline.untether_cutovers_id_seq from public, anon, authenticated;

-- ---- the switch -------------------------------------------------------------------------------------------------------------------------
-- p_manifest: { "inventory_run": text, "code_caller_rule": "code-caller-v2", "jobs_off": [{"name": text, "expect_active": bool}],
--               "retiring": [{"kind": text, "name": text, "replaced_by": text}] }
create or replace function security.untether_cutover_switch_v1(p_manifest jsonb, p_reason text, p_by text)
returns jsonb language plpgsql volatile security definer set search_path to ''
as $function$
declare
  v_id bigint; v_md5 text; v_days int; v_job record; v_item jsonb; v_row pipeline.component_register%rowtype; v_found boolean;
  v_prior_jobs jsonb := '[]'::jsonb; v_prior_reg jsonb := '[]'::jsonb; v_cron_before int; v_cron_after int;
  v_off int := 0; v_marked int := 0; v_already int := 0; v_tag text;
begin
  if coalesce(btrim(p_reason), '') = '' or coalesce(btrim(p_by), '') = '' then raise exception 'INVALID_INPUT: reason and actor are required'; end if;
  if jsonb_typeof(p_manifest -> 'jobs_off') is distinct from 'array' or jsonb_typeof(p_manifest -> 'retiring') is distinct from 'array' then
    raise exception 'INVALID_INPUT: the manifest needs the arrays jobs_off and retiring';
  end if;
  -- COORD-S1 release 250 §2: only a manifest generated after the code-caller rule (nothing a screen, a Worker, a workflow or a live edge
  -- function calls is marked retiring) is accepted
  -- COORD-S1 release 253 §3: v2 also keeps anything a script names, and any scheduled job a code file names (scripts/untether/cutover-manifest.mjs)
  if p_manifest ->> 'code_caller_rule' is distinct from 'code-caller-v2' then
    raise exception 'INVALID_INPUT: the manifest was not generated with the code-caller rule (code-caller-v2); regenerate it';
  end if;
  -- the fence: one live switch at a time (serialised by the lock, refused while another switch is not rolled back)
  lock table pipeline.untether_cutovers in exclusive mode;
  if exists (select 1 from pipeline.untether_cutovers where direction = 'switch' and rolled_back_at is null) then
    raise exception 'UNTETHER_CUTOVER_FENCE: a switch is already live; roll it back first';
  end if;
  -- G3: no consumer API object is ever marked
  if exists (select 1 from jsonb_array_elements(p_manifest -> 'retiring') e join pipeline.consumer_api_baseline b
             on b.kind = e ->> 'kind' and (b.name = e ->> 'name' or split_part(b.name, '(', 1) = e ->> 'name')) then
    raise exception 'UNTETHER_CUTOVER_G3: the manifest names a consumer API object (G3)';
  end if;
  v_md5 := md5(p_manifest::text);
  v_days := security.pipeline_num_v1('hygiene.retire_after_days', 14)::int;
  select count(*) into v_cron_before from cron.job where active;
  insert into pipeline.untether_cutovers (direction, manifest_md5, inventory_run, reason, by_actor)
  values ('switch', v_md5, p_manifest ->> 'inventory_run', p_reason, p_by) returning id into v_id;
  v_tag := format('[untether-cutover %s]', v_id);

  -- scheduled jobs: compare-and-set against the state the manifest expects, then off
  for v_item in select * from jsonb_array_elements(p_manifest -> 'jobs_off') loop
    select jobid, jobname, active into v_job from cron.job where jobname = v_item ->> 'name';
    if not found then raise exception 'UNTETHER_CUTOVER_CAS: job % does not exist', v_item ->> 'name'; end if;
    if v_job.active is distinct from coalesce((v_item ->> 'expect_active')::boolean, v_job.active) then
      raise exception 'UNTETHER_CUTOVER_CAS: job % is not in the state the manifest expects', v_item ->> 'name';
    end if;
    v_prior_jobs := v_prior_jobs || jsonb_build_object('name', v_job.jobname, 'jobid', v_job.jobid, 'active', v_job.active);
    if v_job.active then perform cron.alter_job(v_job.jobid, active := false); v_off := v_off + 1; end if;
  end loop;

  -- component register: retiring, with the prior row recorded (null when the object was not registered)
  for v_item in select * from jsonb_array_elements(p_manifest -> 'retiring') loop
    if coalesce(v_item ->> 'kind', '') = '' or coalesce(v_item ->> 'name', '') = '' or coalesce(v_item ->> 'replaced_by', '') = '' then
      raise exception 'INVALID_INPUT: every retiring item needs kind, name and replaced_by';
    end if;
    select * into v_row from pipeline.component_register where kind = v_item ->> 'kind' and name = v_item ->> 'name';
    v_found := found;
    if v_found and v_row.status in ('retiring', 'retired') then v_already := v_already + 1; continue; end if;
    v_prior_reg := v_prior_reg || jsonb_build_object('kind', v_item ->> 'kind', 'name', v_item ->> 'name',
      'row', case when v_found then jsonb_build_object('status', v_row.status, 'replaced_by', v_row.replaced_by, 'retire_after', v_row.retire_after, 'note', v_row.note) end);
    insert into pipeline.component_register as r (kind, name, layer, purpose, status, replaced_by, retire_after, note, updated_at)
    values (v_item ->> 'kind', v_item ->> 'name', 'Platform', 'registered at the Untether cutover', 'retiring', v_item ->> 'replaced_by',
            current_date + v_days, v_tag, now())
    on conflict (kind, name) do update set status = 'retiring', replaced_by = excluded.replaced_by, retire_after = excluded.retire_after,
      note = btrim(coalesce(r.note, '') || ' ' || v_tag), updated_at = now();
    v_marked := v_marked + 1;
  end loop;

  select count(*) into v_cron_after from cron.job where active;
  if v_cron_after > v_cron_before then raise exception 'UNTETHER_CUTOVER: active cron rose (% -> %)', v_cron_before, v_cron_after; end if;
  update pipeline.untether_cutovers set prior = jsonb_build_object('jobs', v_prior_jobs, 'register', v_prior_reg),
    counts = jsonb_build_object('jobs_named', jsonb_array_length(p_manifest -> 'jobs_off'), 'jobs_switched_off', v_off,
      'retiring_named', jsonb_array_length(p_manifest -> 'retiring'), 'register_marked', v_marked, 'register_already_retiring', v_already,
      'cron_active_before', v_cron_before, 'cron_active_after', v_cron_after, 'retire_after_days', v_days)
  where id = v_id;
  return (select jsonb_build_object('cutover', id, 'manifest_md5', manifest_md5) || counts from pipeline.untether_cutovers where id = v_id);
end
$function$;
revoke all on function security.untether_cutover_switch_v1(jsonb, text, text) from public, anon, authenticated;
grant execute on function security.untether_cutover_switch_v1(jsonb, text, text) to service_role;

-- ---- the rollback -----------------------------------------------------------------------------------------------------------------------
create or replace function security.untether_cutover_rollback_v1(p_cutover bigint, p_reason text, p_by text)
returns jsonb language plpgsql volatile security definer set search_path to ''
as $function$
declare
  v_run pipeline.untether_cutovers%rowtype; v_item jsonb; v_job record; v_row pipeline.component_register%rowtype; v_tag text;
  v_jobs int := 0; v_restored int := 0; v_unregistered int := 0; v_id bigint; v_receipts jsonb;
begin
  if coalesce(btrim(p_reason), '') = '' or coalesce(btrim(p_by), '') = '' then raise exception 'INVALID_INPUT: reason and actor are required'; end if;
  lock table pipeline.untether_cutovers in exclusive mode;
  select * into v_run from pipeline.untether_cutovers where id = p_cutover and direction = 'switch';
  if not found then raise exception 'INVALID_INPUT: no switch %', p_cutover; end if;
  if v_run.rolled_back_at is not null then raise exception 'UNTETHER_CUTOVER_FENCE: switch % is already rolled back', p_cutover; end if;
  v_tag := format('[untether-cutover %s]', p_cutover);

  for v_item in select * from jsonb_array_elements(v_run.prior -> 'jobs') loop
    select jobid, active into v_job from cron.job where jobid = (v_item ->> 'jobid')::bigint;
    if not found then raise exception 'UNTETHER_CUTOVER_CAS: job % no longer exists', v_item ->> 'name'; end if;
    if (v_item ->> 'active')::boolean and v_job.active then raise exception 'UNTETHER_CUTOVER_CAS: job % was switched on since the switch', v_item ->> 'name'; end if;
    if (v_item ->> 'active')::boolean then perform cron.alter_job(v_job.jobid, active := true); v_jobs := v_jobs + 1; end if;
  end loop;

  for v_item in select * from jsonb_array_elements(v_run.prior -> 'register') loop
    select * into v_row from pipeline.component_register where kind = v_item ->> 'kind' and name = v_item ->> 'name';
    if not found or v_row.status <> 'retiring' or position(v_tag in coalesce(v_row.note, '')) = 0 then
      raise exception 'UNTETHER_CUTOVER_CAS: register row % % changed since the switch', v_item ->> 'kind', v_item ->> 'name';
    end if;
    if v_item -> 'row' is null or jsonb_typeof(v_item -> 'row') = 'null' then
      -- the switch registered it; the rollback returns the register to having no row for it
      delete from pipeline.component_register where kind = v_item ->> 'kind' and name = v_item ->> 'name';
      v_unregistered := v_unregistered + 1;
    else
      update pipeline.component_register set status = v_item -> 'row' ->> 'status', replaced_by = v_item -> 'row' ->> 'replaced_by',
        retire_after = (v_item -> 'row' ->> 'retire_after')::date, note = v_item -> 'row' ->> 'note', updated_at = now()
      where kind = v_item ->> 'kind' and name = v_item ->> 'name';
      v_restored := v_restored + 1;
    end if;
  end loop;

  -- release 244 §4: every write receipt between the switch and the rollback is listed with the rollback, so each is checked against its
  -- page or reversed through its governed route (write_receipt_reverse_v1, value_withdraw_v1); the rollback itself reverses no value
  select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'area', e.area, 'action', e.action, 'target', e.target, 'at', e.created_at) order by e.id), '[]'::jsonb)
    into v_receipts from pipeline.admin_control_events e where e.created_at >= v_run.at;
  update pipeline.untether_cutovers set rolled_back_at = now() where id = p_cutover;
  insert into pipeline.untether_cutovers (direction, of_cutover, manifest_md5, inventory_run, reason, by_actor, prior, counts)
  values ('rollback', p_cutover, v_run.manifest_md5, v_run.inventory_run, p_reason, p_by, jsonb_build_object('receipts_since_switch', v_receipts),
          jsonb_build_object('jobs_switched_on', v_jobs, 'register_restored', v_restored, 'register_unregistered', v_unregistered,
                             'receipts_since_switch', jsonb_array_length(v_receipts)))
  returning id into v_id;
  return jsonb_build_object('rollback', v_id, 'of_cutover', p_cutover, 'jobs_switched_on', v_jobs, 'register_restored', v_restored,
                            'register_unregistered', v_unregistered, 'receipts_since_switch', jsonb_array_length(v_receipts));
end
$function$;
revoke all on function security.untether_cutover_rollback_v1(bigint, text, text) from public, anon, authenticated;
grant execute on function security.untether_cutover_rollback_v1(bigint, text, text) to service_role;

-- ---- the read: what is live, and the counts a rehearsal compares ----------------------------------------------------------------------
create or replace function security.untether_cutover_state_v1()
returns jsonb language sql stable security definer set search_path to ''
as $function$
  select jsonb_build_object(
    'live_switch', (select id from pipeline.untether_cutovers where direction = 'switch' and rolled_back_at is null order by id desc limit 1),
    'cron_active', (select count(*) from cron.job where active),
    'register', (select jsonb_object_agg(status, n) from (select status, count(*) n from pipeline.component_register group by status) s),
    'register_md5', (select md5(string_agg(concat_ws('|', kind, name, status, replaced_by, retire_after, note), E'\n' order by kind, name)) from pipeline.component_register),
    'cron_md5', (select md5(string_agg(concat_ws('|', jobname, active), E'\n' order by jobname)) from cron.job));
$function$;
revoke all on function security.untether_cutover_state_v1() from public, anon, authenticated;
grant execute on function security.untether_cutover_state_v1() to service_role;
