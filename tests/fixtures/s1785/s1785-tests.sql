-- CF-247 s1785 executed cases. Runs only inside a rolled-back rehearsal after 20261213235500.
create temp table s1785_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare r jsonb; a text; b text; c text;
begin
  insert into pipeline.edge_invocations (request_id, run_id, function_name, mode, body, attempt, sent_at, lease_until, state, http_status, detail, harvested_at)
  values (-178501, gen_random_uuid(), 'ondemand-reader-callback', null, '{"action":"dispatch","job_id":"00000000-0000-4000-8000-000000178501"}', 1, now(), now(), 'failed', 200, '{"ok":false,"refused":"HELD:NO_SLOT"}', now()),
         (-178502, gen_random_uuid(), 'ondemand-reader-callback', null, null, 1, now(), now(), 'failed', 200, '{"ok":false,"refused":"HELD:NO_SLOT"}', now()),
         (-178503, gen_random_uuid(), 'ondemand-reader-callback', null, '{"action":"dispatch"}', 1, now(), now(), 'failed', 200, '{"ok":false,"error":"BAD_INPUT"}', now());
  r := security.edge_invocations_harvest_v1(50);
  select state into a from pipeline.edge_invocations where request_id = -178501;
  select state into b from pipeline.edge_invocations where request_id = -178502;
  select state into c from pipeline.edge_invocations where request_id = -178503;
  insert into s1785_t values (1, 'a capacity refusal with its body kept is scheduled again', a = 'retry_scheduled', jsonb_build_object('state', a, 'harvest', r));
  insert into s1785_t values (2, 'a capacity refusal with no body kept is abandoned with the reason', b = 'abandoned', jsonb_build_object('state', b));
  insert into s1785_t values (3, 'another failure is not retried', c = 'failed', jsonb_build_object('state', c));
  insert into s1785_t values (4, 'settings', (select value from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'edge.retry_body_max_bytes') = '131072'::jsonb
     and exists (select 1 from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'edge.retry_no_slot_max'),
     jsonb_build_object('harvest_md5', md5(pg_get_functiondef('security.edge_invocations_harvest_v1(integer)'::regprocedure))));
end $t$;
