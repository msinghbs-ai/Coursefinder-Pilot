-- CF-247 s2152 UniFinder routes through the service named by the setting unifinder.ai_service, and a held route hands out nothing (COORD-S1 release
-- 126 addendum, Platform Admin 22 Dec 2026 06:18), rolled back.
--   (1) the service's route switched off: the lane refuses UNIFINDER_ROUTE_HELD with held_kind off, and gives no model;
--   (2) the route on, a fresh balance reading and a prompt set: the lane gives the service, the route's first model and the cascade's models,
--       the prompt and its SHA-256; it never names engine_pilot;
--   (3) the setting empty: the lane refuses UNIFINDER_SERVICE_NOT_SET.
-- A missing prerequisite fails the test (s2152-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_service text := security.toolset_setting('pipeline', 'unifinder.ai_service') #>> '{}'; r jsonb; v_text text := 's2152 rolled-back test prompt: author draft rules only from the stored pages.';
begin
  if coalesce(v_service, '') = '' then raise exception 's2152-setup: the setting unifinder.ai_service is missing'; end if;
  if not exists (select 1 from pipeline.ai_service_routes where service_code = v_service) then raise exception 's2152-setup: no route for %', v_service; end if;
  -- (1)
  update pipeline.ai_service_routes set enabled = false where service_code = v_service;
  r := security.unifinder_lane_v1();
  if r->>'refused' is distinct from 'UNIFINDER_ROUTE_HELD' or r->>'held_kind' is distinct from 'off' or r ? 'model' then raise exception '(1) a held route handed out: %', r; end if;
  -- (2)
  update pipeline.ai_service_routes set enabled = true where service_code = v_service;
  insert into pipeline.layer3_openrouter_observations (kind, payload, remaining_usd) values ('credits', '{"source":"s2152 test"}'::jsonb, 1000);
  update pipeline.unifinder_prompts set active = false where active;
  insert into pipeline.unifinder_prompts (version, text, sha256, active, reason)
  values ((select coalesce(max(version), 0) + 1 from pipeline.unifinder_prompts), v_text, encode(sha256(convert_to(v_text, 'UTF8')), 'hex'), true, 's2152 rolled-back test');
  r := security.unifinder_lane_v1();
  if r ? 'refused' then
    if r->>'held_kind' in ('ceiling', 'cap', 'key_limit') then raise exception 's2152-setup: the route is held by today''s limits (%), not by this change', r->>'held_kind'; end if;
    raise exception '(2) refused: %', r;
  end if;
  if r->>'service' is distinct from v_service or r->>'model' is distinct from (security.ai_route_v1(v_service)->'models'->0->>'model_identifier')
     or jsonb_typeof(r->'models') <> 'array' or r->>'prompt' is distinct from v_text or r->>'prompt_sha256' is distinct from encode(sha256(convert_to(v_text, 'UTF8')), 'hex') then
    raise exception '(2) the lane did not give the service''s route: %', r;
  end if;
  if strpos(pg_get_functiondef('security.unifinder_lane_v1()'::regprocedure), 'engine_pilot') > 0 then raise exception '(2) the lane still names engine_pilot'; end if;
  -- (3)
  update pipeline.platform_toolset_settings set value = to_jsonb(''::text) where toolset_key = 'pipeline' and key = 'unifinder.ai_service';
  r := security.unifinder_lane_v1();
  if r->>'refused' is distinct from 'UNIFINDER_SERVICE_NOT_SET' then raise exception '(3) an empty setting did not refuse: %', r; end if;
  raise exception 'CF-DBTEST-PASSED s2152 (service %, model %)', v_service, security.ai_route_v1(v_service)->'models'->0->>'model_identifier';
end $t$;
