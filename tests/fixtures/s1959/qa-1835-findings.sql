-- Guards: S3-Release-QA 15 Dec 2026 18:35 findings for s1959 (disposable local copy only; never run on a live project). Run after
-- qa-split-active-version-case.sql's stub (svc_ondemand_submit_v1 and s1959_ok) is in place.
-- Cases: missing module pointer (a fee job is never writable through another module's pointer); unpinned page (no content hash: never covered,
-- never sent); in-flight predecessor that FAILED is reopened and sent again; in-flight predecessor that finished done becomes final; one budget
-- for the inactive sweep and the requeue. The concurrent-settlement case is run by qa-1835-concurrent-settlement.sh.
\set ON_ERROR_STOP 1
delete from public.s1959_stub_mode; insert into public.s1959_stub_mode values (false);
-- disposable copy: every other key is set aside so the counts below are exact
update pipeline.admit_ready_items set state = 'not_lacking' where state in ('ready', 'judged', 'held') and source_row_id not between 910000000 and 910999999;
create temp table q as select p.id pid from catalogue.providers p
 where not exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p.id) and p.lifecycle_status = 'active'
 order by p.id limit 1;
insert into pipeline.uni_adapter_mapping_versions(provider_id, version, mapping, state, reason) select pid, 901, '{"patterns":{"intakes":["IntA"]},"fee":{"block":"Fee-A"}}', 'active', 'qa 18:35 case' from q;
insert into pipeline.uni_adapter_mapping_versions(provider_id, version, mapping, state, reason) select pid, 902, '{"patterns":{"intakes":["IntB"]},"fee":{"block":"Fee-B"}}', 'active', 'qa 18:35 case' from q;
-- only the intakes module has an explicitly active pointer (v902); fees has none
insert into pipeline.mapping_module_state(provider_id, module, active_version) select pid, 'intakes', 902 from q;
update pipeline.engine_provider_controls set paused = false where provider_id = (select pid from q);
create temp table c as select gen_random_uuid() job902, gen_random_uuid() job901, gen_random_uuid() ev1, gen_random_uuid() ev_unpinned,
                              gen_random_uuid() ev_fail, gen_random_uuid() ev_done, gen_random_uuid() job_open_fail, gen_random_uuid() job_open_done;
insert into pipeline.evidence_artifacts(id, evidence_type, content_hash)
select x, 'source_snapshot', h from c, lateral (values (ev1, md5(ev1::text)), (ev_unpinned, null), (ev_fail, md5(ev_fail::text)), (ev_done, md5(ev_done::text))) v(x, h);
insert into pipeline.reader_jobs(id, route, reader_version, slot, items_total, state, requested_by, reason, reader_build)
select x, 'fields_v1', 'stub', 0, 1, st, 'stub', 'fixture', 'build-2' from c, lateral (values (job902, 'done'), (job901, 'done'), (job_open_fail, 'open'), (job_open_done, 'open')) v(x, st);
insert into pipeline.reader_job_manifests(job_id, route, domains, reader_version, settings_json_sha256, mappings, items, items_count, fee_year, created_at)
select x, 'fields_v1', '{}', 'stub', 'stub', jsonb_build_array(jsonb_build_object('provider_id', q.pid, 'mapping_version', ver)), it, jsonb_array_length(it), 2027, now() - interval '1 hour'
  from q, c, lateral (values
    (job902, 902, jsonb_build_array(jsonb_build_object('evidence_id', ev1::text, 'sha256', md5(ev1::text)), jsonb_build_object('evidence_id', ev_unpinned::text))),
    (job901, 901, jsonb_build_array(jsonb_build_object('evidence_id', ev_unpinned::text), jsonb_build_object('evidence_id', ev_fail::text, 'sha256', md5(ev_fail::text)),
                                    jsonb_build_object('evidence_id', ev_done::text, 'sha256', md5(ev_done::text)))),
    (job_open_fail, 902, jsonb_build_array(jsonb_build_object('evidence_id', ev_fail::text, 'sha256', md5(ev_fail::text)))),
    (job_open_done, 902, jsonb_build_array(jsonb_build_object('evidence_id', ev_done::text, 'sha256', md5(ev_done::text))))) v(x, ver, it);
select public.s1959_ok(job902, x) from c, lateral (values (ev1), (ev_unpinned)) v(x);  -- the unpinned page has an ok result by id only
select public.s1959_ok(job901, x) from c, lateral (values (ev_unpinned), (ev_fail), (ev_done)) v(x);

-- missing pointer: a fee key read on the v902 job. Intakes v902 is active, fees has no pointer: the fee job is not writable.
select 'missing pointer gates: fees on v902 (expect f), intakes on v902 (expect t)',
       security.d74_job_mapping_qualified_v1(q.pid, c.job902, 'fees'), security.d74_job_mapping_qualified_v1(q.pid, c.job902, 'intakes') from q, c;
insert into pipeline.admit_ready_items(provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, state, reason, queued_at, proof_at)
select q.pid, c.job902, f, 2027, c.ev1, 'candidate', 910000001 + (f = 'intakes')::int, 'judged', 'NO_ROW_OFFERED', now() - interval '50 minutes', now() - interval '50 minutes'
  from q, c, unnest(array['fees', 'intakes']) f;
select 'D (missing pointer: expect requeued 1, held_no_active_mapping 1)', security.admit_judged_requeue_v1();
select 'missing pointer keys', field, state, reason from pipeline.admit_ready_items where source_row_id in (910000001, 910000002) order by field;

-- unpinned page: a stale intake key whose stored page has no content hash; a v902 job lists the page by id only. Never covered, never sent.
insert into pipeline.admit_ready_items(provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, state, queued_at, proof_at)
select q.pid, c.job901, 'intakes', 2027, c.ev_unpinned, 'candidate', 910000003, 'ready', now() - interval '40 minutes', now() - interval '40 minutes' from q, c;
select 'unpinned covered (expect null)', security.admit_reprepare_covered_v1(q.pid, 'intakes', 902, 2027, c.ev_unpinned) from q, c;

-- in-flight predecessors: two stale intake keys whose pages an open v902 job is reading
insert into pipeline.admit_ready_items(provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, state, queued_at, proof_at)
select q.pid, c.job901, 'intakes', 2027, x, 'candidate', 910000004 + n, 'ready', now() - interval '30 minutes', now() - interval '30 minutes' from q, c, lateral (values (ev_fail, 0), (ev_done, 1)) v(x, n);
create temp table jobs_before as select count(*) n from pipeline.reader_job_manifests m, q where m.mappings->0->>'provider_id' = q.pid::text;
select 'A3 pass 1 (expect unpinned 1, superseded 2, reprepared 0)', security.admit_reprepare_stale_mapping_v1() - 'groups';
select 'pass 1 keys', source_row_id, state, reason, settle_detail->>'covered' from pipeline.admit_ready_items where source_row_id between 910000003 and 910000005 order by 1;
select 'no job created for the unpinned page (expect 0)', (select count(*) from pipeline.reader_job_manifests m, q where m.mappings->0->>'provider_id' = q.pid::text) - n from jobs_before;

-- the predecessor of one page FAILED, the other finished done with an ok result
update pipeline.reader_jobs set state = 'failed' where id = (select job_open_fail from c);
update pipeline.reader_jobs set state = 'done' where id = (select job_open_done from c);
select public.s1959_ok(job_open_done, ev_done) from c;
select 'A3 pass 2 (expect in_flight_rechecked 1, reprepared 1: the failed page is sent again)', security.admit_reprepare_stale_mapping_v1() - 'groups';
select 'pass 2 keys (failed: held REPREPARED in_flight, new job; done: held SUPERSEDED covered done)', source_row_id, state, reason, settle_detail->>'covered'
  from pipeline.admit_ready_items where source_row_id in (910000004, 910000005) order by 1;
select 'new job for the failed page under v902 (expect 1)', count(*) from pipeline.reader_job_manifests m, q, c
 where m.mappings->0->>'provider_id' = q.pid::text and m.mappings->0->>'mapping_version' = '902' and m.job_id not in (c.job902, c.job_open_fail, c.job_open_done)
   and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', c.ev_fail::text, 'sha256', md5(c.ev_fail::text)));
select 'A3 pass 3 (no replay: expect reprepared 0, superseded 0, in_flight_rechecked 0: the sent key waits admit.reprepare_retry_minutes)', security.admit_reprepare_stale_mapping_v1() - 'groups';

-- S3-Release-QA 19:25 T15, bounded recovery: every replacement that is sent and then fails counts; after admit.reprepare_max_attempts (3) the
-- key is held REPREPARE_EXHAUSTED. Each round: the newest job for the page FAILS, the wait is passed, A3 runs.
create or replace function pg_temp.t15_round() returns jsonb language plpgsql as $f$
begin
  update pipeline.reader_jobs set state = 'failed' where id in (select m.job_id from pipeline.reader_job_manifests m, c where m.items @> jsonb_build_array(jsonb_build_object('evidence_id', c.ev_fail::text, 'sha256', md5(c.ev_fail::text))));
  update pipeline.admit_ready_items set settle_detail = settle_detail || jsonb_build_object('reprepare_sent_at', now() - interval '2 hours') where source_row_id = 910000004;
  return security.admit_reprepare_stale_mapping_v1() - 'groups';
end $f$;
select 'T15 round 1 (expect reprepared 1)', pg_temp.t15_round();
select 'T15 round 2 (expect reprepared 1)', pg_temp.t15_round();
select 'T15 round 3 (expect exhausted 1: three sends already counted)', pg_temp.t15_round();
select 'T15 key (expect held REPREPARE_EXHAUSTED, attempts 3, 3 jobs in its lineage)', state, reason, settle_detail->>'reprepare_attempts', jsonb_array_length(settle_detail->'reprepare_jobs')
  from pipeline.admit_ready_items where source_row_id = 910000004;
select 'T15 jobs sent for the failed page by A3 (expect 3, no more)', count(*) from pipeline.reader_job_manifests m, c
 where m.job_id not in (c.job901, c.job_open_fail) and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', c.ev_fail::text, 'sha256', md5(c.ev_fail::text)));
select 'T15 round 4 (expect nothing sent)', pg_temp.t15_round();

-- T11, current reader build: a done job on an OLDER build that read the page does not cover it (fail closed)
create temp table b as select gen_random_uuid() job_old, gen_random_uuid() ev from c;
insert into pipeline.evidence_artifacts(id, evidence_type, content_hash) select ev, 'source_snapshot', md5(ev::text) from b;
insert into pipeline.reader_jobs(id, route, reader_version, slot, items_total, items_done, state, requested_by, reason, reader_build) select job_old, 'fields_v1', 'stub', '0', 1, 1, 'done', 'stub', 'fixture', 'build-1' from b;
insert into pipeline.reader_job_manifests(job_id, route, domains, reader_version, settings_json_sha256, mappings, items, items_count, fee_year)
select b.job_old, 'fields_v1', '{}', 'stub', 'stub', jsonb_build_array(jsonb_build_object('provider_id', q.pid, 'mapping_version', 902)), jsonb_build_array(jsonb_build_object('evidence_id', b.ev::text, 'sha256', md5(b.ev::text))), 1, 2027 from q, b;
select public.s1959_ok(job_old, ev) from b;
select 'T11 page read on build-1 only (expect null)', security.admit_reprepare_covered_v1(q.pid, 'intakes', 902, 2027, b.ev) from q, b;
update pipeline.reader_jobs set reader_build = 'build-2' where id = (select job_old from b);
select 'T11 same job on the current build-2 (expect done)', security.admit_reprepare_covered_v1(q.pid, 'intakes', 902, 2027, b.ev) from q, b;

-- T16, fair selection: budget 3; the three oldest stale keys are english (no english pointer), the fourth an intake key with a pointer.
-- Same tick: the intake key is sent, and the remaining budget (2) holds the two oldest english keys NO_ACTIVE_MAPPING; the next tick the third.
update pipeline.platform_toolset_settings set value = to_jsonb(3) where toolset_key = 'pipeline' and key = 'admit.reprepare_per_run';
create temp table f as select gen_random_uuid() ev from c;
insert into pipeline.evidence_artifacts(id, evidence_type, content_hash) select ev, 'source_snapshot', md5(ev::text) from f;
insert into pipeline.admit_ready_items(provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, state, queued_at, proof_at, updated_at)
select q.pid, c.job901, 'english', 2027, f.ev, 'candidate', 910000010 + n, 'ready', now(), now(), now() - interval '3 days' + n * interval '1 minute' from q, c, f, generate_series(0, 2) n;
insert into pipeline.admit_ready_items(provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, state, queued_at, proof_at, updated_at)
select q.pid, c.job901, 'intakes', 2027, f.ev, 'candidate', 910000013, 'ready', now(), now(), now() - interval '1 day' from q, c, f;
select 'T16 tick 1 (expect reprepared 1, held_no_active_mapping 2)', security.admit_reprepare_stale_mapping_v1() - 'groups';
select 'T16 tick 2 (expect held_no_active_mapping 1)', security.admit_reprepare_stale_mapping_v1() - 'groups';
select 'T16 keys', source_row_id, field, state, reason from pipeline.admit_ready_items where source_row_id between 910000010 and 910000013 order by 1;

-- one budget per run: one key of an inactive course and one requeueable key, budget 1
update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'admit.judged_requeue_per_run';
create temp table ic as select c.id cid from catalogue.courses c where c.lifecycle_status = 'active' order by c.id limit 1;
update catalogue.courses set lifecycle_status = 'inactive' where id = (select cid from ic);
insert into pipeline.admit_ready_items(provider_id, job_id, course_id, field, reporting_year, evidence_id, source, source_row_id, state, queued_at, proof_at)
select q.pid, c.job902, ic.cid, 'intakes', 2027, c.ev1, 'candidate', 910000006, 'ready', now(), now() from q, c, ic;
insert into pipeline.admit_ready_items(provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, state, reason, queued_at, proof_at)
select q.pid, c.job902, 'intakes', 2026, c.ev1, 'candidate', 910000007, 'judged', 'NO_ROW_OFFERED', now(), now() from q, c;
select 'D budget 1, run 1 (expect held_course_inactive 1, requeued 0)', security.admit_judged_requeue_v1();
select 'D budget 1, run 2 (expect held_course_inactive 0, requeued 1)', security.admit_judged_requeue_v1();
