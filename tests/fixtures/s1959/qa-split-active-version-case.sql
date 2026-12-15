-- Guards: S3-Release-QA #2504 split active-version case for s1959 A3 (disposable local copy only; never run on a live project).
\set ON_ERROR_STOP 1
-- disposable local copy only: S3-Release-QA #2504 split active-version case
-- stub of the submit route (the local copy cannot call the reader): records a manifest exactly as the real route does (version = the version whose mapping equals the one given)
create or replace function public.svc_ondemand_submit_v1(p_provider uuid, p_route text, p_evidence uuid[] default null, p_pilot_tag text default null, p_mapping jsonb default null, p_fee_year integer default null, p_reason text default null, p_reader_version text default null, p_providers uuid[] default null)
 returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_job uuid := gen_random_uuid(); v_mp jsonb := p_mapping->'by_provider'->(p_provider::text);
begin
  insert into pipeline.reader_job_manifests(job_id, route, domains, reader_version, settings_json_sha256, mappings, items, items_count, fee_year, created_at)
  values (v_job, p_route, '{}', 'stub', 'stub',
          jsonb_build_array(jsonb_build_object('provider_id', p_provider, 'mapping_version', (select v.version from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.mapping = v_mp order by v.version desc limit 1))),
          (select jsonb_agg(jsonb_build_object('evidence_id', e::text)) from unnest(p_evidence) e), cardinality(p_evidence), p_fee_year, clock_timestamp());
  return jsonb_build_object('job_id', v_job);
end $f$;
create temp table t as select p.id pid from catalogue.providers p where not exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p.id) and p.lifecycle_status = 'active' limit 1;
insert into pipeline.uni_adapter_mapping_versions(provider_id, version, mapping, state, reason) select pid, 901, '{"patterns":{"intakes":["IntA"]},"fee":{"block":"Fee-A"}}', 'active', 'qa split case' from t;
insert into pipeline.uni_adapter_mapping_versions(provider_id, version, mapping, state, reason) select pid, 902, '{"patterns":{"intakes":["IntB"]},"fee":{"block":"Fee-B"}}', 'active', 'qa split case' from t;
insert into pipeline.mapping_module_state(provider_id, module, active_version) select pid, 'fees', 901 from t union all select pid, 'intakes', 902 from t;
-- the A1 default job: v902 (highest active for any module), one page; it yields one fee key and one intake key
create temp table j0 as select gen_random_uuid() job, gen_random_uuid() ev;
insert into pipeline.reader_job_manifests(job_id, route, domains, reader_version, settings_json_sha256, mappings, items, items_count, created_at)
select j0.job, 'fields_v1', '{}', 'stub', 'stub', jsonb_build_array(jsonb_build_object('provider_id', t.pid, 'mapping_version', 902)), jsonb_build_array(jsonb_build_object('evidence_id', j0.ev::text)), 1, now() - interval '1 hour' from t, j0;
insert into pipeline.admit_ready_items(provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, state, queued_at, proof_at)
select t.pid, j0.job, f, 2027, j0.ev, 'candidate', 900000001 + (f = 'intakes')::int, 'ready', now() - interval '50 minutes', now() - interval '50 minutes' from t, j0, unnest(array['fees','intakes']) f;
select 'gate fees on v902 job (expect f)', security.d74_job_mapping_qualified_v1(t.pid, j0.job, 'fees'), 'gate intakes (expect t)', security.d74_job_mapping_qualified_v1(t.pid, j0.job, 'intakes') from t, j0;
update pipeline.engine_provider_controls set paused = false where provider_id = (select pid from t);
select 'pass 1', security.admit_reprepare_stale_mapping_v1() - 'groups';
select 'pass 1 new job version (expect 901 only)', string_agg(m.mappings->0->>'mapping_version', ',') from pipeline.reader_job_manifests m, t where m.mappings->0->>'provider_id' = t.pid::text and m.job_id <> (select job from j0);
select 'fee key state', state, reason, settle_detail->>'active_version' from pipeline.admit_ready_items i, j0 where i.job_id = j0.job and field='fees';
select 'intake key untouched (expect ready)', state from pipeline.admit_ready_items i, j0 where i.job_id = j0.job and field='intakes';
-- the v901 job yields its own keys: fee (passes) and intake (stale for intakes, but intake v902 already read this page)
insert into pipeline.admit_ready_items(provider_id, job_id, field, reporting_year, evidence_id, source, source_row_id, state, queued_at, proof_at)
select t.pid, (select m.job_id from pipeline.reader_job_manifests m where m.mappings->0->>'mapping_version' = '901' and m.mappings->0->>'provider_id' = t.pid::text), f, 2027, j0.ev, 'candidate', 900000003 + (f = 'intakes')::int, 'ready', now() - interval '61 minutes', now() - interval '61 minutes' from t, j0, unnest(array['fees','intakes']) f;
select 'gate fees on v901 job (expect t)', security.d74_job_mapping_qualified_v1(t.pid, m.job_id, 'fees') from t, pipeline.reader_job_manifests m where m.mappings->0->>'mapping_version' = '901' and m.mappings->0->>'provider_id' = t.pid::text;
select 'pass 2', security.admit_reprepare_stale_mapping_v1() - 'groups';
select 'pass 2 jobs created (expect still 1 new)', count(*) from pipeline.reader_job_manifests m, t where m.mappings->0->>'provider_id' = t.pid::text and m.job_id <> (select job from j0);
select 'v901 job intake key', state, reason from pipeline.admit_ready_items i where i.field='intakes' and i.job_id = (select m.job_id from pipeline.reader_job_manifests m, t where m.mappings->0->>'mapping_version' = '901' and m.mappings->0->>'provider_id' = t.pid::text);
select 'pass 3 (no replay)', security.admit_reprepare_stale_mapping_v1() - 'groups';
select 'pass 3 jobs created (expect still 1)', count(*) from pipeline.reader_job_manifests m, t where m.mappings->0->>'provider_id' = t.pid::text and m.job_id <> (select job from j0);
