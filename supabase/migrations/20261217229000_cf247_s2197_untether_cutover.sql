-- CF-247 s2197 Untether-Cutover (UNTETHER-01 §6, approved by name by the Platform Admin 19 Dec 2026 20:15; phase 5 switch and phase 7 guards;
-- COORD-S1 release 243 §1). Generic platform machinery only: no country, university, address, course code, amount, date or object list.
--   The switch is one fenced, compare-and-set activation of a manifest built from the reviewed inventory (scripts/untether/cutover-manifest.mjs):
--   it switches off the non-core scheduled jobs the manifest names (each, and each read pointer, must still be in the state the manifest
--   expects, or nothing is written), and marks the RETIRE
--   and CONFIG-SOURCE objects it names `retiring` in pipeline.component_register (replaced_by, retire_after = hygiene.retire_after_days). Every
--   prior state is recorded first, in pipeline.untether_cutovers. One switch runs at a time; steps stack (321 §5).
--   The rollback returns every job and register row to its recorded prior state, but only where the current state is still what the switch
--   set (compare-and-set), so a later change made by someone else is never overwritten; a mismatch is skipped and listed (258 §1 (a)).
--   The rollback also lists every write receipt (pipeline.admin_control_events) between the switch and the rollback, for a person to check
--   each against its page or reverse it through its governed route (release 244 §4); it reverses no value itself.
--   Nothing is dropped: drops come after the 14-day window, by paste file, after a per-object usage check (phase 6).
--   This migration switches nothing on by itself: it only creates the routes. The switch is called by S1-Build, once per cutover step.
--   Step 2 and later (COORD-S1 releases 320 §2, 321 §2 and §5; 258 §1 (a)):
--   * The read pointer (pipeline.untether_read_pointers): which reader answers one (operation, subject) pair: 'old' (today's reader) or 'core'
--     (the reader container's operation). A pair with no row, or read with any of the four things it was proved on changed (the stored copy's
--     SHA-256, the registration, the rule-set version, the reader build), is 'old' (security.untether_read_route_v1; release 324 §2 (b)).
--     Rows are written only by the switch from its manifest (`pointers`), never by this migration: the table starts empty, so every pair is
--     'old'. No operation, university, list or count is named here.
--   * Real compare-and-set (release 324 §2 (c)): each pointer in the manifest names the state it expects (no row, or the row's route and its
--     four proof values), as each job names expect_active. The whole manifest is compared before anything is written; one difference refuses
--     the whole switch, and nothing is overwritten.
--   * A manifest that names the same pair, job or register object twice is refused as a whole before any write; each rollback restores in
--     reverse order of writing (release 324 §2 (a)).
--   * Steps stack: a later switch stands on the earlier ones still live (one switch runs at a time, under the table lock; the same manifest twice
--     is refused). Each rollback undoes its own step only, latest first.
--   * The rollback cannot be refused by register or job rows: restoring the read pointers is its own first step and depends on no other row; a
--     job or register row changed since the switch is then skipped and listed in the rollback receipt, never raised.
--     A register row counts as unchanged only when it is exactly the row the switch left (status, replaced_by, retire_after and note, recorded
--     by the switch as `after`; release 324 §2 (d)).
--   * COORD-S1 release 327 §6 (a): security.carry_forward_module_decision_v1 loses its default public execute right (it writes nothing; its one
--     caller is a security definer function). Rights only; its body is unchanged.
--   * Step 2 (fee) dispatcher (releases 320 §2 (a) to (c), 321 §2): public.svc_untether_read_route_v1 is the edge functions' entry point to the
--     route (the gateway serves the public schema only). It answers whether a core pointer exists for the pair at all (so a caller reads its rule
--     keys only then), and the route for the copy, registration and rule set it is given, read on the confirmed intended reader build
--     (security.reader_build_intended_v1); with no confirmed build the route is old. Service role only; it writes nothing.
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
alter table pipeline.untether_cutovers add column if not exists stands_on bigint references pipeline.untether_cutovers(id);

create table if not exists pipeline.untether_read_pointers (
  operation      text not null,
  subject_kind   text not null,
  subject_key    text not null,
  route          text not null default 'old' check (route in ('old', 'core')),
  copy_digest    text,
  registration   text,
  rule_set_version text,
  reader_build   text,
  proof          jsonb not null default '{}'::jsonb,
  set_by_cutover bigint references pipeline.untether_cutovers(id),
  updated_at     timestamptz not null default now(),
  primary key (operation, subject_kind, subject_key),
  -- COORD-S1 release 324 §2 (b): a core row names all four things it was proved on
  check (route = 'old' or (copy_digest ~ '^[0-9a-f]{64}$' and coalesce(btrim(registration), '') <> '' and coalesce(btrim(rule_set_version), '') <> ''
                           and coalesce(btrim(reader_build), '') <> ''))
);
comment on table pipeline.untether_read_pointers is 'CF-247 s2197 Untether-Cutover step 2 (COORD-S1 releases 320 §2 (a), 321 §2, 324 §2 (b)): the dispatch pointer. One row a (reader operation, subject kind, subject key) pair: route old (today''s reader) or core (the reader container operation), with the four things the pair was proved on: the SHA-256 of the stored copy, the registration, the rule-set version and the reader build. A pair with no row, or read with any of the four changed, is old (security.untether_read_route_v1). Written only by security.untether_cutover_switch_v1 from its manifest (compare-and-set against the state the manifest expects) and restored first by security.untether_cutover_rollback_v1; no name is written in code.';
alter table pipeline.untether_read_pointers enable row level security;
revoke all on table pipeline.untether_read_pointers from public, anon, authenticated;

create or replace function security.untether_read_route_v1(p_operation text, p_subject_kind text, p_subject_key text, p_copy_digest text,
                                                           p_registration text, p_rule_set_version text, p_reader_build text)
returns text language sql stable security definer set search_path to ''
as $function$
  -- 'core' only for a pair switched to core and read with all four things it was proved on: the stored copy, the registration, the rule-set
  -- version and the reader build (releases 321 §2 and 324 §2 (b)); any of them changed, or not given, falls back to old
  select coalesce((select 'core' from pipeline.untether_read_pointers p
                    where p.operation = p_operation and p.subject_kind = p_subject_kind and p.subject_key = p_subject_key and p.route = 'core'
                      and p_copy_digest is not null and p.copy_digest = lower(p_copy_digest)
                      and p_registration is not null and p.registration = p_registration
                      and p_rule_set_version is not null and p.rule_set_version = p_rule_set_version
                      and p_reader_build is not null and p.reader_build = p_reader_build), 'old');
$function$;
revoke all on function security.untether_read_route_v1(text, text, text, text, text, text, text) from public, anon, authenticated;
grant execute on function security.untether_read_route_v1(text, text, text, text, text, text, text) to service_role;
comment on function security.untether_read_route_v1(text, text, text, text, text, text, text) is 'CF-247 s2197 Untether-Cutover step 2 (COORD-S1 releases 321 §2, 324 §2 (b)): the dispatcher''s route for one pair: core only when the pointer says core and the stored copy digest, the registration, the rule-set version and the reader build all match what it was proved on; otherwise old (today''s reader).';

-- the edge functions' entry point (the API gateway serves only the public schema): candidate (a core row exists for the pair) and the route
-- for the given proof values, read on the confirmed intended reader build, which the caller then requires of the signed answer
create or replace function public.svc_untether_read_route_v1(p_operation text, p_subject_kind text, p_subject_key text, p_copy_digest text,
                                                             p_registration text, p_rule_set_version text)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare v_build text := security.reader_build_intended_v1() ->> 'build'; v_candidate boolean; v_route text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  select exists (select 1 from pipeline.untether_read_pointers p where p.operation = p_operation and p.subject_kind = p_subject_kind
                   and p.subject_key = p_subject_key and p.route = 'core') into v_candidate;
  if not v_candidate then return jsonb_build_object('candidate', false, 'route', 'old', 'why', 'NO_CORE_POINTER'); end if;
  if v_build is null then return jsonb_build_object('candidate', true, 'route', 'old', 'why', 'NO_CONFIRMED_READER_BUILD'); end if;
  v_route := security.untether_read_route_v1(p_operation, p_subject_kind, p_subject_key, p_copy_digest, p_registration, p_rule_set_version, v_build);
  return jsonb_build_object('candidate', true, 'route', v_route, 'reader_build', case when v_route = 'core' then v_build end,
                            'why', case when v_route = 'core' then null else 'PROOF_CHANGED' end);
end
$function$;
revoke all on function public.svc_untether_read_route_v1(text, text, text, text, text, text) from public, anon, authenticated;
grant execute on function public.svc_untether_read_route_v1(text, text, text, text, text, text) to service_role;
comment on function public.svc_untether_read_route_v1(text, text, text, text, text, text) is 'CF-247 s2197 Untether-Cutover step 2 (COORD-S1 releases 320 §2 (b), 321 §2): the edge functions'' entry point to security.untether_read_route_v1. candidate says whether any core pointer exists for the pair; route is core only for the given copy, registration and rule set on the confirmed intended reader build (returned, so the caller requires it of the signed answer); otherwise old. Writes nothing.';

-- ---- the switch -------------------------------------------------------------------------------------------------------------------------
-- p_manifest: { "inventory_run": text, "code_caller_rule": "code-caller-v2", "jobs_off": [{"name": text, "expect_active": bool}],
--               "retiring": [{"kind": text, "name": text, "replaced_by": text}],
--               "pointers": [{"operation": text, "subject_kind": text, "subject_key": text, "route": "old"|"core", "copy_digest": text,
--                             "registration": text, "rule_set_version": text, "reader_build": text, "proof": {},
--                             "expect": null | {"route": text, "copy_digest": text, "registration": text, "rule_set_version": text, "reader_build": text}}] }
--   pointers is optional (empty: no pointer changes). Real compare-and-set (COORD-S1 release 324 §2 (c)): every pointer names the state it
--   expects (expect null: no row for the pair), as every job names expect_active; the whole manifest is checked before anything is written,
--   and if any pointer or job differs from what the manifest expects, the whole switch is refused and nothing is overwritten.
--   A manifest that names the same pointer pair, job or register object twice is refused as a whole before any write (324 §2 (a)).
create or replace function security.untether_cutover_switch_v1(p_manifest jsonb, p_reason text, p_by text)
returns jsonb language plpgsql volatile security definer set search_path to ''
as $function$
declare
  v_id bigint; v_md5 text; v_days int; v_job record; v_item jsonb; v_row pipeline.component_register%rowtype; v_found boolean;
  v_prior_jobs jsonb := '[]'::jsonb; v_prior_reg jsonb := '[]'::jsonb; v_cron_before int; v_cron_after int;
  v_off int := 0; v_marked int := 0; v_already int := 0; v_tag text; v_on bigint; v_ptr pipeline.untether_read_pointers%rowtype;
  v_prior_ptr jsonb := '[]'::jsonb; v_ptrs int := 0; v_after jsonb;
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
  if p_manifest ? 'pointers' and jsonb_typeof(p_manifest -> 'pointers') is distinct from 'array' then
    raise exception 'INVALID_INPUT: pointers must be an array';
  end if;
  -- the shape of every pointer, before anything is read or written (release 324 §2 (b) and (c))
  for v_item in select * from jsonb_array_elements(coalesce(p_manifest -> 'pointers', '[]'::jsonb)) loop
    if jsonb_typeof(v_item) is distinct from 'object' or coalesce(v_item ->> 'operation', '') = '' or coalesce(v_item ->> 'subject_kind', '') = ''
       or coalesce(v_item ->> 'subject_key', '') = '' or coalesce(v_item ->> 'route', '') not in ('old', 'core')
       or (v_item ->> 'route' = 'core' and (coalesce(v_item ->> 'copy_digest', '') !~ '^[0-9a-f]{64}$' or coalesce(btrim(v_item ->> 'registration'), '') = ''
                                            or coalesce(btrim(v_item ->> 'rule_set_version'), '') = '' or coalesce(btrim(v_item ->> 'reader_build'), '') = '')) then
      raise exception 'INVALID_INPUT: every pointer needs operation, subject_kind, subject_key, a route old or core, and for core the copy digest, registration, rule-set version and reader build it was proved on';
    end if;
    if not (v_item ? 'expect') or jsonb_typeof(v_item -> 'expect') not in ('null', 'object') then
      raise exception 'INVALID_INPUT: every pointer names the state it expects (expect: null for no row, or the row''s route, copy_digest, registration, rule_set_version and reader_build)';
    end if;
  end loop;
  for v_item in select * from jsonb_array_elements(p_manifest -> 'jobs_off') loop
    if coalesce(v_item ->> 'name', '') = '' or jsonb_typeof(v_item -> 'expect_active') is distinct from 'boolean' then
      raise exception 'INVALID_INPUT: every job names the state it expects (name and expect_active)';
    end if;
  end loop;
  -- release 324 §2 (a): a manifest that names the same pair, job or register object twice is refused as a whole, before any write
  if (select count(*) <> count(distinct (e ->> 'operation', e ->> 'subject_kind', e ->> 'subject_key'))
        from jsonb_array_elements(coalesce(p_manifest -> 'pointers', '[]'::jsonb)) e)
     or (select count(*) <> count(distinct e ->> 'name') from jsonb_array_elements(p_manifest -> 'jobs_off') e)
     or (select count(*) <> count(distinct (e ->> 'kind', e ->> 'name')) from jsonb_array_elements(p_manifest -> 'retiring') e) then
    raise exception 'UNTETHER_CUTOVER_DUPLICATE: the manifest names the same pointer pair, job or register object twice; nothing was written';
  end if;
  -- the fence (COORD-S1 release 321 §5): one switch runs at a time (the lock); a later step stands on the earlier steps still live; the same
  -- manifest is never switched twice while live
  lock table pipeline.untether_cutovers in exclusive mode;
  if exists (select 1 from pipeline.untether_cutovers where direction = 'switch' and rolled_back_at is null and manifest_md5 = md5(p_manifest::text)) then
    raise exception 'UNTETHER_CUTOVER_FENCE: this step is already live; roll it back first';
  end if;
  select max(id) into v_on from pipeline.untether_cutovers where direction = 'switch' and rolled_back_at is null;
  -- G3: no consumer API object is ever marked
  if exists (select 1 from jsonb_array_elements(p_manifest -> 'retiring') e join pipeline.consumer_api_baseline b
             on b.kind = e ->> 'kind' and (b.name = e ->> 'name' or split_part(b.name, '(', 1) = e ->> 'name')) then
    raise exception 'UNTETHER_CUTOVER_G3: the manifest names a consumer API object (G3)';
  end if;
  -- release 324 §2 (c): real compare-and-set. Every pointer and every job is compared with the state the manifest expects, under a row lock,
  -- before anything is written; one difference refuses the whole switch and nothing is overwritten
  for v_item in select * from jsonb_array_elements(coalesce(p_manifest -> 'pointers', '[]'::jsonb)) loop
    select * into v_ptr from pipeline.untether_read_pointers
     where operation = v_item ->> 'operation' and subject_kind = v_item ->> 'subject_kind' and subject_key = v_item ->> 'subject_key' for update;
    v_found := found;
    if (jsonb_typeof(v_item -> 'expect') = 'null' and v_found)
       or (jsonb_typeof(v_item -> 'expect') = 'object' and (not v_found
           or jsonb_build_object('route', v_ptr.route, 'copy_digest', v_ptr.copy_digest, 'registration', v_ptr.registration,
                                 'rule_set_version', v_ptr.rule_set_version, 'reader_build', v_ptr.reader_build)
              is distinct from jsonb_build_object('route', v_item -> 'expect' ->> 'route', 'copy_digest', v_item -> 'expect' ->> 'copy_digest',
                                 'registration', v_item -> 'expect' ->> 'registration', 'rule_set_version', v_item -> 'expect' ->> 'rule_set_version',
                                 'reader_build', v_item -> 'expect' ->> 'reader_build'))) then
      raise exception 'UNTETHER_CUTOVER_CAS: pointer %/%/% is not in the state the manifest expects; nothing was written',
        v_item ->> 'operation', v_item ->> 'subject_kind', v_item ->> 'subject_key';
    end if;
  end loop;
  for v_item in select * from jsonb_array_elements(p_manifest -> 'jobs_off') loop
    select jobid, jobname, active into v_job from cron.job where jobname = v_item ->> 'name';
    if not found then raise exception 'UNTETHER_CUTOVER_CAS: job % does not exist; nothing was written', v_item ->> 'name'; end if;
    if v_job.active is distinct from (v_item ->> 'expect_active')::boolean then
      raise exception 'UNTETHER_CUTOVER_CAS: job % is not in the state the manifest expects; nothing was written', v_item ->> 'name';
    end if;
  end loop;
  v_md5 := md5(p_manifest::text);
  v_days := security.pipeline_num_v1('hygiene.retire_after_days', 14)::int;
  select count(*) into v_cron_before from cron.job where active;
  insert into pipeline.untether_cutovers (direction, manifest_md5, inventory_run, reason, by_actor, stands_on)
  values ('switch', v_md5, p_manifest ->> 'inventory_run', p_reason, p_by, v_on) returning id into v_id;
  v_tag := format('[untether-cutover %s]', v_id);

  -- read pointers (releases 321 §2, 324 §2): every pair was compared with its expected state above (row locked); the prior row is recorded in
  -- the order written, then set with the four things it was proved on
  for v_item in select * from jsonb_array_elements(coalesce(p_manifest -> 'pointers', '[]'::jsonb)) loop
    select * into v_ptr from pipeline.untether_read_pointers
     where operation = v_item ->> 'operation' and subject_kind = v_item ->> 'subject_kind' and subject_key = v_item ->> 'subject_key' for update;
    v_found := found;
    v_prior_ptr := v_prior_ptr || jsonb_build_object('operation', v_item ->> 'operation', 'subject_kind', v_item ->> 'subject_kind',
      'subject_key', v_item ->> 'subject_key', 'row', case when v_found then jsonb_build_object('route', v_ptr.route, 'copy_digest', v_ptr.copy_digest,
      'registration', v_ptr.registration, 'rule_set_version', v_ptr.rule_set_version, 'reader_build', v_ptr.reader_build,
      'proof', v_ptr.proof, 'set_by_cutover', v_ptr.set_by_cutover) end);
    insert into pipeline.untether_read_pointers as p (operation, subject_kind, subject_key, route, copy_digest, registration, rule_set_version, reader_build,
                                                      proof, set_by_cutover, updated_at)
    values (v_item ->> 'operation', v_item ->> 'subject_kind', v_item ->> 'subject_key', v_item ->> 'route', nullif(lower(v_item ->> 'copy_digest'), ''),
            nullif(btrim(v_item ->> 'registration'), ''), nullif(btrim(v_item ->> 'rule_set_version'), ''), nullif(btrim(v_item ->> 'reader_build'), ''),
            coalesce(v_item -> 'proof', '{}'::jsonb), v_id, now())
    on conflict (operation, subject_kind, subject_key) do update set route = excluded.route, copy_digest = excluded.copy_digest,
      registration = excluded.registration, rule_set_version = excluded.rule_set_version, reader_build = excluded.reader_build,
      proof = excluded.proof, set_by_cutover = excluded.set_by_cutover, updated_at = now();
    v_ptrs := v_ptrs + 1;
  end loop;

  -- scheduled jobs: each was compared with the state the manifest expects above; switched off now
  for v_item in select * from jsonb_array_elements(p_manifest -> 'jobs_off') loop
    select jobid, jobname, active into v_job from cron.job where jobname = v_item ->> 'name';
    if not found or v_job.active is distinct from (v_item ->> 'expect_active')::boolean then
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
    insert into pipeline.component_register as r (kind, name, layer, purpose, status, replaced_by, retire_after, note, updated_at)
    values (v_item ->> 'kind', v_item ->> 'name', 'Platform', 'registered at the Untether cutover', 'retiring', v_item ->> 'replaced_by',
            current_date + v_days, v_tag, now())
    on conflict (kind, name) do update set status = 'retiring', replaced_by = excluded.replaced_by, retire_after = excluded.retire_after,
      note = btrim(coalesce(r.note, '') || ' ' || v_tag), updated_at = now()
    returning jsonb_build_object('status', r.status, 'replaced_by', r.replaced_by, 'retire_after', r.retire_after, 'note', r.note) into v_after;
    -- the row before the switch (null when the object was not registered) and, release 324 §2 (d), the row exactly as the switch left it
    v_prior_reg := v_prior_reg || jsonb_build_object('kind', v_item ->> 'kind', 'name', v_item ->> 'name',
      'row', case when v_found then jsonb_build_object('status', v_row.status, 'replaced_by', v_row.replaced_by, 'retire_after', v_row.retire_after, 'note', v_row.note) end,
      'after', v_after);
    v_marked := v_marked + 1;
  end loop;

  select count(*) into v_cron_after from cron.job where active;
  if v_cron_after > v_cron_before then raise exception 'UNTETHER_CUTOVER: active cron rose (% -> %)', v_cron_before, v_cron_after; end if;
  update pipeline.untether_cutovers set prior = jsonb_build_object('pointers', v_prior_ptr, 'jobs', v_prior_jobs, 'register', v_prior_reg),
    counts = jsonb_build_object('stands_on', v_on, 'pointers_set', v_ptrs, 'jobs_named', jsonb_array_length(p_manifest -> 'jobs_off'), 'jobs_switched_off', v_off,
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
  v_jobs int := 0; v_restored int := 0; v_unregistered int := 0; v_ptrs int := 0; v_id bigint; v_receipts jsonb; v_skipped jsonb := '[]'::jsonb;
  v_order jsonb := '[]'::jsonb; v_found boolean;
begin
  if coalesce(btrim(p_reason), '') = '' or coalesce(btrim(p_by), '') = '' then raise exception 'INVALID_INPUT: reason and actor are required'; end if;
  lock table pipeline.untether_cutovers in exclusive mode;
  select * into v_run from pipeline.untether_cutovers where id = p_cutover and direction = 'switch';
  if not found then raise exception 'INVALID_INPUT: no switch %', p_cutover; end if;
  if v_run.rolled_back_at is not null then raise exception 'UNTETHER_CUTOVER_FENCE: switch % is already rolled back', p_cutover; end if;
  -- release 321 §5: each rollback undoes its own step only, latest first
  if exists (select 1 from pipeline.untether_cutovers where direction = 'switch' and rolled_back_at is null and id > p_cutover) then
    raise exception 'UNTETHER_CUTOVER_FENCE: a later step stands on switch %; roll the latest back first', p_cutover;
  end if;
  v_tag := format('[untether-cutover %s]', p_cutover);

  -- step 1 (release 258 §1 (a)): the read pointers go back to their prior state first, whatever any job or register row says. Every step of
  -- the rollback restores in reverse order of writing (release 324 §2 (a)), so no shape of a step can leave a pair on core
  for v_item in select e.v from jsonb_array_elements(coalesce(v_run.prior -> 'pointers', '[]'::jsonb)) with ordinality e(v, ord) order by e.ord desc loop
    if v_item -> 'row' is null or jsonb_typeof(v_item -> 'row') = 'null' then
      -- the switch wrote the first row of this pair: back to old, the route of a pair with no row
      update pipeline.untether_read_pointers set route = 'old', copy_digest = null, registration = null, rule_set_version = null, reader_build = null,
        proof = jsonb_build_object('rolled_back_from', p_cutover), set_by_cutover = null, updated_at = now()
       where operation = v_item ->> 'operation' and subject_kind = v_item ->> 'subject_kind' and subject_key = v_item ->> 'subject_key';
    else
      update pipeline.untether_read_pointers set route = v_item -> 'row' ->> 'route', copy_digest = v_item -> 'row' ->> 'copy_digest',
        registration = v_item -> 'row' ->> 'registration', rule_set_version = v_item -> 'row' ->> 'rule_set_version',
        reader_build = v_item -> 'row' ->> 'reader_build',
        proof = coalesce(v_item -> 'row' -> 'proof', '{}'::jsonb), set_by_cutover = (v_item -> 'row' ->> 'set_by_cutover')::bigint, updated_at = now()
       where operation = v_item ->> 'operation' and subject_kind = v_item ->> 'subject_kind' and subject_key = v_item ->> 'subject_key';
    end if;
    v_ptrs := v_ptrs + 1;
    v_order := v_order || to_jsonb(concat_ws('/', v_item ->> 'operation', v_item ->> 'subject_kind', v_item ->> 'subject_key'));
  end loop;

  -- step 2: scheduled jobs back on where the switch turned them off; one changed since the switch is skipped and listed
  for v_item in select e.v from jsonb_array_elements(coalesce(v_run.prior -> 'jobs', '[]'::jsonb)) with ordinality e(v, ord) order by e.ord desc loop
    select jobid, active into v_job from cron.job where jobid = (v_item ->> 'jobid')::bigint;
    if not found then
      v_skipped := v_skipped || jsonb_build_object('kind', 'job', 'name', v_item ->> 'name', 'why', 'no longer exists'); continue;
    end if;
    if (v_item ->> 'active')::boolean and v_job.active then
      v_skipped := v_skipped || jsonb_build_object('kind', 'job', 'name', v_item ->> 'name', 'why', 'switched on since the switch'); continue;
    end if;
    if (v_item ->> 'active')::boolean then perform cron.alter_job(v_job.jobid, active := true); v_jobs := v_jobs + 1; end if;
  end loop;

  -- step 3: register rows back where they are still exactly as the switch left them (release 324 §2 (d): status, replaced_by, retire_after and
  -- note all equal to the row the switch recorded); one changed since (a later retire_after, another replaced_by, words added to the note, a
  -- deleted row) is skipped and listed, never overwritten or raised
  for v_item in select e.v from jsonb_array_elements(coalesce(v_run.prior -> 'register', '[]'::jsonb)) with ordinality e(v, ord) order by e.ord desc loop
    select * into v_row from pipeline.component_register where kind = v_item ->> 'kind' and name = v_item ->> 'name';
    v_found := found;
    if not v_found or jsonb_typeof(v_item -> 'after') is distinct from 'object'
       or jsonb_build_object('status', v_row.status, 'replaced_by', v_row.replaced_by, 'retire_after', v_row.retire_after, 'note', v_row.note)
          is distinct from v_item -> 'after' then
      v_skipped := v_skipped || jsonb_build_object('kind', v_item ->> 'kind', 'name', v_item ->> 'name', 'why', 'register row changed since the switch',
        'now', case when v_found then jsonb_build_object('status', v_row.status, 'replaced_by', v_row.replaced_by, 'retire_after', v_row.retire_after, 'note', v_row.note) end);
      continue;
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
  values ('rollback', p_cutover, v_run.manifest_md5, v_run.inventory_run, p_reason, p_by,
          jsonb_build_object('receipts_since_switch', v_receipts, 'skipped', v_skipped, 'pointer_restore_order', v_order),
          jsonb_build_object('pointers_restored', v_ptrs, 'jobs_switched_on', v_jobs, 'register_restored', v_restored, 'register_unregistered', v_unregistered,
                             'skipped', jsonb_array_length(v_skipped), 'receipts_since_switch', jsonb_array_length(v_receipts)))
  returning id into v_id;
  return jsonb_build_object('rollback', v_id, 'of_cutover', p_cutover, 'pointers_restored', v_ptrs, 'pointer_restore_order', v_order, 'jobs_switched_on', v_jobs, 'register_restored', v_restored,
                            'register_unregistered', v_unregistered, 'skipped', v_skipped, 'receipts_since_switch', jsonb_array_length(v_receipts));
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
    'live_switches', (select coalesce(jsonb_agg(id order by id), '[]'::jsonb) from pipeline.untether_cutovers where direction = 'switch' and rolled_back_at is null),
    'pointers', (select jsonb_object_agg(route, n) from (select route, count(*) n from pipeline.untether_read_pointers group by route) s),
    'pointers_md5', (select md5(coalesce(string_agg(concat_ws('|', operation, subject_kind, subject_key, route, copy_digest, registration, rule_set_version, reader_build), E'\n' order by operation, subject_kind, subject_key), '')) from pipeline.untether_read_pointers where route = 'core'),
    'cron_active', (select count(*) from cron.job where active),
    'register', (select jsonb_object_agg(status, n) from (select status, count(*) n from pipeline.component_register group by status) s),
    'register_md5', (select md5(string_agg(concat_ws('|', kind, name, status, replaced_by, retire_after, note), E'\n' order by kind, name)) from pipeline.component_register),
    'cron_md5', (select md5(string_agg(concat_ws('|', jobname, active), E'\n' order by jobname)) from cron.job));
$function$;
revoke all on function security.untether_cutover_state_v1() from public, anon, authenticated;
grant execute on function security.untether_cutover_state_v1() to service_role;

-- ---- release 327 §6 (a): a right the function should not have -------------------------------------------------------------------------
revoke all on function security.carry_forward_module_decision_v1(text[], integer, integer, jsonb) from public, anon, authenticated;
grant execute on function security.carry_forward_module_decision_v1(text[], integer, integer, jsonb) to service_role;
