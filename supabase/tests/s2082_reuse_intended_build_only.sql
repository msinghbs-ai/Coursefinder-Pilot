-- CF-247 s2082 stored-result reuse only from the intended build, rolled back. A newer worked fields_v1 job on a build other than the intended one is
-- planted (as the held build was at 13:06 on 20 Dec), then evidence that already has ok results on other builds is submitted:
--   (1) no item of this submission is reused from a result whose build is not the intended one, and every reuse job it makes carries the intended build;
--   (2) with the intended build cleared (setting emptied inside the test), nothing is reused: every item goes to a container job.
-- Planted rows and submissions are rolled back; nothing is dispatched. Ends with CF-DBTEST-PASSED.
do $t$
declare v_intended text := security.reader_build_intended_v1()->>'build'; v_other text; v_pid uuid; v_ev uuid[]; v jsonb; n int;
begin
  if v_intended is null then raise exception 'fixture: no confirmed intended build'; end if;
  -- evidence of one university with ok fields_v1 results on a build other than the intended one, in the last week
  select r.reader_build, pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) into v_other, v_pid
    from pipeline.reader_job_results r join pipeline.evidence_artifacts e on e.id = r.evidence_id
   where r.route = 'fields_v1' and r.status = 'ok' and r.reader_build is not null and r.reader_build <> v_intended and r.recorded_at > now() - interval '7 days'
   order by r.recorded_at desc limit 1;
  if v_pid is null then raise exception 'fixture: no recent result on another build'; end if;
  select array_agg(x.evidence_id) into v_ev from (
    select distinct r.evidence_id from pipeline.reader_job_results r join pipeline.evidence_artifacts e on e.id = r.evidence_id
     where r.route = 'fields_v1' and r.status = 'ok' and r.reader_build = v_other and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = v_pid
       and r.recorded_at > now() - interval '7 days' limit 5) x;
  -- the newer worked job on the other build
  insert into pipeline.reader_jobs (route, reader_version, slot, items_total, items_done, items_reused, state, requested_by, reason, reader_build, created_at)
  values ('fields_v1', 'fields-v1', 'reader-01', 1, 1, 0, 'done', 'fixture', 's2082', v_other, now());
  -- (1)
  v := public.svc_ondemand_submit_v1(v_pid, 'fields_v1', v_ev, null, null, null, 's2082 fixture', 'fields-v1', null);
  select count(*) into n from pipeline.reader_item_inputs ii join pipeline.reader_job_results r on r.job_id = ii.reused_from_job and r.evidence_id = ii.evidence_id
   where ii.job_id in (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(v->'jobs', '[]'::jsonb) || coalesce(v->'reuse_jobs', '[]'::jsonb)) x)
     and r.reader_build is distinct from v_intended;
  if n > 0 then raise exception '(1) % item(s) reused from a result of another build (%)', n, v_other; end if;
  if exists (select 1 from pipeline.reader_jobs j where j.id in (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(v->'reuse_jobs', '[]'::jsonb)) x)
               and j.reader_build is distinct from v_intended) then raise exception '(1) a reuse job carries another build'; end if;
  -- (2) no confirmed intended build: nothing reused
  update pipeline.platform_toolset_settings set value = to_jsonb(''::text) where toolset_key = 'pipeline' and key = 'cycle.intended_reader_build';
  if security.reader_build_intended_v1()->>'build' is not null then raise exception 'fixture: the intended build did not clear'; end if;
  v := public.svc_ondemand_submit_v1(v_pid, 'fields_v1', v_ev, null, null, null, 's2082 fixture 2', 'fields-v1', null);
  if coalesce((v->>'reused')::int, 0) <> 0 or jsonb_array_length(coalesce(v->'reuse_jobs', '[]'::jsonb)) <> 0 then raise exception '(2) items reused with no intended build: %', left(v::text, 300); end if;
  raise exception 'CF-DBTEST-PASSED s2082: reuse only from the intended build (% items submitted; other build %)', cardinality(v_ev), v_other;
end $t$;
