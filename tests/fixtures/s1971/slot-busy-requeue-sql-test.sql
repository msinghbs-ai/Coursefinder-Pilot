-- CF-247 s1971 ECB-1 (SS-Programme-Control #3315, #3318): a slot-busy requeue against the real function. A typed job (fee + intake, when the
-- requested_fields column of s1966 exists) is re-queued once; the new manifest carries every column of the old one (requested_fields included) with
-- only the job id and time changed; both items' requested fields and inputs follow, and a sibling's existing outcome under the old job is kept
-- (SS-Programme-Control #3336); a second call does not duplicate; a missing dispatch, a job not failed and the limit are refusals, never success.
-- Triggers off (replica role); rolled back; every row must say ok = true.
begin;
set local session_replication_role = replica;
create temp table s1971_out(n int, label text, ok boolean, detail text) on commit drop;
do $t$
declare j1 uuid := gen_random_uuid(); j2 uuid := gen_random_uuid(); j3 uuid := gen_random_uuid(); r jsonb; r2 jsonb; v_new uuid; typed boolean;
        old_m jsonb; new_m jsonb; sib_before jsonb;
begin
  typed := exists (select 1 from pg_attribute where attrelid = 'pipeline.reader_job_manifests'::regclass and attname = 'requested_fields' and not attisdropped);
  insert into pipeline.reader_jobs (id, route, reader_version, settings_sha256, slot, items_total, state, requested_by, reason)
  values (j1, 'fields_v1', 'fields-v1', 'x', 'reader-01', 2, 'failed', 'ondemand-submit', 's1971 test'),
         (j3, 'fields_v1', 'fields-v1', 'x', 'reader-01', 1, 'running', 'ondemand-submit', 's1971 test');
  insert into pipeline.reader_submissions (job_id, route, items, reader_version, requested_by, reason) values (j1, 'fields_v1', 2, 'fields-v1', 'ondemand-submit', 's1971 test');
  insert into pipeline.reader_job_manifests (job_id, route, domains, reader_version, items, items_count, settings_json_sha256)
  values (j1, 'fields_v1', '{}', 'fields-v1', '[{"evidence_id":"00000000-0000-4000-8000-0000000000e1","sha256":"a"},{"evidence_id":"00000000-0000-4000-8000-0000000000e2","sha256":"b"},{"evidence_id":"00000000-0000-4000-8000-0000000000e3","sha256":"e"}]', 3, 'x');
  if typed then
    execute format($u$update pipeline.reader_job_manifests set requested_fields = %L::jsonb where job_id = %L$u$,
      '[{"job_id":"' || j1 || '","evidence_id":"00000000-0000-4000-8000-0000000000e1","variant":"international","fields":["fees","intakes"],"target_year":2027},'
      || '{"job_id":"' || j1 || '","evidence_id":"00000000-0000-4000-8000-0000000000e2","variant":null,"fields":["fees"],"target_year":2027},'
      || '{"job_id":"' || j1 || '","evidence_id":"00000000-0000-4000-8000-0000000000e3","variant":null,"fields":["intakes"],"target_year":2027}]', j1);
  end if;
  -- SS-Programme-Control #3336: both items' inputs, and a sibling (e2) with a legitimate outcome already recorded under the old job
  insert into pipeline.reader_item_inputs (job_id, evidence_id, route, evidence_sha256, input_sha256)
  values (j1, '00000000-0000-4000-8000-0000000000e1', 'fields_v1', repeat('a', 64), repeat('c', 64)), (j1, '00000000-0000-4000-8000-0000000000e2', 'fields_v1', repeat('b', 64), repeat('d', 64)),
         (j1, '00000000-0000-4000-8000-0000000000e3', 'fields_v1', repeat('e', 64), repeat('f', 64));
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256)
  values ('00000000-0000-4000-8000-0000000000e2', 'fields_v1', 'fields-v1-s1971', j1, 'ok', '{"ok": true, "fee_status": "read"}', repeat('b', 64));
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt, fenced)
  values (j1, '00000000-0000-4000-8000-0000000000e2', 'fields_v1', 'fields-v1-s1971', 'new', 'ok', 'result', true);
  -- SS-Programme-Control #3340: a failed sibling (e3) under the old job, with its failed result
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, error, evidence_sha256)
  values ('00000000-0000-4000-8000-0000000000e3', 'fields_v1', 'fields-v1-s1971', j1, 'failed', null, 'READ_FAILED', repeat('e', 64));
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt, fenced)
  values (j1, '00000000-0000-4000-8000-0000000000e3', 'fields_v1', 'fields-v1-s1971', 'new', 'failed', 'result', false);
  select jsonb_agg(to_jsonb(i) order by i.evidence_id) into sib_before from pipeline.reader_job_items i where i.job_id = j1;
  insert into pipeline.reader_dispatch_queue (job_id, body, state) values (j1, jsonb_build_object('action', 'dispatch', 'job_id', j1, 'route', 'fields_v1'), 'opened'),
                                                                         (j3, jsonb_build_object('action', 'dispatch', 'job_id', j3, 'route', 'fields_v1'), 'opened');
  r := security.reader_job_slot_busy_v1(j1); v_new := (r->>'job')::uuid;
  insert into s1971_out values (1, 'requeued once as a new job', (r->>'ok')::boolean and v_new is not null and v_new <> j1, r::text);
  r2 := security.reader_job_slot_busy_v1(j1);
  insert into s1971_out values (2, 'a second call (lost answer, retry) does not duplicate', (r2->>'ok')::boolean and r2->>'already' = v_new::text
    and (select count(*) from pipeline.reader_dispatch_queue where body->>'slot_busy_retry_of' = j1::text) = 1, r2::text);
  select to_jsonb(m) - 'job_id' - 'created_at' into old_m from pipeline.reader_job_manifests m where job_id = j1;
  select to_jsonb(m) - 'job_id' - 'created_at' into new_m from pipeline.reader_job_manifests m where job_id = v_new;
  insert into s1971_out values (3, 'the new manifest carries every column (typed requested_fields: ' || typed || ')',
    new_m is not null and (old_m - 'requested_fields') = (new_m - 'requested_fields')
    and (not typed or ((select jsonb_agg(e - 'job_id') from jsonb_array_elements(old_m->'requested_fields') e) = (select jsonb_agg(e - 'job_id') from jsonb_array_elements(new_m->'requested_fields') e)
                       and not exists (select 1 from jsonb_array_elements(new_m->'requested_fields') e where e->>'job_id' is distinct from v_new::text))),
    coalesce(new_m->>'requested_fields', 'no column'));
  insert into s1971_out values (4, 'the new dispatch is queued with lineage', exists (select 1 from pipeline.reader_dispatch_queue where job_id = v_new and state = 'queued'
    and body->>'job_id' = v_new::text and body->>'slot_busy_retry_of' = j1::text and body->>'slot_busy_retries' = '1'), null);
  insert into s1971_out values (8, 'all three items requested: three entries, each re-pointed to the new job (typed: ' || typed || ')',
    not typed or (jsonb_array_length(new_m->'requested_fields') = 3
      and (select count(*) from jsonb_array_elements(new_m->'requested_fields') e where e->>'job_id' = v_new::text) = 3
      and (select jsonb_agg(e->'fields' order by e->>'evidence_id') from jsonb_array_elements(new_m->'requested_fields') e) = '[["fees","intakes"],["fees"],["intakes"]]'::jsonb),
    coalesce(new_m->>'requested_fields', 'no column'));
  insert into s1971_out values (9, 'every item''s inputs copied to the new job, evidence and input hashes unchanged',
    (select jsonb_agg(jsonb_build_array(evidence_id, evidence_sha256, input_sha256) order by evidence_id) from pipeline.reader_item_inputs where job_id = v_new)
      = (select jsonb_agg(jsonb_build_array(evidence_id, evidence_sha256, input_sha256) order by evidence_id) from pipeline.reader_item_inputs where job_id = j1),
    (select count(*)::text from pipeline.reader_item_inputs where job_id = v_new));
  insert into s1971_out values (10, 'the sibling''s existing outcome under the old job is kept unchanged (item row and result)',
    (select jsonb_agg(to_jsonb(i) order by i.evidence_id) from pipeline.reader_job_items i where i.job_id = j1) = sib_before
      and exists (select 1 from pipeline.reader_job_results r where r.job_id = j1 and r.evidence_id = '00000000-0000-4000-8000-0000000000e2' and r.status = 'ok'),
    null);
  insert into s1971_out values (11, 'the failed sibling''s outcome under the old job is kept: item failed, result failed with its error',
    exists (select 1 from pipeline.reader_job_items i where i.job_id = j1 and i.evidence_id = '00000000-0000-4000-8000-0000000000e3' and i.status = 'failed')
      and exists (select 1 from pipeline.reader_job_results r where r.job_id = j1 and r.evidence_id = '00000000-0000-4000-8000-0000000000e3' and r.status = 'failed' and r.error = 'READ_FAILED'),
    null);
  insert into s1971_out values (12, 'the failed sibling''s field intent and input follow to the new job (typed: ' || typed || ')',
    (not typed or exists (select 1 from jsonb_array_elements(new_m->'requested_fields') e where e->>'evidence_id' = '00000000-0000-4000-8000-0000000000e3'
                            and e->>'job_id' = v_new::text and e->'fields' = '["intakes"]'::jsonb))
      and exists (select 1 from pipeline.reader_item_inputs where job_id = v_new and evidence_id = '00000000-0000-4000-8000-0000000000e3' and input_sha256 = repeat('f', 64)),
    null);
  insert into s1971_out values (13, 'after the lost-answer retry: one new job only, the failed sibling once in it, no result under the new job',
    (select count(*) from pipeline.reader_dispatch_queue where body->>'slot_busy_retry_of' = j1::text) = 1
      and (select count(*) from pipeline.reader_item_inputs where job_id = v_new and evidence_id = '00000000-0000-4000-8000-0000000000e3') = 1
      and not exists (select 1 from pipeline.reader_job_results where job_id = v_new),
    null);
  r := security.reader_job_slot_busy_v1(j2);
  insert into s1971_out values (5, 'no dispatch: refused, not success', r->>'ok' = 'false' and r->>'code' = 'NO_DISPATCH', r::text);
  r := security.reader_job_slot_busy_v1(j3);
  insert into s1971_out values (6, 'a job not failed: refused, not success', r->>'ok' = 'false' and r->>'code' = 'JOB_NOT_FAILED', r::text);
  insert into pipeline.reader_jobs (id, route, reader_version, settings_sha256, slot, items_total, state, requested_by, reason)
  values (v_new, 'fields_v1', 'fields-v1', 'x', 'reader-02', 2, 'failed', 'ondemand-submit', 's1971 test');  -- the re-queued job opened and was refused again
  update pipeline.reader_dispatch_queue set body = body || jsonb_build_object('slot_busy_retries', 20) where job_id = v_new;
  r := security.reader_job_slot_busy_v1(v_new);
  insert into s1971_out values (7, 'the limit reached: a terminal refusal, not success', r->>'ok' = 'false' and r->>'code' = 'REQUEUE_LIMIT', r::text);
end $t$;
select n, label, ok, detail from s1971_out order by n;
select count(*) filter (where ok) passed, count(*) total from s1971_out;
rollback;
