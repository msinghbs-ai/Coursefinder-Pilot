-- CF-247 s1618 (C43, COORD-20261205-011 (3)): PR-A executed tests, plan section 5. Runs only inside a rolled-back rehearsal, after
-- 20261213077000 (and 20261213078000 when stacked): it builds one test job on stored evidence, drives public.svc_reader_job_results_v1,
-- public.svc_reader_job_heartbeat_v1 and public.svc_reader_job_finish_v1, and records each case in the temporary table s1618_t.
-- It also finishes the four jobs that closed short by 252 items (3 Dec) as regression cases. Nothing here is kept: the rehearsal rolls back.
create temp table s1618_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare v_job uuid := gen_random_uuid(); c1 uuid := gen_random_uuid(); v_key text; e uuid[]; r jsonb; hb jsonb; c2 text; g2 bigint;
        v_before jsonb; v_after jsonb; v_hb timestamptz; f1 jsonb; f2 jsonb; v_old uuid; rc jsonb;
begin
  v_key := 'reader_job:' || v_job::text;
  select array_agg(id) into e from (select ev.id from pipeline.evidence_artifacts ev
     where ev.storage_path is not null and ev.content_hash ~ '^[0-9a-f]{64}$' order by ev.id limit 5) s;
  insert into pipeline.reader_jobs (id, route, reader_version, settings_sha256, slot, claim, items_total, state, requested_by, reason)
  values (v_job, 'fields_v1', 's1618-test-' || v_job, 's1618-test', 'reader-99',
          jsonb_build_object('claimed', true, 'claim_id', c1, 'generation', 1, 'resource_key', v_key), 4, 'running', 's1618-test', 'rolled-back C43 test');
  insert into pipeline.work_resource_claims (resource_key, resource_kind, state, claim_id, generation, owner, claimed_at, lease_until, physical_state)
  values (v_key, 'physical_slot', 'active', c1, 1, 's1618-test', clock_timestamp(), clock_timestamp() + interval '10 minutes', 'ACTIVE');
  insert into pipeline.reader_job_manifests (job_id, route, domains, reader_version, items, items_count, settings_json_sha256)
  values (v_job, 'fields_v1', array['test'], 's1618-test-' || v_job,
          (select jsonb_agg(jsonb_build_object('evidence_id', x)) from unnest(e[1:4]) x), 4, 's1618-test');

  -- 1 a valid fenced result lands
  r := public.svc_reader_job_results_v1(v_job, jsonb_build_array(jsonb_build_object('evidence_id', e[1], 'status', 'ok', 'output', '{"v":1}'::jsonb,
         'claim', jsonb_build_object('claim_id', c1, 'generation', 1))));
  insert into s1618_t values (1, 'valid fenced result recorded and acknowledged',
    (r->>'recorded')::int = 1 and r->'acked' ? e[1]::text and (select fenced from pipeline.reader_job_items where job_id = v_job and evidence_id = e[1]), r);
  select to_jsonb(x) into v_before from (select status, output, error from pipeline.reader_job_results where job_id = v_job and evidence_id = e[1]) x;

  -- 2 evidence outside the manifest is refused
  r := public.svc_reader_job_results_v1(v_job, jsonb_build_array(jsonb_build_object('evidence_id', e[5], 'status', 'ok', 'claim', jsonb_build_object('claim_id', c1, 'generation', 1))));
  insert into s1618_t values (2, 'evidence outside the manifest refused', (r->>'foreign')::int = 1 and not (r->'acked' ? e[5]::text)
    and not exists (select 1 from pipeline.reader_job_items where job_id = v_job and evidence_id = e[5]), r);

  -- 3 same claim id, wrong generation
  r := public.svc_reader_job_results_v1(v_job, jsonb_build_array(jsonb_build_object('evidence_id', e[2], 'status', 'ok', 'claim', jsonb_build_object('claim_id', c1, 'generation', 2))));
  insert into s1618_t values (3, 'wrong generation refused (CLAIM_WRONG_GENERATION)', (r->>'claim_refused')::int = 1 and r->'refusals'->0->>'reason' = 'CLAIM_WRONG_GENERATION'
    and not (r->'acked' ? e[2]::text) and not exists (select 1 from pipeline.reader_job_items where job_id = v_job and evidence_id = e[2]), r);

  -- 4 the heartbeat renews the claim (its maximum lifetime nearly spent) and names the current claim
  update pipeline.work_resource_claims set claimed_at = clock_timestamp() - interval '1790 seconds', lease_until = clock_timestamp() + interval '60 seconds'
   where resource_key = v_key;
  hb := public.svc_reader_job_heartbeat_v1(v_job);
  c2 := hb->'current'->>'claim_id'; g2 := (hb->'current'->>'generation')::bigint;
  insert into s1618_t values (4, 'heartbeat renews and names the current claim', (hb->>'ok')::boolean and c2 is not null and c2 <> c1::text and g2 = 2
    and (select claim->>'claim_id' from pipeline.reader_jobs where id = v_job) = c2, hb);

  -- 5 the superseded claim is stale
  r := public.svc_reader_job_results_v1(v_job, jsonb_build_array(jsonb_build_object('evidence_id', e[2], 'status', 'ok', 'claim', jsonb_build_object('claim_id', c1, 'generation', 1))));
  insert into s1618_t values (5, 'superseded claim refused (CLAIM_STALE)', r->'refusals'->0->>'reason' = 'CLAIM_STALE' and not (r->'acked' ? e[2]::text), r);

  -- 6 the current claim lands
  r := public.svc_reader_job_results_v1(v_job, jsonb_build_array(jsonb_build_object('evidence_id', e[2], 'status', 'failed', 'error', 'TEST',
         'claim', jsonb_build_object('claim_id', c2, 'generation', g2))));
  insert into s1618_t values (6, 'current claim after renewal recorded', (r->>'recorded')::int = 1 and r->'acked' ? e[2]::text, r);

  -- 7 refusals left the earlier valid result unchanged
  select to_jsonb(x) into v_after from (select status, output, error from pipeline.reader_job_results where job_id = v_job and evidence_id = e[1]) x;
  insert into s1618_t values (7, 'refusals leave earlier results unchanged', v_before = v_after
    and (select count(*) from pipeline.reader_job_results where job_id = v_job) = 2, jsonb_build_object('before', v_before, 'after', v_after));

  -- 8 a repeated callback is recorded once (no duplicate, no contradiction: the stored failure is not overwritten by a later ok)
  r := public.svc_reader_job_results_v1(v_job, jsonb_build_array(jsonb_build_object('evidence_id', e[2], 'status', 'ok', 'claim', jsonb_build_object('claim_id', c2, 'generation', g2))));
  insert into s1618_t values (8, 'repeated callback recorded once, not overwritten', (r->>'repeated')::int = 1 and (r->>'recorded')::int = 0 and r->'acked' ? e[2]::text
    and (select status from pipeline.reader_job_results where job_id = v_job and evidence_id = e[2]) = 'failed'
    and (select count(*) from pipeline.reader_job_results where job_id = v_job and evidence_id = e[2]) = 1, r);

  -- 9 the same item twice in one batch (concurrent deliveries serialise on the job row lock; the second is a repeat) and no claim (unfenced)
  r := public.svc_reader_job_results_v1(v_job, jsonb_build_array(jsonb_build_object('evidence_id', e[3], 'status', 'ok'), jsonb_build_object('evidence_id', e[3], 'status', 'ok')));
  insert into s1618_t values (9, 'unfenced result kept and counted; its repeat recorded once', (r->>'recorded')::int = 1 and (r->>'repeated')::int = 1 and (r->>'unfenced')::int = 2
    and (select fenced from pipeline.reader_job_items where job_id = v_job and evidence_id = e[3]) = false, r);

  -- 10 the worker claim is settled (reclaimed): a fenced result is refused and does not count as a heartbeat
  update pipeline.reader_jobs set heartbeat_at = '2026-01-01 00:00:00+00' where id = v_job;
  update pipeline.work_resource_claims set state = 'settled' where resource_key = v_key;
  r := public.svc_reader_job_results_v1(v_job, jsonb_build_array(jsonb_build_object('evidence_id', e[4], 'status', 'ok', 'claim', jsonb_build_object('claim_id', c2, 'generation', g2))));
  select heartbeat_at into v_hb from pipeline.reader_jobs where id = v_job;
  insert into s1618_t values (10, 'reclaimed claim refused (CLAIM_RECLAIMED); no heartbeat credit', r->'refusals'->0->>'reason' = 'CLAIM_RECLAIMED'
    and v_hb = '2026-01-01 00:00:00+00' and not exists (select 1 from pipeline.reader_job_items where job_id = v_job and evidence_id = e[4]), r);

  -- 11 a malformed claim is refused
  r := public.svc_reader_job_results_v1(v_job, jsonb_build_array(jsonb_build_object('evidence_id', e[4], 'status', 'ok', 'claim', jsonb_build_object('claim_id', 'x', 'generation', 'y'))));
  insert into s1618_t values (11, 'malformed claim refused (CLAIM_MALFORMED)', r->'refusals'->0->>'reason' = 'CLAIM_MALFORMED', r);

  -- 12 the receipt before finish: short, with refusals and unfenced counted
  select to_jsonb(x) into rc from pipeline.reader_job_receipts_v1 x where x.job_id = v_job;
  insert into s1618_t values (12, 'receipt names refusals and unfenced; short job incomplete', not (rc->>'complete')::boolean and (rc->>'results_unfenced')::int = 1
    and (rc->>'claim_refused')::int = 4 and (select count(*) from pipeline.reader_job_fence_refusals where job_id = v_job) = 4, rc);

  -- 13 finish: the missing item is recorded as failed and the job closes complete; a repeat changes nothing
  f1 := public.svc_reader_job_finish_v1(v_job, true, 1000, true);
  select to_jsonb(x) into v_before from (select state, items_done, items_failed, items_missing, wall_ms, finished_at from pipeline.reader_jobs where id = v_job) x;
  f2 := public.svc_reader_job_finish_v1(v_job, true, 2000, true);
  select to_jsonb(x) into v_after from (select state, items_done, items_failed, items_missing, wall_ms, finished_at from pipeline.reader_jobs where id = v_job) x;
  insert into s1618_t values (13, 'finish records the missing item, closes done when complete; repeat is idempotent', (f1->>'complete')::boolean and (f1->>'missing')::int = 1
    and v_before->>'state' = 'done' and v_before = v_after and (f2->>'missing')::int = 1, jsonb_build_object('first', f1, 'second', f2, 'job', v_after));

  -- 14 a short job (no manifest for its unaccounted items) cannot close done
  v_old := gen_random_uuid();
  insert into pipeline.reader_jobs (id, route, reader_version, settings_sha256, slot, claim, items_total, state, requested_by, reason)
  values (v_old, 'fields_v1', 's1618-test-' || v_old, 's1618-test', 'reader-98', null, 3, 'running', 's1618-test', 'rolled-back C43 test');
  f1 := public.svc_reader_job_finish_v1(v_old, true, 10, true);
  insert into s1618_t values (14, 'short job closes failed, not done', (select state from pipeline.reader_jobs where id = v_old) = 'failed'
    and not (f1->>'complete')::boolean and (f1->>'unaccounted')::int = 3, f1);

  -- 15 to 18 the four jobs that closed short by 252 items (3 Dec)
  insert into s1618_t
  select 15 + row_number() over (order by j.created_at) - 1, 'regression ' || left(j.id::text, 8) || ' (short ' || (j.items_total - j.items_done) || ')',
         true, jsonb_build_object('finish', public.svc_reader_job_finish_v1(j.id, true, j.wall_ms, true))
    from pipeline.reader_jobs j where j.id in ('6a96f851-d371-4317-9d0e-61ca7d338546', 'da7dd840-bed2-4205-b3df-77ab521c8111',
                                              'be13cf0f-281e-4ede-9623-694e0325637f', '8f77d6c2-476f-4a77-b6d1-08f96a84550e');
  update s1618_t t set pass = (select (r2.complete and r2.recorded_missing > 0) or (not r2.complete and r2.unaccounted > 0)
                                 from pipeline.reader_job_receipts_v1 r2 where left(r2.job_id::text, 8) = substring(t.name from 12 for 8)),
                       detail = t.detail || coalesce((select to_jsonb(r2) from pipeline.reader_job_receipts_v1 r2 where left(r2.job_id::text, 8) = substring(t.name from 12 for 8)), '{}'::jsonb)
   where t.n >= 15;
end $t$;
