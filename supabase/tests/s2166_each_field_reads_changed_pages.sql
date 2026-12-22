-- CF-247 s2166 In a cycle that reads fees and intakes at different mapping versions, a rebound page is read by each field's job, and Admit now
-- shows per field how many changed pages its jobs read (COORD-S1 release 146, 23 Dec 2026 03:50), rolled back. The shape comes from the live
-- store, none named: of the universities whose cycle runs both fields, the one with the fewest active courses that has an active course with a
-- bound stored page and a fees and an intakes completeness key.
--   (1) a new intakes version is switched on (fees and intakes now at different versions), the course is rebound to a new stored copy of its
--       page and both keys are marked; the cycle start routes both keys READY;
--   (2) the cycle's fees job and its intakes job each hold the new copy, each manifest naming that field's switched-on version for the
--       university, and the intakes job's dispatch carries the switched-on intakes mapping;
--   (3) the cycle report records the copy under pages_by_field for both fields;
--   (4) the s1881 guard is kept: the same page submitted again with the same intakes settings is already queued, and no new job reads it;
--   (5) an Admit now unit of that course and both fields, answered from this cycle: changed_pages 1 for each field, changed_pages_read 0 before
--       any read; once the intakes job has read the page ok, intakes changed_pages_read 1 and fees still 0.
-- The control (this test without the s2166 migration) fails at (2): the intakes job does not hold the page. A missing prerequisite fails the
-- test (s2166-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c uuid; p uuid; ev uuid; ev2 uuid := gen_random_uuid(); au uuid; v jsonb; v2 jsonb; jobs uuid[]; dom jsonb; fv int; iv int; plan jsonb;
        jf uuid; ji uuid; imap jsonb; un uuid := gen_random_uuid(); rq uuid := gen_random_uuid(); rn uuid := gen_random_uuid(); cnt jsonb; z record;
begin
  select x.id into au from ref.countries x where x.iso_alpha2 = 'AU';
  for z in
    select cc.id course_id, cc.provider_id, g.evidence_id,
           (select count(*) from catalogue.courses o where o.provider_id = cc.provider_id and o.lifecycle_status = 'active') n
      from catalogue.courses cc
      join lateral (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = cc.id and g.status = 'bound' and g.evidence_id is not null
                     order by g.bound_at desc nulls last limit 1) g on true
      join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.storage_path is not null and e.entity_id = cc.id
     where cc.lifecycle_status = 'active'
       and exists (select 1 from pipeline.mapping_module_state s where s.provider_id = cc.provider_id and s.module = 'intakes' and s.active_version is not null)
       and exists (select 1 from pipeline.entity_completeness k where k.entity_type = 'course' and k.entity_id = cc.id and k.domain = 'fees' and k.country_id = au)
       and exists (select 1 from pipeline.entity_completeness k where k.entity_type = 'course' and k.entity_id = cc.id and k.domain = 'intakes' and k.country_id = au)
       and not exists (select 1 from pipeline.mdg_cycles y where cc.provider_id = any (y.provider_ids) and y.state = 'reading')
     order by n, cc.id limit 40
  loop
    plan := security.mdg_cycle_module_plan_v1(z.provider_id, null);
    if jsonb_typeof(plan -> 'fees') = 'number' and jsonb_typeof(plan -> 'intakes') = 'number' then
      c := z.course_id; p := z.provider_id; ev := z.evidence_id; exit;
    end if;
  end loop;
  if c is null then raise exception 's2166-setup: no university whose cycle runs fees and intakes with a bound course page and both keys'; end if;

  -- (1) a new intakes version is switched on
  insert into pipeline.uni_adapter_mapping_versions select * from jsonb_populate_record(null::pipeline.uni_adapter_mapping_versions,
    (select to_jsonb(mv) || jsonb_build_object('version', (select max(w.version) + 1 from pipeline.uni_adapter_mapping_versions w where w.provider_id = p), 'state', 'qualified',
                                                'mapping', mv.mapping || jsonb_build_object('s2166_marker', 'switched-on intakes version'))
       from pipeline.uni_adapter_mapping_versions mv join pipeline.mapping_module_state ms on ms.provider_id = mv.provider_id and ms.module = 'intakes' and ms.active_version = mv.version
      where mv.provider_id = p));
  update pipeline.mapping_module_state s set active_version = (select max(w.version) from pipeline.uni_adapter_mapping_versions w where w.provider_id = p),
         updated_at = clock_timestamp()
   where s.provider_id = p and s.module = 'intakes';
  plan := security.mdg_cycle_module_plan_v1(p, null);
  fv := (plan ->> 'fees')::int; iv := (plan ->> 'intakes')::int;
  if fv is null or iv is null or fv = iv then raise exception 's2166-setup: fees and intakes are not at different versions: %', plan; end if;
  select v2m.mapping into imap from pipeline.uni_adapter_mapping_versions v2m where v2m.provider_id = p and v2m.version = iv;
  -- the course is rebound to a new stored copy of its page (no read of these bytes exists)
  insert into pipeline.evidence_artifacts select * from jsonb_populate_record(null::pipeline.evidence_artifacts,
    (select to_jsonb(e) || jsonb_build_object('id', ev2, 'content_hash', encode(sha256(convert_to('s2166:' || ev::text || clock_timestamp()::text, 'UTF8')), 'hex'))
       from pipeline.evidence_artifacts e where e.id = ev));
  update pipeline.coverage_course_pages set evidence_id = ev2, bound_at = clock_timestamp() where course_id = c and status = 'bound' and evidence_id = ev;
  perform security.mdg_completeness_mark_v1(k.entity_type, k.entity_id, k.domain, k.scope_payload, k.country_id, k.target_mask, k.target_mask, 's2166 rolled-back test: rebind')
     from pipeline.entity_completeness k where k.entity_type = 'course' and k.entity_id = c and k.domain in ('fees', 'intakes') and k.country_id = au;
  v := security.mdg_cycle_start_v1(array[p], 's2166 rolled-back test');
  if (select count(distinct o.domain) from pipeline.source_check_outcomes o where o.entity_type = 'course' and o.entity_id = c and o.evidence_id = ev2 and o.routed = 'READY'
         and o.domain in ('fees', 'intakes')) <> 2 then
    raise exception '(1) the rebound page did not route READY for both fields: %', v -> 'sources'; end if;

  -- (2) each field's job holds the page, under that field's switched-on version
  jobs := array(select (x #>> '{}')::uuid from jsonb_array_elements(v -> 'jobs') x);
  dom := v -> 'job_domains';
  select m.job_id into jf from pipeline.reader_job_manifests m cross join lateral jsonb_array_elements(m.items) x
   where m.job_id = any (jobs) and x ->> 'evidence_id' = ev2::text and dom ->> (m.job_id::text) = 'fees'
     and exists (select 1 from jsonb_array_elements(m.mappings) a where a ->> 'provider_id' = p::text and a ->> 'mapping_version' = fv::text);
  select m.job_id into ji from pipeline.reader_job_manifests m cross join lateral jsonb_array_elements(m.items) x
   where m.job_id = any (jobs) and x ->> 'evidence_id' = ev2::text and dom ->> (m.job_id::text) = 'intakes'
     and exists (select 1 from jsonb_array_elements(m.mappings) a where a ->> 'provider_id' = p::text and a ->> 'mapping_version' = iv::text);
  if jf is null then raise exception '(2) no fees job of the cycle holds the rebound page at fees version %: %', fv, left(v::text, 900); end if;
  if ji is null then raise exception '(2) no intakes job of the cycle holds the rebound page at intakes version % (read only in fees): %', iv, left(v::text, 900); end if;
  if not exists (select 1 from pipeline.reader_dispatch_queue q where q.job_id = ji and q.body -> 'settings' -> 'mappings' -> (p::text) = imap
                    and q.body -> 'evidence_ids' ? ev2::text) then
    raise exception '(2) the intakes job''s dispatch does not carry the switched-on intakes mapping and the page'; end if;

  -- (3) the cycle report records the page for both fields
  if not exists (select 1 from pipeline.mdg_cycles y where y.id = (v ->> 'cycle')::uuid
                    and y.report -> 'pages_by_field' -> 'fees' ? ev2::text and y.report -> 'pages_by_field' -> 'intakes' ? ev2::text) then
    raise exception '(3) pages_by_field does not hold the page for both fields: %', (select y.report -> 'pages_by_field' from pipeline.mdg_cycles y where y.id = (v ->> 'cycle')::uuid);
  end if;

  -- (4) the s1881 guard is kept for identical settings
  perform set_config('ondemand.skip_filled', 'off', true);
  v2 := public.svc_ondemand_submit_v1(null, 'fields_v1', array[ev2], null, jsonb_build_object('by_provider', jsonb_build_object(p::text, imap)), null,
                                      's2166 rolled-back test (same settings again)', null, array[p]);
  if coalesce((v2 ->> 'already_queued')::int, 0) <> 1 or coalesce((v2 ->> 'read')::int, 0) <> 0
     or exists (select 1 from pipeline.reader_dispatch_queue q where q.job_id::text in (select jsonb_array_elements_text(coalesce(v2 -> 'jobs', '[]'::jsonb))) and q.body -> 'evidence_ids' ? ev2::text) then
    raise exception '(4) a repeat submission with the same settings was read again: %', v2; end if;

  -- (5) Admit now counts per field from this cycle
  insert into pipeline.university_runs select * from jsonb_populate_record(null::pipeline.university_runs,
    (select to_jsonb(r) || jsonb_build_object('id', rn, 'provider_id', p, 'stage_state', coalesce(r.stage_state, '{}'::jsonb) || jsonb_build_object('cycle', v ->> 'cycle'))
       from pipeline.university_runs r order by r.started_at desc limit 1));
  insert into pipeline.ondemand_requests select * from jsonb_populate_record(null::pipeline.ondemand_requests,
    (select to_jsonb(q) || jsonb_build_object('id', rq, 'provider_ids', jsonb_build_array(p), 'state', 'closed', 'run_ids', jsonb_build_array(rn),
                                               'joined_run_ids', '[]'::jsonb, 'refused', '[]'::jsonb, 'closed_at', now(), 'window_id', null)
       from pipeline.ondemand_requests q where q.state = 'closed' order by q.requested_at desc limit 1));
  insert into pipeline.admit_now_units (id, provider_id, fields, course_ids, lane, state, detail)
  values (un, p, array['fees', 'intakes'], array[c], 's1-build-test', 'running', jsonb_build_object('read_request', rq));
  cnt := security.admit_now_read_v1(un) -> 'counts';
  if (cnt #>> '{fees,changed_pages}')::int is distinct from 1 or (cnt #>> '{intakes,changed_pages}')::int is distinct from 1
     or (cnt #>> '{fees,changed_pages_read}')::int is distinct from 0 or (cnt #>> '{intakes,changed_pages_read}')::int is distinct from 0 then
    raise exception '(5) before any read the unit does not show 1 changed page and 0 read for each field: %', cnt; end if;
  -- the reader opens the intakes job and reads the page ok
  if not exists (select 1 from pipeline.reader_jobs j where j.id = ji) then
    insert into pipeline.reader_jobs select * from jsonb_populate_record(null::pipeline.reader_jobs,
      (select to_jsonb(j) || jsonb_build_object('id', ji, 'state', 'running', 'created_at', now(), 'finished_at', null)
         from pipeline.reader_jobs j where j.route = 'fields_v1' order by j.created_at desc limit 1));
  end if;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status)
  values (ji, ev2, 'fields_v1', 'fields-v1', 'new', 'ok');
  cnt := security.admit_now_read_v1(un) -> 'counts';
  if (cnt #>> '{intakes,changed_pages_read}')::int is distinct from 1 or (cnt #>> '{fees,changed_pages_read}')::int is distinct from 0 then
    raise exception '(5) after the intakes job read the page the unit does not show intakes 1 read and fees 0: %', cnt; end if;

  raise exception 'CF-DBTEST-PASSED s2166: page read in fees job % (v%) and intakes job % (v%); repeat held; unit counts %', jf, fv, ji, iv,
    jsonb_build_object('fees', cnt -> 'fees' -> 'changed_pages', 'fees_read', cnt -> 'fees' -> 'changed_pages_read',
                       'intakes', cnt -> 'intakes' -> 'changed_pages', 'intakes_read', cnt -> 'intakes' -> 'changed_pages_read');
end $t$;
