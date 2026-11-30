-- CF-247 s1427 (30 Nov 2026, S2-RM-Design; Platform Admin 12:11 AEDT PC-20261130-S2-RM-END-TO-END DW-03.N1; S1-Build claim acceptance 12:30 AEDT,
-- admin #1293 comment 7265916633: "RM2 prepares that module (native-l4-decision, caller security.native_l4_decision_admit_v1) as its minimal patch in
-- its own band"): the native Layer 4 decision module, wired to the s1398 native module register and the s1426 adapter.
--   security.native_l4_decision_admit_v1(item, action, reason, final_value, rule) is the module's registered caller (pipeline.native_intake_modules,
--   module native-l4-decision, layer l4, domain l4_decision). It
--     1. refuses any call through the API (request.jwt claims or role set) and any other session actor already set;
--     2. requires a rule name and a reason, and decides only items whose field is released in layer4.native_decision_fields (new G2 list,
--        empty: nothing is decided until the Platform Admin releases a field after its qualification);
--     3. acts as the system automation account (security.system_actor_id, Decision 263) for the one call, then restores the session actor;
--     4. calls security.gdam_l4_decision_admit_v1 (s1426), which proves the module from the server call stack, keeps manual locks, newer items and
--        decided items protected, calls the unchanged Layer 4 writer and records the provenance.
--   AER items stay the Platform Admin's: the Layer 4 writer refuses them to any actor below the Platform Admin.
-- No job calls the module; no new permission is given to a client role; nothing is activated (the field list is empty).
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$
begin
  -- s1426 (the adapter this module calls) is released with this change, in version order before it; each file is also dry-run on its own, so
  -- only the s1398 register is required here (the call resolves at run time)
  if to_regclass('pipeline.native_intake_modules') is null then
    raise exception 'CF-247 s1427: needs s1398 (native module register)';
  end if;
  if md5(pg_get_functiondef('security.system_actor_id()'::regprocedure)) <> '17746202ae8014e5096d77803932a51b' then
    raise exception 'CF-247 s1427: security.system_actor_id is not the expected live definition (md5 17746202)';
  end if;
  if exists (select 1 from pipeline.native_intake_modules where module_key = 'native-l4-decision') then
    raise exception 'CF-247 s1427: native-l4-decision is already registered';
  end if;
end $g$;

create temporary table s1427_guard on commit drop as
  select (select count(*) from cron.job where active) cron_before, (select count(*) from pipeline.manual_locks) locks_before,
         (select count(*) from pipeline.layer4_decisions) decisions_before;

-- G2: the Layer 4 fields the native module may decide (empty until the Platform Admin releases one)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, sort, section, used_by, reason) values
  ('pipeline', 'layer4.native_decision_fields', 'Layer 4: fields the native decision module may decide',
   'The Layer 4 review fields (field codes) a native GDAM module may decide as the system automation account, through the governed adapter that keeps manual locks, newer items and decided items protected. Empty: no field is decided natively. Release a field only after its rule is qualified; AER items are always the Platform Admin''s.',
   'list', '[]'::jsonb, 'fields', 1597, 'Services & limits',
   'security.native_l4_decision_admit_v1', 'CF-247 s1427, Platform Admin 30 Nov 2026 12:11 AEDT (PC-20261130-S2-RM-END-TO-END DW-03.N1)')
on conflict do nothing;

create function security.native_l4_decision_admit_v1(p_review_item_id uuid, p_action text, p_reason text, p_final_value jsonb, p_rule text)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, pg_temp
as $function$
declare v_sys uuid; v_prev text; v_field text; v_reason text; r jsonb;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    raise exception 'NATIVE_REFUSED: the native Layer 4 module never runs through the API' using errcode = '42501';
  end if;
  if p_rule is null or p_rule !~ '^[a-z0-9][a-z0-9_.:-]{2,80}$' then raise exception 'INVALID_INPUT: a native decision names its rule' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 5 then raise exception 'decision reason required' using errcode = '22023'; end if;
  select i.field_code into v_field from pipeline.layer4_review_items i where i.id = p_review_item_id;
  if v_field is null then raise exception 'review item not found'; end if;
  if not (v_field = any (security.pipeline_list_v1('layer4.native_decision_fields', '[]'::jsonb))) then
    raise exception 'HELD:FIELD_NOT_RELEASED: % is not released for native decisions (setting layer4.native_decision_fields)', v_field;
  end if;
  v_sys := security.system_actor_id();
  if v_sys is null then raise exception 'NATIVE_REFUSED: the system automation account is not available' using errcode = '42501'; end if;
  v_prev := nullif(current_setting('request.jwt.claim.sub', true), '');
  if v_prev is not null and v_prev <> v_sys::text then
    raise exception 'NATIVE_REFUSED: another session actor is set' using errcode = '42501';
  end if;
  perform set_config('request.jwt.claim.sub', v_sys::text, true);
  begin
    v_reason := format('[native-l4-decision rule %s] %s', p_rule, btrim(p_reason));
    r := security.gdam_l4_decision_admit_v1(p_review_item_id, p_action, v_reason, p_final_value, jsonb_build_object('rule', p_rule));  -- one line: the adapter reads this frame
  exception when others then
    perform set_config('request.jwt.claim.sub', coalesce(v_prev, ''), true);
    raise;
  end;
  perform set_config('request.jwt.claim.sub', coalesce(v_prev, ''), true);
  return r;
end
$function$;

comment on function security.native_l4_decision_admit_v1(uuid,text,text,jsonb,text) is
  'CF-247 s1427 (GDAM DW-03.N1): the native Layer 4 decision module (native-l4-decision). Never through the API; decides only fields released in layer4.native_decision_fields, as the system automation account for one call, through security.gdam_l4_decision_admit_v1. Not callable by a client role.';
revoke all on function security.native_l4_decision_admit_v1(uuid,text,text,jsonb,text) from public, anon, authenticated, service_role;

insert into pipeline.native_intake_modules (module_key, layer, caller_proc, domains, enabled, owner_lane, reason, change_ref)
values ('native-l4-decision', 'l4', 'security.native_l4_decision_admit_v1(uuid,text,text,jsonb,text)', array['l4_decision'], true, 'S2-RM-Design',
        'Native Layer 4 decisions through the governed adapter (locks, newer and decided items protected); fields released by setting only',
        'CF-247 s1427 (PC-20261130-S2-RM-END-TO-END DW-03.N1)');

do $post$
declare v jsonb := security.consumer_api_check_v1(); g record;
begin
  select * into g from s1427_guard;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if (select count(*) from cron.job where active) <> g.cron_before then raise exception 'post-check: active jobs changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> g.locks_before then raise exception 'post-check: manual locks changed'; end if;
  if (select count(*) from pipeline.layer4_decisions) <> g.decisions_before then raise exception 'post-check: a Layer 4 decision was written'; end if;
  if to_regprocedure((select caller_proc from pipeline.native_intake_modules where module_key = 'native-l4-decision')) <> 'security.native_l4_decision_admit_v1(uuid,text,text,jsonb,text)'::regprocedure then
    raise exception 'post-check: the module register does not name the module function';
  end if;
  if has_function_privilege('service_role', 'security.native_l4_decision_admit_v1(uuid,text,text,jsonb,text)', 'execute')
     or has_function_privilege('authenticated', 'security.native_l4_decision_admit_v1(uuid,text,text,jsonb,text)', 'execute')
     or has_function_privilege('anon', 'security.native_l4_decision_admit_v1(uuid,text,text,jsonb,text)', 'execute') then
    raise exception 'post-check: the native Layer 4 module must not be callable by a client role';
  end if;
  if security.pipeline_list_v1('layer4.native_decision_fields', '[]'::jsonb) <> '{}'::text[] then raise exception 'post-check: no field is released by this change'; end if;
end $post$;
