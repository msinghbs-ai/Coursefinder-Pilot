-- CF-247 s1595 (S1-Build, 4 Dec 2026; overnight brief WP5.5 and WP5.6; Platform Admin D19 option C, backend only; Admin UI parked).
--   5.5 Governed writes: the reader-job fee admission and the native intake writer run inside one governed envelope:
--       security.reader_job_admit_fees_governed_v1 and security.intake_dates_apply_governed_v1 claim the job's courses with
--       mdg_governed_begin_v1, write only the courses they claimed (the write-fence trigger raises UNFENCED_GOVERNED_WRITE for any other),
--       and release with mdg_governed_end_v1. The Stage 2 fence covers fees and intakes; AER, scholarships and descriptions have no fence key yet.
--   5.6 D19 mapping modules: read a university's mapping versions per module, compare two versions, and activate or roll back one module with
--       one-writer enforcement (refused while the legacy adapter still admits that field, unless the same audited step switches it off), filling
--       uni_adapters.mapping_version. Activation and roll-back are Platform Admin only (rank 6); reading is PIM Admin (rank 5) or the service.
-- Replaces: nothing (new functions and tables; reader_job_admit_fees_v1, intake_dates_apply_v1 and the fence functions unchanged).
-- Retires: nothing.
-- No cron, job or switch; nothing is activated by this change. Nothing dropped or deleted. Consumer APIs untouched.

-- the immutable-row guard s1594 also defines (the same body; each migration stands on its own in the dry run)
create or replace function security.mdg_immutable_trg_v1() returns trigger language plpgsql set search_path to '' as $g$
begin
  raise exception 'IMMUTABLE: % rows are never changed or removed', tg_table_name using errcode = '42501';
end $g$;
revoke all on function security.mdg_immutable_trg_v1() from public, anon, authenticated;

-- 5.5 governed fee admission of a reader job
create or replace function security.reader_job_admit_fees_governed_v1(p_job uuid, p_owner text default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_courses uuid[]; v_fence jsonb; v_out jsonb;
begin
  select array_agg(distinct g.course_id) into v_courses
    from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
   where r.job_id = p_job and r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object';
  if coalesce(cardinality(v_courses), 0) = 0 then return jsonb_build_object('job', p_job, 'governed', false, 'note', 'no fee readings'); end if;
  v_fence := security.mdg_governed_begin_v1(coalesce(nullif(btrim(p_owner), ''), 'reader_job:' || p_job::text), v_courses, array['fees'], null);
  -- the native writer takes only rows of claimed courses (native_fee_admit_v1 presents the fence; held courses are counted, not written)
  v_out := security.reader_job_admit_fees_v1(p_job, v_fence);
  perform security.mdg_governed_end_v1(v_fence, 'reader_job_admit');
  return jsonb_build_object('job', p_job, 'governed', true, 'claimed', jsonb_array_length(v_fence->'claimed'), 'held', jsonb_array_length(v_fence->'held'), 'admit', v_out);
end $f$;
revoke all on function security.reader_job_admit_fees_governed_v1(uuid, text) from public, anon, authenticated;

-- 5.5 governed native intake apply
create or replace function security.intake_dates_apply_governed_v1(p_courses uuid[], p_owner text, p_limit integer default 500)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_fence jsonb; v_claimed uuid[]; v_out jsonb;
begin
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: courses are required' using errcode = '22023'; end if;
  v_fence := security.mdg_governed_begin_v1(p_owner, p_courses, array['intakes'], null);
  v_claimed := array(select x::uuid from jsonb_array_elements_text(v_fence->'claimed') x);
  if cardinality(v_claimed) > 0 then
    v_out := to_jsonb(security.intake_dates_apply_v1(p_limit, v_claimed));
  end if;
  perform security.mdg_governed_end_v1(v_fence, 'intake_apply');
  return jsonb_build_object('governed', true, 'claimed', cardinality(v_claimed), 'held', jsonb_array_length(v_fence->'held'), 'apply', v_out);
end $f$;
revoke all on function security.intake_dates_apply_governed_v1(uuid[], text, integer) from public, anon, authenticated;

-- 5.6 D19 mapping modules
create table if not exists pipeline.mapping_module_state (
  provider_id uuid not null references catalogue.providers(id), module text not null, active_version integer, updated_at timestamptz not null default now(),
  primary key (provider_id, module)
);
comment on table pipeline.mapping_module_state is 'CF-247 s1595 (D19): the mapping version active for one module (fees, intakes, english, delivery, aer, scholarships, descriptions) of one university. Changed only by security.mapping_module_activate_v1 and security.mapping_module_rollback_v1.';
alter table pipeline.mapping_module_state enable row level security;
revoke all on pipeline.mapping_module_state from public, anon, authenticated;

create table if not exists pipeline.mapping_module_activations (
  id bigint generated always as identity primary key, provider_id uuid not null, module text not null, action text not null check (action in ('activate', 'rollback')),
  version integer, previous_version integer, legacy_switched_off text[] not null default '{}', actor uuid, reason text not null, at timestamptz not null default now()
);
comment on table pipeline.mapping_module_activations is 'CF-247 s1595 (D19): audit of every mapping module activation and roll-back (who, why, which legacy admission was switched off in the same step); never updated or deleted.';
alter table pipeline.mapping_module_activations enable row level security;
revoke all on pipeline.mapping_module_activations from public, anon, authenticated;
create or replace trigger mapping_module_activations_immutable before update or delete on pipeline.mapping_module_activations for each row execute function security.mdg_immutable_trg_v1();

create or replace function security.mapping_module_field_v1(p_module text) returns text language sql immutable set search_path to '' as $f$
  select case p_module when 'fees' then 'fee' when 'intakes' then 'intakes' when 'english' then 'english' when 'delivery' then 'delivery' else null end
$f$;
revoke all on function security.mapping_module_field_v1(text) from public, anon, authenticated;

create or replace function security.mapping_module_versions_v1(p_provider uuid, p_module text default null)
returns jsonb language sql stable security definer set search_path to '' as $f$
  select jsonb_build_object('provider_id', p_provider,
    'writers', (select jsonb_object_agg(m, case when security.mapping_module_field_v1(m) = any (coalesce(a.admit_fields, '{}')) and coalesce(a.admit, false) then 'legacy_adapter'
                                                when s.active_version is not null then 'mapping:v' || s.active_version else 'none' end)
                  from unnest(array['fees', 'intakes', 'english', 'delivery', 'aer', 'scholarships', 'descriptions']) m
                  left join pipeline.uni_adapters a on a.provider_id = p_provider
                  left join pipeline.mapping_module_state s on s.provider_id = p_provider and s.module = m
                 where p_module is null or m = p_module),
    'versions', (select coalesce(jsonb_agg(jsonb_build_object('version', v.version, 'state', v.state, 'created_by', v.created_by, 'created_at', v.created_at,
                    'qualified_at', v.qualified_at, 'source_ref', v.source_ref, 'reason', v.reason, 'qualification', v.qualification,
                    'active_modules', (select coalesce(jsonb_agg(s.module order by s.module), '[]'::jsonb) from pipeline.mapping_module_state s
                                        where s.provider_id = p_provider and s.active_version = v.version)) order by v.version desc), '[]'::jsonb)
                   from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider),
    'history', (select coalesce(jsonb_agg(to_jsonb(h) order by h.id desc), '[]'::jsonb) from pipeline.mapping_module_activations h
                 where h.provider_id = p_provider and (p_module is null or h.module = p_module)))
$f$;
revoke all on function security.mapping_module_versions_v1(uuid, text) from public, anon, authenticated;

create or replace function security.mapping_flatten_v1(p jsonb) returns table (path text, value jsonb) language sql immutable set search_path to '' as $f$
  with recursive t(path, value) as (
    select k, v from jsonb_each(case when jsonb_typeof(p) = 'object' then p else '{}'::jsonb end) e(k, v)
    union all
    select t.path || '.' || e.k, e.v from t, jsonb_each(t.value) e(k, v) where jsonb_typeof(t.value) = 'object')
  select path, value from t where jsonb_typeof(value) <> 'object' or value = '{}'::jsonb
$f$;
revoke all on function security.mapping_flatten_v1(jsonb) from public, anon, authenticated;

create or replace function security.mapping_module_compare_v1(p_provider uuid, p_a integer, p_b integer)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare a jsonb; b jsonb;
begin
  select mapping into a from pipeline.uni_adapter_mapping_versions where provider_id = p_provider and version = p_a;
  select mapping into b from pipeline.uni_adapter_mapping_versions where provider_id = p_provider and version = p_b;
  if a is null or b is null then raise exception 'INVALID_INPUT: both versions must exist' using errcode = '22023'; end if;
  return jsonb_build_object('provider_id', p_provider, 'a', p_a, 'b', p_b,
    'added', (select coalesce(jsonb_object_agg(y.path, y.value), '{}'::jsonb) from security.mapping_flatten_v1(b) y where not exists (select 1 from security.mapping_flatten_v1(a) x where x.path = y.path)),
    'removed', (select coalesce(jsonb_object_agg(x.path, x.value), '{}'::jsonb) from security.mapping_flatten_v1(a) x where not exists (select 1 from security.mapping_flatten_v1(b) y where y.path = x.path)),
    'changed', (select coalesce(jsonb_object_agg(x.path, jsonb_build_object('a', x.value, 'b', y.value)), '{}'::jsonb) from security.mapping_flatten_v1(a) x join security.mapping_flatten_v1(b) y on y.path = x.path where x.value <> y.value),
    'qualification', jsonb_build_object('a', (select qualification from pipeline.uni_adapter_mapping_versions where provider_id = p_provider and version = p_a),
                                        'b', (select qualification from pipeline.uni_adapter_mapping_versions where provider_id = p_provider and version = p_b)));
end $f$;
revoke all on function security.mapping_module_compare_v1(uuid, integer, integer) from public, anon, authenticated;

-- states follow the modules: a version is active while any module uses it; it returns to qualified when none does
create or replace function security.mapping_module_sync_v1(p_provider uuid) returns integer language plpgsql security definer set search_path to '' as $f$
declare v_top integer;
begin
  update pipeline.uni_adapter_mapping_versions v set state = 'qualified'
   where v.provider_id = p_provider and v.state = 'active' and not exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p_provider and s.active_version = v.version);
  update pipeline.uni_adapter_mapping_versions v set state = 'active'
   where v.provider_id = p_provider and v.state <> 'active' and exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p_provider and s.active_version = v.version);
  select max(active_version) into v_top from pipeline.mapping_module_state where provider_id = p_provider;
  update pipeline.uni_adapters set mapping_version = v_top, updated_at = now() where provider_id = p_provider and mapping_version is distinct from v_top;
  return v_top;
end $f$;
revoke all on function security.mapping_module_sync_v1(uuid) from public, anon, authenticated;

create or replace function security.mapping_module_activate_v1(p_provider uuid, p_module text, p_version integer, p_reason text, p_switch_off_legacy boolean default false)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v record; v_field text := security.mapping_module_field_v1(p_module); v_prev integer; v_off text[] := '{}'; a record;
begin
  if coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin role required' using errcode = '42501'; end if;  -- fixed: activation is the Platform Admin's (D19)
  if p_module is null or p_module not in ('fees', 'intakes', 'english', 'delivery', 'aer', 'scholarships', 'descriptions') then raise exception 'INVALID_INPUT: module' using errcode = '22023'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select * into v from pipeline.uni_adapter_mapping_versions where provider_id = p_provider and version = p_version for update;
  if not found then raise exception 'INVALID_INPUT: no such mapping version' using errcode = '22023'; end if;
  if v.state not in ('qualified', 'active') then return jsonb_build_object('activated', false, 'refused', 'version is ' || v.state || ', not qualified'); end if;
  perform 1 from catalogue.providers where id = p_provider for update;  -- one activation of a university at a time
  select * into a from pipeline.uni_adapters where provider_id = p_provider for update;
  if v_field is not null and coalesce(a.admit, false) and v_field = any (coalesce(a.admit_fields, '{}')) then
    if not coalesce(p_switch_off_legacy, false) then
      return jsonb_build_object('activated', false, 'refused', 'the legacy adapter still admits ' || v_field || '; switch it off in the same step or first');
    end if;
    update pipeline.uni_adapters set admit_fields = array_remove(admit_fields, v_field), admit_reason = 'D19 ' || p_module || ' mapping v' || p_version || ': ' || p_reason,
                                     admit_changed_at = now(), updated_at = now() where provider_id = p_provider;
    v_off := array[v_field];
  end if;
  select active_version into v_prev from pipeline.mapping_module_state where provider_id = p_provider and module = p_module for update;
  insert into pipeline.mapping_module_state (provider_id, module, active_version) values (p_provider, p_module, p_version)
  on conflict (provider_id, module) do update set active_version = excluded.active_version, updated_at = now();
  insert into pipeline.mapping_module_activations (provider_id, module, action, version, previous_version, legacy_switched_off, actor, reason)
  values (p_provider, p_module, 'activate', p_version, v_prev, v_off, auth.uid(), p_reason);
  return jsonb_build_object('activated', true, 'module', p_module, 'version', p_version, 'previous_version', v_prev, 'legacy_switched_off', to_jsonb(v_off),
                            'mapping_version', security.mapping_module_sync_v1(p_provider));
end $f$;
revoke all on function security.mapping_module_activate_v1(uuid, text, integer, text, boolean) from public, anon, authenticated;

create or replace function security.mapping_module_rollback_v1(p_provider uuid, p_module text, p_reason text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_cur integer; v_to integer;
begin
  if coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin role required' using errcode = '42501'; end if;  -- fixed: roll-back is the Platform Admin's (D19)
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  perform 1 from catalogue.providers where id = p_provider for update;
  select active_version into v_cur from pipeline.mapping_module_state where provider_id = p_provider and module = p_module for update;
  if v_cur is null then return jsonb_build_object('rolled_back', false, 'refused', 'no active version for this module'); end if;
  select h.previous_version into v_to from pipeline.mapping_module_activations h
   where h.provider_id = p_provider and h.module = p_module and h.action = 'activate' and h.version = v_cur order by h.id desc limit 1;
  if v_to is null then
    -- nothing earlier: the module returns to no mapping writer (the legacy admission stays off; switching it on is a separate decision)
    update pipeline.mapping_module_state set active_version = null, updated_at = now() where provider_id = p_provider and module = p_module;
  else
    update pipeline.mapping_module_state set active_version = v_to, updated_at = now() where provider_id = p_provider and module = p_module;
  end if;
  insert into pipeline.mapping_module_activations (provider_id, module, action, version, previous_version, actor, reason)
  values (p_provider, p_module, 'rollback', v_to, v_cur, auth.uid(), p_reason);
  return jsonb_build_object('rolled_back', true, 'module', p_module, 'from_version', v_cur, 'to_version', v_to, 'mapping_version', security.mapping_module_sync_v1(p_provider));
end $f$;
revoke all on function security.mapping_module_rollback_v1(uuid, text, text) from public, anon, authenticated;

-- one entry for the (parked) screens: read for PIM Admin and above; activate and roll back for the Platform Admin
create or replace function public.admin_mapping_modules_v1(p_action text, p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $f$
begin
  if coalesce(security.current_role_rank(), 0) < 5 then raise exception 'PIM Admin role required' using errcode = '42501'; end if;  -- fixed: reading is PIM Admin and above
  return case p_action
    when 'versions' then security.mapping_module_versions_v1((p_args->>'provider_id')::uuid, p_args->>'module')
    when 'compare' then security.mapping_module_compare_v1((p_args->>'provider_id')::uuid, (p_args->>'a')::int, (p_args->>'b')::int)
    when 'activate' then security.mapping_module_activate_v1((p_args->>'provider_id')::uuid, p_args->>'module', (p_args->>'version')::int, p_args->>'reason',
                                                             coalesce((p_args->>'switch_off_legacy')::boolean, false))
    when 'rollback' then security.mapping_module_rollback_v1((p_args->>'provider_id')::uuid, p_args->>'module', p_args->>'reason')
    else null end;
end $f$;
revoke all on function public.admin_mapping_modules_v1(text, jsonb) from public, anon;
grant execute on function public.admin_mapping_modules_v1(text, jsonb) to authenticated;
