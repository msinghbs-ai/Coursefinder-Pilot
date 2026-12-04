-- CF-247 s1619 (C46, C47; COORD-20261205-030 (4)): executed cases. Runs only inside a rolled-back rehearsal after 20261213078000. It builds test
-- cycles and a refused job and drives security.mdg_cycle_revision_recheck_v1, security.mdg_cycle_step_v1, the silent-job sweep,
-- security.reader_job_open_v2 and the admit. Nothing here is kept: the rehearsal rolls back.
create temp table s1619_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare v_course uuid; v_contract text; v_scope text; v_au uuid; c1 uuid := gen_random_uuid(); c2 uuid := gen_random_uuid(); c3 uuid := gen_random_uuid();
        c4 uuid := gen_random_uuid(); c5 uuid := gen_random_uuid(); j1 uuid := gen_random_uuid(); r jsonb; v_r1 bigint := 900000000000001; v_r2 bigint := 900000000000002;
        e uuid[]; rc jsonb; v_state text;
begin
  select course_id, projection_contract, scope_key into v_course, v_contract, v_scope from pipeline.refresh_revisions order by acknowledged_at desc limit 1;
  select id into v_au from ref.countries where iso_alpha2 = 'AU';
  -- 1 a held cycle whose revision is pending: the re-check publishes the course again and the cycle continues once acknowledged
  insert into pipeline.refresh_revisions (course_id, projection_contract, scope_key, input_revision, state, requested_at) values (v_course, v_contract, v_scope, v_r1, 'pending', now());
  insert into pipeline.mdg_cycles (id, country_id, provider_ids, state, bursts, sources, jobs, report, requested_by, reason, started_at, admitted_at)
  values (c1, v_au, '{}', 'held', '{}', '{}', '[]', jsonb_build_object('stop', 'HELD:REVISION_UNACKNOWLEDGED (1 admitted course(s) without an acknowledged revision)',
          'fees', jsonb_build_array(jsonb_build_object('publish', jsonb_build_object('revision', v_r1, 'courses', 1, 'acknowledged', 0)))), 's1619-test', 'C46 test', now(), now());
  begin r := security.mdg_cycle_revision_recheck_v1(c1); exception when others then r := jsonb_build_object('error', sqlerrm); end;
  select state into v_state from pipeline.mdg_cycles where id = c1;
  insert into s1619_t values (1, 'C46: pending revision re-published; admitted once acknowledged (held while the publisher is busy)',
    (r->>'recheck' = 'acknowledged' and v_state = 'admitted') or (r->>'recheck' = 'held' and (r->>'republished')::int >= 1 and v_state = 'held'), r);
  -- 2 past the window: the cycle ends failed with that reason
  insert into pipeline.refresh_revisions (course_id, projection_contract, scope_key, input_revision, state, requested_at) values (v_course, v_contract, v_scope, v_r2, 'pending', now() - interval '25 hours');
  insert into pipeline.mdg_cycles (id, country_id, provider_ids, state, bursts, sources, jobs, report, requested_by, reason, started_at, admitted_at)
  values (c2, v_au, '{}', 'held', '{}', '{}', '[]', jsonb_build_object('stop', 'HELD:REVISION_UNACKNOWLEDGED (1)',
          'fees', jsonb_build_array(jsonb_build_object('publish', jsonb_build_object('revision', v_r2)))), 's1619-test', 'C46 test', now() - interval '26 hours', now() - interval '25 hours');
  r := security.mdg_cycle_revision_recheck_v1(c2);
  insert into s1619_t values (2, 'C46: after 24 hours the cycle ends failed with that reason', r->>'recheck' = 'failed'
    and (select state = 'ended' and report->>'result' = 'failed' and report->>'stop' like 'FAILED:REVISION_UNACKNOWLEDGED%' from pipeline.mdg_cycles where id = c2), r);
  -- 3 a step call re-checks a held cycle (revision with nothing left to acknowledge)
  insert into pipeline.mdg_cycles (id, country_id, provider_ids, state, bursts, sources, jobs, report, requested_by, reason, started_at, admitted_at)
  values (c3, v_au, '{}', 'held', '{}', '{}', '[]', jsonb_build_object('stop', 'HELD:REVISION_UNACKNOWLEDGED (0)'), 's1619-test', 'C46 test', now(), now());
  begin r := security.mdg_cycle_step_v1(c3); exception when others then r := jsonb_build_object('error', sqlerrm); end;
  insert into s1619_t values (3, 'C46: a step call re-checks the held cycle', (select state from pipeline.mdg_cycles where id = c3) in ('admitted', 'ended'), r);
  -- 4 the silent-job sweep re-checks a held cycle
  insert into pipeline.mdg_cycles (id, country_id, provider_ids, state, bursts, sources, jobs, report, requested_by, reason, started_at, admitted_at)
  values (c4, v_au, '{}', 'held', '{}', '{}', '[]', jsonb_build_object('stop', 'HELD:REVISION_UNACKNOWLEDGED (0)'), 's1619-test', 'C46 test', now(), now());
  begin r := security.reader_job_silent_sweep_v1(); exception when others then r := jsonb_build_object('error', sqlerrm, 'revision_rechecks', '[]'::jsonb); end;
  insert into s1619_t values (4, 'C46: the sweep re-checks the held cycle', (select state from pipeline.mdg_cycles where id = c4) = 'admitted'
    and jsonb_array_length(r->'revision_rechecks') >= 1, jsonb_build_object('rechecks', r->'revision_rechecks', 'restarted', r->'restarted', 'probed', r->'probed'));
  -- 5 a held cycle that is not held for a revision is left alone
  r := security.mdg_cycle_revision_recheck_v1(c2);
  insert into s1619_t values (5, 'C46: a cycle not held for a revision is not re-checked', r->>'recheck' = 'not held for a revision', r);
  -- 6 C47: a job refused when it is opened records its terminal receipt at once
  select array_agg(id) into e from (select ev.id from pipeline.evidence_artifacts ev where ev.storage_path is not null and ev.content_hash ~ '^[0-9a-f]{64}$' order by ev.id limit 3) s;
  insert into pipeline.reader_job_manifests (job_id, route, domains, reader_version, items, items_count, settings_json_sha256)
  values (j1, 'fields_v1', array['test'], 's1619-test', (select jsonb_agg(jsonb_build_object('evidence_id', x)) from unnest(e) x), 3, 's1619-test');
  -- refused by the kill switch, turned off only inside this rolled-back test (an unknown route cannot be stored: reader_jobs_route_check)
  update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'cloudflare_reader.on';
  r := security.reader_job_open_v2(j1, 'fields_v1', 3, 's1619-test', 's1619-test', 's1619-test', 'C47 test');
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'cloudflare_reader.on';
  select to_jsonb(x) into rc from pipeline.reader_job_receipts_v1 x where x.job_id = j1;
  insert into s1619_t values (6, 'C47: a refused job has a complete terminal receipt with its items recorded refused', r->>'state' = 'refused'
    and (rc->>'complete')::boolean and (rc->>'recorded_refused')::int = 3 and (rc->>'results_ok')::int = 0 and (rc->>'recorded_missing')::int = 0,
    jsonb_build_object('open', r, 'receipt', rc));
  -- 7 C47: the receipt is written once (a repeat records nothing)
  insert into s1619_t values (7, 'C47: the refused receipt is written once', security.reader_job_refused_receipt_v1(j1) = 0, null);
  -- 8 C47: a cycle whose only job was refused is not held for an incomplete receipt
  insert into pipeline.mdg_cycles (id, country_id, provider_ids, state, bursts, sources, jobs, report, requested_by, reason, started_at)
  values (c5, v_au, '{}', 'reading', '{}', '{}', jsonb_build_array(j1::text), '{}', 's1619-test', 'C47 test', now());
  begin r := security.mdg_cycle_admit_v1(c5); exception when others then r := jsonb_build_object('error', sqlerrm); end;
  insert into s1619_t values (8, 'C47: the admit counts the refused job''s receipt as complete', coalesce(r->>'stop', '') <> 'HELD:INCOMPLETE_RECEIPT'
    and (select (report->'c23'->'receipts'->>'complete')::int = 1 from pipeline.mdg_cycles where id = c5), jsonb_build_object('admit', r - 'fees' - 'intakes', 'c23', (select report->'c23' from pipeline.mdg_cycles where id = c5)));
end $t$;
