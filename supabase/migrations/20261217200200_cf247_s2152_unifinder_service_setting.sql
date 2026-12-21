-- CF-247 s2152 Engine-UniFinderRoute (part 2): UniFinder reads the AI service it routes through from a setting, and a held route hands out nothing
-- (COORD-S1 release 126 item 2 with its addendum, Platform Admin 22 Dec 2026 06:18: "Use the cascading model already configured in the platform. You
-- have my approval"; release 128 §1: no qualification row of any status).
--   * New G2 setting unifinder.ai_service (text): the service whose route UniFinder uses. Its first value is the already-qualified course-matching
--     service (COORD-S1 release 126 addendum). It is changed on Settings › Pipeline settings with a reason, never in code.
--   * security.unifinder_lane_v1 asks security.ai_route_v1 for that service and refuses when the route is held (balance_stale, credit_floor, key_limit,
--     off, no model; held_kind and held_reason returned), so nothing works around a hold. Before this change it asked engine_pilot and read the
--     model even from a held route. The lane gives the route's first model (the model gateway pins one model and allows no fallback: s811,
--     PR I) and lists the cascade's models beside it; the gateway answer records the model that answered.
--   * No model id, prompt wording or university in code. No qualification row is written. The prompt row stays COORD-S1's configuration
--     (security.unifinder_prompt_set_v1). The route widening (paste file PASTE-20261210-unifinder-route.sql) stays the Platform Admin's step.
-- G3 untouched. Nothing dropped or deleted.
-- Replaces: security.unifinder_lane_v1's fixed engine_pilot route (and its use of a held route)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2152-unifinder-service-setting-contract.spec.mjs; rolled-back database test supabase/tests/s2152_unifinder_service_setting.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'unifinder.ai_service', 'UniFinder: AI service it routes through',
        'The service code (Models & services) whose qualified route UniFinder uses. UniFinder asks that route for its model before each run and runs nothing while the route is held (stale balance, credit floor, key limit, switched off or no qualified model).',
        'text', to_jsonb('course_matching'::text), null, null, 'service', 3728, 'CF-247 s2152 (COORD-S1 release 126 addendum, Platform Admin 22 Dec 2026 06:18)', 'UniFinder',
        'security.unifinder_lane_v1 (s2152)')
on conflict (toolset_key, key) do nothing;

do $e$
declare v_def text := replace(pg_get_functiondef('security.unifinder_lane_v1()'::regprocedure), chr(13), '');
        v_old1 text := $o1$declare v_route jsonb := security.ai_route_v1('engine_pilot'); v_model text := v_route->'models'->0->>'model_identifier'; p record;
begin$o1$;
        v_new1 text := $n1$-- CF-247 s2152: the service is the setting unifinder.ai_service; a held route hands out nothing
declare v_service text := nullif(btrim(security.toolset_setting('pipeline', 'unifinder.ai_service') #>> '{}'), '');
        v_route jsonb := case when v_service is not null then security.ai_route_v1(v_service) end;
        v_model text := v_route->'models'->0->>'model_identifier'; p record;
begin
  if v_service is null then return jsonb_build_object('refused', 'UNIFINDER_SERVICE_NOT_SET'); end if;
  if coalesce((v_route->>'held')::boolean, true) then
    return jsonb_build_object('refused', 'UNIFINDER_ROUTE_HELD', 'service', v_service, 'held_kind', v_route->>'held_kind', 'held_reason', v_route->>'held_reason');
  end if;$n1$;
        v_old2 text := $o2$  return jsonb_build_object('model', v_model, 'prompt', p.text,$o2$;
        v_new2 text := $n2$  return jsonb_build_object('service', v_service, 'models', v_route->'models', 'model', v_model, 'prompt', p.text,$n2$;
begin
  if md5(v_def) <> 'ee9a7fea3c50c56ac92a1fde533bf71d' then raise exception 's2152 pre-check: security.unifinder_lane_v1 changed since it was read (definition md5 %)', md5(v_def); end if;
  if (length(v_def) - length(replace(v_def, v_old1, ''))) / length(v_old1) <> 1 then raise exception 's2152 pre-check: fragment 1 must occur exactly once'; end if;
  if (length(v_def) - length(replace(v_def, v_old2, ''))) / length(v_old2) <> 1 then raise exception 's2152 pre-check: fragment 2 must occur exactly once'; end if;
  execute replace(replace(v_def, v_old1, v_new1), v_old2, v_new2);
end $e$;

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.unifinder_lane_v1()'::regprocedure);
begin
  if strpos(d, 'engine_pilot') > 0 then raise exception 's2152 read-back: the lane still names engine_pilot'; end if;
  if strpos(d, '''UNIFINDER_ROUTE_HELD''') = 0 then raise exception 's2152 read-back: a held route is not refused'; end if;
  if nullif(btrim(security.toolset_setting('pipeline', 'unifinder.ai_service') #>> '{}'), '') is null then raise exception 's2152 read-back: the setting is missing'; end if;
end $rb$;
