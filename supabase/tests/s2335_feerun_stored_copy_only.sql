-- Guards: CF-247 s2335 FeeRun-StoredCopyOnly (COORD-S1 release 558 section 3). Run after its own migration, then rolled back.
-- The registration and its stored copy are picked at run time. The worker is not called: its answers here are synthetic rows of net._http_response, and the
-- requests the function makes leave the database only after a commit, which never comes.
--   (A) the read step stores the address first: one capture request, no provider id, no address read;
--   (B) a capture answer naming a copy that is not stored holds the run; one naming the stored checksummed copy starts a dry run of that copy, retained_only with its SHA-256;
--   (C) a preview of other bytes is held; the preview of the copy's own SHA-256 passes and is kept with the copy's evidence id;
--   (D) the apply reads the same stored copy, retained_only, bound to the accepted preview; a run whose stored copy is not the preview's bytes is held;
--   (E) a foreign provider and an apply without a preview are held, as before; the active jobs are unchanged.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_say text[] := '{}'; work pipeline.monitor_refresh_runs; reg pipeline.fee_schedule_registrations; owner uuid; ev pipeline.evidence_artifacts; r jsonb; req bigint; body jsonb;
  v_cron text := (select count(*)::text from cron.job where active);
begin
  select x.* into reg from pipeline.fee_schedule_registrations x join catalogue.providers p on security.zoho_v2_provider_cricos_v1(p.id) = x.provider_cricos
   where x.state = 'active' and not x.capture_only and security.provider_page_host_v1(p.id, x.url) = 'own'
     and (select count(*) from pipeline.fee_schedule_registrations y where y.url = x.url and y.provider_cricos = x.provider_cricos and y.state = 'active' and not y.capture_only
            and y.schedule_key = x.schedule_key and y.fee_year = x.fee_year) = 1
     and exists (select 1 from pipeline.evidence_artifacts e where e.source_url = x.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$')
   order by x.schedule_key limit 1;
  if reg.schedule_key is null then raise exception 'no active own-site registration with a stored copy to test with'; end if;
  select p.id into strict owner from catalogue.providers p where security.zoho_v2_provider_cricos_v1(p.id) = reg.provider_cricos order by p.id limit 1;
  select e.* into strict ev from pipeline.evidence_artifacts e where e.source_url = reg.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' order by e.created_at desc limit 1;
  select * into strict work from pipeline.monitor_refresh_runs order by run_id limit 1;
  update pipeline.monitor_refresh_runs set registration = reg.schedule_key, url = reg.url, fee_year = reg.fee_year,
    fee_mode = null, fee_request = null, fresh_evidence = null, preview_sha = null, read_result = null, admission = null where run_id = work.run_id;

  -- (E) as before
  select * into strict work from pipeline.monitor_refresh_runs where run_id = work.run_id;
  if security.monitor_fee_stage_v1(work, gen_random_uuid(), 'read')->>'status' is distinct from 'held' then raise exception '(E) foreign provider accepted'; end if;
  if security.monitor_fee_stage_v1(work, owner, 'admit')->>'status' is distinct from 'held' then raise exception '(E) apply without preview'; end if;

  -- (A)
  r := security.monitor_fee_stage_v1(work, owner, 'read');
  select * into strict work from pipeline.monitor_refresh_runs where run_id = work.run_id;
  select e.body into body from pipeline.edge_invocations e where e.request_id = work.fee_request and e.function_name = 'fee-schedule-etl';
  if r->>'status' <> 'wait' or work.fee_mode <> 'capture' or body->>'mode' <> 'capture' or body->>'schedule' <> reg.schedule_key or body ? 'provider_id' or body ? 'retained_only' then
    raise exception '(A) the read step did not store the address first: % %', r, body; end if;
  v_say := v_say || '(A) read step asks capture first'::text;

  -- (B) a copy that is not stored
  req := work.fee_request;
  insert into net._http_response(id, status_code, content) values (req, 200, jsonb_build_object('ok', true, 'mode', 'capture', 'schedule', reg.schedule_key,
    'sha256', repeat('3', 64), 'storage_path', 'layer2/s2335-not-stored.pdf')::text);
  r := security.monitor_fee_stage_v1(work, owner, 'read');
  if r->>'status' <> 'held' or r->>'reason' <> 'Fee schedule capture has no stored checksummed copy' then raise exception '(B) an unstored copy was taken: %', r; end if;
  -- the stored copy
  update net._http_response set content = jsonb_build_object('ok', true, 'mode', 'capture', 'schedule', reg.schedule_key, 'sha256', ev.content_hash, 'storage_path', ev.storage_path)::text where id = req;
  r := security.monitor_fee_stage_v1(work, owner, 'read');
  select * into strict work from pipeline.monitor_refresh_runs where run_id = work.run_id;
  select e.body into body from pipeline.edge_invocations e where e.request_id = work.fee_request and e.function_name = 'fee-schedule-etl';
  if r->>'status' <> 'wait' or work.fee_mode <> 'dry_run' or work.fresh_evidence is distinct from ev.id or body->>'mode' <> 'dry_run' or body->'retained_only' <> 'true'::jsonb
     or body->>'storage_path' <> ev.storage_path or body->>'expected_sha256' <> ev.content_hash or body->>'provider_id' <> owner::text then
    raise exception '(B) the dry run is not the stored copy''s: % %', r, body; end if;
  v_say := v_say || '(B) unstored copy held; stored copy read retained_only'::text;

  -- (C)
  req := work.fee_request;
  insert into net._http_response(id, status_code, content) values (req, 200, jsonb_build_object('ok', true, 'mode', 'dry_run', 'schedule', reg.schedule_key, 'held', false,
    'parsedRows', 20, 'rejectedRows', 0, 'sha256', repeat('4', 64), 'preview', '{}'::jsonb)::text);
  r := security.monitor_fee_stage_v1(work, owner, 'read');
  if r->>'status' <> 'held' then raise exception '(C) a preview of other bytes passed: %', r; end if;
  update net._http_response set content = jsonb_set(content::jsonb, '{sha256}', to_jsonb(ev.content_hash))::text where id = req;
  r := security.monitor_fee_stage_v1(work, owner, 'read');
  select * into strict work from pipeline.monitor_refresh_runs where run_id = work.run_id;
  if r->>'status' <> 'done' or work.preview_sha is distinct from ev.content_hash or work.read_result->>'evidence_id' is distinct from ev.id::text then
    raise exception '(C) the stored copy''s preview did not pass: %', r; end if;
  v_say := v_say || '(C) other bytes held; own preview kept with its copy'::text;

  -- (D)
  r := security.monitor_fee_stage_v1(work, owner, 'admit');
  select * into strict work from pipeline.monitor_refresh_runs where run_id = work.run_id;
  select e.body into body from pipeline.edge_invocations e where e.request_id = work.fee_request and e.function_name = 'fee-schedule-etl';
  if r->>'status' <> 'wait' or body->>'mode' <> 'apply' or body->'retained_only' <> 'true'::jsonb or body->>'storage_path' <> ev.storage_path
     or body->>'expected_sha256' <> ev.content_hash then raise exception '(D) the apply is not bound to the stored copy: % %', r, body; end if;
  update pipeline.monitor_refresh_runs set fee_mode = 'dry_run', preview_sha = repeat('5', 64) where run_id = work.run_id;
  select * into strict work from pipeline.monitor_refresh_runs where run_id = work.run_id;
  r := security.monitor_fee_stage_v1(work, owner, 'admit');
  if r->>'status' <> 'held' or r->>'reason' <> 'Missing stored fee copy for the accepted preview' then raise exception '(D) an apply of other bytes was asked: %', r; end if;
  update pipeline.monitor_refresh_runs set fresh_evidence = null where run_id = work.run_id;
  select * into strict work from pipeline.monitor_refresh_runs where run_id = work.run_id;
  if security.monitor_fee_stage_v1(work, owner, 'admit')->>'status' is distinct from 'held' then raise exception '(D) an apply without a stored copy was asked'; end if;
  v_say := v_say || '(D) apply bound to the stored copy; other bytes and no copy held'::text;

  if (select count(*)::text from cron.job where active) is distinct from v_cron then raise exception '(E) the active jobs changed'; end if;
  v_say := v_say || '(E) foreign provider and unpreviewed apply held; cron unchanged'::text;
  raise exception 'CF-DBTEST-PASSED s2335: % (registration %, copy %)', array_to_string(v_say, ' | '), reg.schedule_key, ev.id;
end $t$;
