-- Guards: S3-Release-QA #2504 and its 17:22 follow-up for s1959 A3 (disposable local copy only; never run on a live project).
-- Cases: split active versions (fees v901, intakes v902 with a different fee block); chronology (the sibling job is OLDER than the stale proof);
-- failed job; other reporting year; submit that creates no job (deduplicated); attempts exhausted.
\set ON_ERROR_STOP 1
create table if not exists public.s1959_stub_mode (dedupe boolean);
delete from public.s1959_stub_mode; insert into public.s1959_stub_mode values (false);
grant all on public.s1959_stub_mode to public;
-- stub of the submit route (a local copy cannot call the reader): like the real route it records a manifest whose version is the one whose mapping
-- equals the mapping given, and an open job; in dedupe mode it creates nothing and answers already_queued (s1881 behaviour)
create or replace function public.svc_ondemand_submit_v1(p_provider uuid, p_route text, p_evidence uuid[] default null, p_pilot_tag text default null, p_mapping jsonb default null, p_fee_year integer default null, p_reason text default null, p_reader_version text default null, p_providers uuid[] default null)
 returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_job uuid := gen_random_uuid(); v_mp jsonb := p_mapping->'by_provider'->(p_provider::text);
begin
  if (select dedupe from public.s1959_stub_mode limit 1) then return jsonb_build_object('jobs', '[]'::jsonb, 'already_queued', cardinality(p_evidence)); end if;
  insert into pipeline.reader_jobs(id, route, reader_version, slot, items_total, state, requested_by, reason, reader_build)
  values (v_job, p_route, 'stub', 0, greatest(1, cardinality(p_evidence)), 'open', 'stub', coalesce(p_reason, 'stub'), 'build-2');
  insert into pipeline.reader_job_manifests(job_id, route, domains, reader_version, settings_json_sha256, mappings, items, items_count, fee_year, created_at)
  values (v_job, p_route, '{}', 'stub', 'stub',
          jsonb_build_array(jsonb_build_object('provider_id', p_provider, 'mapping_version', (select v.version from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.mapping = v_mp order by v.version desc limit 1))),
          (select jsonb_agg(jsonb_build_object('evidence_id', e::text, 'sha256', (select a.content_hash from pipeline.evidence_artifacts a where a.id = e))) from unnest(p_evidence) e), cardinality(p_evidence), p_fee_year, clock_timestamp());
  return jsonb_build_object('jobs', jsonb_build_array(v_job));
end $f$;
-- an ok read of one page by one job (reader_job_item_results is a view over these two tables)
create or replace function public.s1959_ok(p_job uuid, p_ev uuid) returns void language sql as $f$
  insert into pipeline.reader_job_results(evidence_id, route, reader_version, job_id, status) values (p_ev, 'fields_v1', 'stub-' || p_job::text, p_job, 'ok');
  insert into pipeline.reader_job_items(job_id, evidence_id, route, result_reader_version, outcome, status) values (p_job, p_ev, 'fields_v1', 'stub-' || p_job::text, 'new', 'ok');
$f$;
-- the route's current reader build is build-2 (a marker job newer than any other); every fixture job runs on it unless a case says otherwise
insert into pipeline.reader_jobs(id, route, reader_version, slot, items_total, items_done, items_reused, state, requested_by, reason, reader_build, created_at)
values (gen_random_uuid(), 'fields_v1', 'stub', '0', 1, 1, 0, 'done', 'stub', 'current build marker', 'build-2', now() + interval '1 day');
create temp table t as select p.id pid from catalogue.providers p where not exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p.id) and p.lifecycle_status = 'active' limit 1;
insert into pipeline.uni_adapter_mapping_versions(provider_id, version, mapping, state, reason) select pid, 901, '{"patterns":{"intakes":["IntA"]},"fee":{"block":"Fee-A"}}', 'active', 'qa split case' from t;
insert into pipeline.uni_adapter_mapping_versions(provider_id, version, mapping, state, reason) select pid, 902, '{"patterns":{"intakes":["IntB"]},"fee":{"block":"Fee-B"}}', 'active', 'qa split case' from t;
insert into pipeline.mapping_module_state(provider_id, module, active_version) select pid, 'fees', 901 from t union all select pid, 'intakes', 902 from t;
update pipeline.engine_provider_controls set paused = false where provider_id = (select pid from t);
-- page P1: the A1 default job v902 ran at t0 (done, ok) and is OLDER than every key below (chronology case)
create temp table j0 as select gen_random_uuid() job, gen_random_uuid() ev;
insert into pipeline.evidence_artifacts(id, evidence_type, content_hash) select ev, 'source_snapshot', md5(ev::text) from j0;  -- a pinned stored page
insert into pipeline.reader_jobs(id, route, reader_version, slot, items_total, state, requested_by, reason, created_at) select job, 'fields_v1', 'stub', 0, 1, 'done', 'stub', 'fixture', now() - interval '3 hours' from j0;
update pipeline.reader_jobs set reader_build = 'build-2' where id = (select job from j0);
insert into pipeline.reader_job_manifests(job_id, route, domains, reader_version, settings_json_sha256, mappings, items, items_count, fee_year, created_at)
select j0.job, 'fields_v1', '{}', 'stub', 'stub', jsonb_build_array(jsonb_build_object('provider_id', t.pid, 'mapping_version', 902)), jsonb_build_array(jsonb_build_object('evidence_id', j0.ev::text, 'sha256', md5(j0.ev::text))), 1, 2027, now() - interval '3 hours' from t, j0;
select public.s1959_ok(job, ev) from j0;
insert into pipeline.admit_ready_items(provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, state, queued_at, proof_at)
select t.pid, j0.job, f, 2027, j0.ev, 'candidate', 900000001 + (f = 'intakes')::int, 'ready', now() - interval '170 minutes', now() - interval '170 minutes' from t, j0, unnest(array['fees','intakes']) f;
select 'P1 gates: fees on v902 (f), intakes (t)', security.d74_job_mapping_qualified_v1(t.pid, j0.job, 'fees'), security.d74_job_mapping_qualified_v1(t.pid, j0.job, 'intakes') from t, j0;
select 'pass 1', security.admit_reprepare_stale_mapping_v1() - 'groups';
select 'P1 fee key (held REPREPARED v901)', state, reason, settle_detail->>'active_version' from pipeline.admit_ready_items i, j0 where i.job_id = j0.job and field = 'fees';
-- the v901 job finishes; its NEWER intake key is stale for intakes, but the OLDER v902 job already read the same page: superseded, nothing sent
update pipeline.reader_jobs set state = 'done' where id = (select m.job_id from pipeline.reader_job_manifests m, t where m.mappings->0->>'mapping_version' = '901' and m.mappings->0->>'provider_id' = t.pid::text);
select public.s1959_ok(m.job_id, j0.ev) from pipeline.reader_job_manifests m, t, j0 where m.mappings->0->>'mapping_version' = '901' and m.mappings->0->>'provider_id' = t.pid::text;
insert into pipeline.admit_ready_items(provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, state, queued_at, proof_at)
select t.pid, (select m.job_id from pipeline.reader_job_manifests m where m.mappings->0->>'mapping_version' = '901' and m.mappings->0->>'provider_id' = t.pid::text), f, 2027, j0.ev, 'candidate', 900000003 + (f = 'intakes')::int, 'ready', now(), now() from t, j0, unnest(array['fees','intakes']) f;
select 'pass 2 (chronology: expect superseded 1, reprepared 0)', security.admit_reprepare_stale_mapping_v1() - 'groups';
select 'jobs for the provider (expect 2: v902 original, one v901)', count(*) from pipeline.reader_job_manifests m, t where m.mappings->0->>'provider_id' = t.pid::text;
select 'pass 3 (no replay)', security.admit_reprepare_stale_mapping_v1() - 'groups';
-- page P2: an older v901 job FAILED, and a v901 job exists only for 2026: neither covers the 2027 fee key, so it is sent
create temp table j2 as select gen_random_uuid() job902, gen_random_uuid() jobfail, gen_random_uuid() job2026, gen_random_uuid() ev;
insert into pipeline.evidence_artifacts(id, evidence_type, content_hash) select ev, 'source_snapshot', md5(ev::text) from j2;
insert into pipeline.reader_jobs(id, route, reader_version, slot, items_total, state, requested_by, reason, reader_build) select x, 'fields_v1', 'stub', 0, 1, st, 'stub', 'fixture', 'build-2' from j2, lateral (values (job902, 'done'), (jobfail, 'failed'), (job2026, 'done')) v(x, st);
insert into pipeline.reader_job_manifests(job_id, route, domains, reader_version, settings_json_sha256, mappings, items, items_count, fee_year, created_at)
select x, 'fields_v1', '{}', 'stub', 'stub', jsonb_build_array(jsonb_build_object('provider_id', t.pid, 'mapping_version', ver)), jsonb_build_array(jsonb_build_object('evidence_id', j2.ev::text, 'sha256', md5(j2.ev::text))), 1, yr, now() - interval '2 hours'
  from t, j2, lateral (values (job902, 902, 2027), (jobfail, 901, 2027), (job2026, 901, 2026)) v(x, ver, yr);
select public.s1959_ok(x, j2.ev) from j2, lateral (values (job902), (job2026)) v(x);
insert into pipeline.admit_ready_items(provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, state, queued_at, proof_at)
select t.pid, j2.job902, 'fees', 2027, j2.ev, 'candidate', 900000005, 'ready', now(), now() from t, j2;
select 'P2 covered before (failed job and 2026 job do not count: expect null)', security.admit_reprepare_covered_v1(t.pid, 'fees', 901, 2027, j2.ev) from t, j2;
-- the submit is deduplicated (already_queued, no job): the key is NOT held; attempts counted; then exhausted
update public.s1959_stub_mode set dedupe = true;
select 'pass 4 (dedupe: expect reprepared 0, waiting 1)', security.admit_reprepare_stale_mapping_v1() - 'groups';
select 'P2 key after a no-job submit (expect ready, attempts 1)', state, settle_detail->>'reprepare_attempts', left(settle_detail->>'reprepare_refusal', 40) from pipeline.admit_ready_items i, j2 where i.job_id = j2.job902;
update pipeline.admit_ready_items set settle_detail = settle_detail || jsonb_build_object('reprepare_refused_at', now() - interval '2 hours', 'reprepare_attempts', 3) from j2 where job_id = j2.job902;
select 'pass 5 (attempts used up: expect exhausted 1)', security.admit_reprepare_stale_mapping_v1() - 'groups';
select 'P2 key (expect held REPREPARE_EXHAUSTED)', state, reason from pipeline.admit_ready_items i, j2 where i.job_id = j2.job902;
