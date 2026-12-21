-- CF-247 s2122 bind a course to the verified stored copy of its own bound address (COORD (S2-COORD) release 107 P0-b; S3-Build QA HOLDs 21 Dec
-- 15:31), rolled back. The shape is taken from the live store, none named: a course bound to a copy whose newest signed reading is not the
-- international view, with another open stored copy of the same address whose newest signed (fenced) fields_v1 reading of the same bytes, on the
-- intended reader build, by a job that read the university's switched-on declared-view module version with its current digest, is the
-- international view and prints the course's own CRICOS code; that job read a dated intake on or after today that the course does not hold.
--   (1) refused, each with bound false, its reason, a matching refusal event and the binding unchanged: another address; the copy printing only
--       another code (the course given the next code of the same form; an output edit is not used); the copy with no owner metadata, and with another university's; the copy closed (valid_to passed); the view the read applied
--       no longer the declared one (the switched-on version's digest changed); a link lock; a pending Layer 4 link item;
--   (2) bound, as the university's copy (an explicit university entity): the address unchanged, the event keeps the copy it replaced;
--   (3) admitted: reader_job_admit_intakes_governed_v1 on that copy's job writes the printed date from it;
--   (4) the revert: refused (binding unchanged) when a lock, a block or a pending Layer 4 link item appeared since; after revert of event 1 and a
--       second bind (event 2), event 1 is refused and event 2 kept; event 2 reverts once, a second revert is refused.
-- A missing prerequisite fails the test (s2122-setup; QA HOLD #2460 17:23, s2124). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c uuid; p uuid; url text; e0 uuid; e1 uuid; jb uuid; d date; other_ev uuid; other_p uuid; r jsonb; ev1 bigint; ev2 bigint; n int;
        cand record; why text; expect text; bld text := security.reader_build_intended_v1() ->> 'build';
begin
  -- the search starts from recent signed international readings on the intended build (a bounded, fixed sample) and checks each in turn
  for cand in
    select r.evidence_id e1, r.job_id, e.source_url, e.entity_id, e.metadata, r.output
      from pipeline.reader_job_results r join pipeline.evidence_artifacts e on e.id = r.evidence_id
     where r.route = 'fields_v1' and r.status = 'ok' and r.reader_build = bld and r.output -> 'international_view' = 'true'::jsonb
       and r.recorded_at > now() - interval '30 days' and r.evidence_sha256 = e.content_hash and e.storage_path is not null
       and (e.valid_to is null or e.valid_to > now()) and jsonb_typeof(r.output -> 'cricos_codes') = 'array'
     order by r.recorded_at desc limit 600  -- fixed: test sample size
  loop
    select g.course_id, g.provider_id, g.evidence_id into c, p, e0 from pipeline.coverage_course_pages g
      join catalogue.courses cc on cc.id = g.course_id and cc.lifecycle_status = 'active'
     where g.url = cand.source_url and g.status = 'bound' and g.evidence_id is not null and g.evidence_id <> cand.e1
       and (cand.output -> 'cricos_codes') ? upper(cc.course_code)
       -- QA HOLD #2460 17:23: only a course every refusal case can be set up for (a code the other_code case shifts, a copy of another address);
       -- a missing prerequisite now fails the test (s2122-setup) instead of passing the case by
       and cc.course_code ~ '^[0-9]{6}[A-Za-z]$'
       and exists (select 1 from pipeline.evidence_artifacts x where x.storage_path is not null and x.source_url is distinct from cand.source_url
                     and (x.entity_id = g.course_id or x.entity_id = g.provider_id or x.metadata ->> 'provider_id' = g.provider_id::text))
       and (cand.entity_id = g.course_id or cand.entity_id = g.provider_id or (cand.entity_id is null and cand.metadata ->> 'provider_id' = g.provider_id::text))
     limit 1;
    continue when c is null;
    if (select r.output -> 'international_view' from pipeline.reader_job_results r join pipeline.evidence_artifacts x on x.id = r.evidence_id
         where r.evidence_id = e0 and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = x.content_hash order by r.recorded_at desc limit 1) = 'true'::jsonb
       or not security.cricos_code_ok_v1(p, (select upper(course_code) from catalogue.courses where id = c))
       or exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c)
       or exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = c and i.status = 'pending'
                    and i.field_code in ('official_course_link', 'official_course_url', 'course_link'))
       or exists (select 1 from pipeline.course_page_blocks k where k.course_id = c and k.url = cand.source_url)
       -- the university has an intakes module switched on (its declared view is set below, s2124), and the reading's job has a manifest
       or not exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p and s.module = 'intakes' and s.active_version is not null)
       or not exists (select 1 from pipeline.reader_job_manifests jm where jm.job_id = cand.job_id)
       -- the reading is the newest signed (fenced) reading of the bytes, so it is the one the gate judges
       or (select r.job_id from pipeline.reader_job_results r join pipeline.evidence_artifacts x on x.id = r.evidence_id
            where r.evidence_id = cand.e1 and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = x.content_hash
              and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route
                            and i.result_reader_version = r.reader_version and i.fenced and i.job_id = r.job_id)
            order by r.recorded_at desc limit 1) is distinct from cand.job_id
       or not exists (select 1 from pipeline.reader_job_items i where i.job_id = cand.job_id and i.evidence_id = cand.e1 and i.route = 'fields_v1' and i.fenced)
       or (security.course_page_check_v1(c, cand.source_url, null, 'cricos_code') ->> 'verdict') is distinct from 'pass' then
      c := null; continue;
    end if;
    select min((i ->> 'date')::date) into d from pipeline.reader_job_item_results ri, jsonb_array_elements(case when jsonb_typeof(ri.output -> 'intakes') = 'array' then ri.output -> 'intakes' else '[]'::jsonb end) i
     where ri.job_id = cand.job_id and ri.evidence_id = cand.e1 and ri.status = 'ok' and ri.output ->> 'intake_status' = 'read'
       and pg_input_is_valid(i ->> 'date', 'date') and (i ->> 'date')::date >= current_date
       and not exists (select 1 from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.start_date = (i ->> 'date')::date);
    if d is null then c := null; continue; end if;
    e1 := cand.e1; jb := cand.job_id; url := cand.source_url;
    exit;
  end loop;
  if c is null then raise exception 'test setup: no course bound to a non-international copy with a verified international copy of its address'; end if;
  select x.id into other_p from catalogue.providers x where x.id <> p limit 1;
  -- s2124: the live store no longer holds a switched-on intakes version with a marker-proved view read by a recent job, so the declared view is
  -- set on the switched-on version here (a marker and a type other than none), and the reading's job manifest is signed with that version's
  -- digest, as a job reading it would carry
  update pipeline.uni_adapter_mapping_versions v set mapping = jsonb_set(v.mapping, '{page_view}', '{"type":"click","marker":"s2122 international view"}'::jsonb)
    from pipeline.mapping_module_state s where s.provider_id = p and s.module = 'intakes' and v.provider_id = p and v.version = s.active_version;
  if not found then raise exception 's2122-setup: the switched-on intakes version could not be given a declared view'; end if;
  update pipeline.reader_job_manifests m
     set mappings = coalesce((select jsonb_agg(a) from jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) a
                               where a ->> 'provider_id' is distinct from p::text), '[]'::jsonb)
                    || (select jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', v.version, 'mapping_state', 'active',
                                                                    'mapping_sha256', encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex')))
                          from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
                         where s.provider_id = p and s.module = 'intakes')
   where m.job_id = jb;
  if not found then raise exception 's2122-setup: the reading has no job manifest'; end if;

  -- (1) refusals: bound false, a permitted reason, a matching refusal event, the binding unchanged (a success-shaped answer fails the fixture)
  for why in select unnest(array['other_address', 'other_code', 'no_owner', 'other_university', 'closed_copy', 'view_changed', 'locked', 'locked_all', 'newer_read', 'other_job_fence', 'layer4_pending']) loop
    begin
      other_ev := e1;
      if why = 'other_address' then
        select x.id into other_ev from pipeline.evidence_artifacts x
         where x.storage_path is not null and x.source_url is distinct from url and (x.entity_id = c or x.entity_id = p or x.metadata ->> 'provider_id' = p::text) limit 1;
        if other_ev is null then raise exception 's2122-setup: no stored copy of another address for the course'; end if;
      elsif why = 'other_code' then
        -- the copy prints only another course's code: the course is given the next code of the same form, so the printed code is another one
        -- (its identifiers and registrations move with it, so nothing ties the printed code to the course any more)
        update catalogue.course_identifiers i set identifier = lpad(((left(i.identifier, 6)::int + 1) % 1000000)::text, 6, '0') || right(i.identifier, 1)
         where i.course_id = c and i.identifier ~ '^[0-9]{6}[A-Za-z]$';
        update catalogue.course_registrations cr set registration_code = lpad(((left(cr.registration_code, 6)::int + 1) % 1000000)::text, 6, '0') || right(cr.registration_code, 1)
         where cr.course_id = c and cr.registration_code ~ '^[0-9]{6}[A-Za-z]$';
        update catalogue.courses x set course_code = lpad(((left(x.course_code, 6)::int + 1) % 1000000)::text, 6, '0') || right(x.course_code, 1)
         where x.id = c and x.course_code ~ '^[0-9]{6}[A-Za-z]$';
        if not found then raise exception 's2122-setup: the course code is not of the form the other_code case shifts'; end if;
      elsif why = 'no_owner' then
        update pipeline.evidence_artifacts set entity_id = null, metadata = coalesce(metadata, '{}'::jsonb) - 'provider_id' where id = e1;
      elsif why = 'other_university' then
        update pipeline.evidence_artifacts set entity_id = null, metadata = coalesce(metadata, '{}'::jsonb) || jsonb_build_object('provider_id', other_p) where id = e1;
      elsif why = 'closed_copy' then
        update pipeline.evidence_artifacts set valid_to = now() - interval '1 day' where id = e1;
      elsif why = 'view_changed' then
        update pipeline.uni_adapter_mapping_versions v set mapping = jsonb_set(v.mapping, '{page_view,marker}', '"s2122 another marker"'::jsonb)
          from pipeline.mapping_module_state s where s.provider_id = p and s.module = 'intakes' and v.provider_id = p and v.version = s.active_version;
      elsif why = 'locked' then
        insert into pipeline.manual_locks (entity, entity_id, field, mode, set_at) values ('course', c, 'course_url', 'value', now());
      elsif why = 'locked_all' then
        -- the course-wide lock (s2032 refind honours it too)
        insert into pipeline.manual_locks (entity, entity_id, field, mode, set_at) values ('course', c, 'all', 'value', now());
      elsif why = 'other_job_fence' then
        -- QA HOLD 16:50: A (the reading's own job) is the only result of the bytes and its own item is not fenced; B reuses the same evidence,
        -- route and reader version (s1618) in a fenced item. B's fence does not sign A's result
        declare jb2 uuid := gen_random_uuid();
        begin
          update pipeline.reader_job_results x set status = 'failed' where x.evidence_id = e1 and x.route = 'fields_v1' and x.job_id <> jb;
          update pipeline.reader_job_items i set fenced = false where i.job_id = jb and i.evidence_id = e1 and i.route = 'fields_v1';
          insert into pipeline.reader_jobs select * from jsonb_populate_record(null::pipeline.reader_jobs,
            (select to_jsonb(j) || jsonb_build_object('id', jb2, 'created_at', clock_timestamp()) from pipeline.reader_jobs j where j.id = jb));
          insert into pipeline.reader_job_manifests select * from jsonb_populate_record(null::pipeline.reader_job_manifests,
            (select to_jsonb(m) || jsonb_build_object('job_id', jb2, 'created_at', clock_timestamp()) from pipeline.reader_job_manifests m where m.job_id = jb));
          insert into pipeline.reader_job_items select * from jsonb_populate_record(null::pipeline.reader_job_items,
            (select to_jsonb(i) || jsonb_build_object('job_id', jb2, 'fenced', true) from pipeline.reader_job_items i where i.job_id = jb and i.evidence_id = e1 and i.route = 'fields_v1'));
          if not found then raise exception 's2122-setup: the reading has no item to reuse'; end if;
        end;
      elsif why = 'newer_read' then
        -- a newer signed reading of the same bytes (another reader version, s1574) whose job read another configuration and found no
        -- international view: it is the newest, so the older matching reading cannot stand in for it (QA HOLD 16:22)
        declare j2 uuid := gen_random_uuid(); rv text;
        begin
          select x.reader_version || '-s2122-newer' into rv from pipeline.reader_job_results x where x.job_id = jb and x.evidence_id = e1 and x.route = 'fields_v1';
          insert into pipeline.reader_jobs select * from jsonb_populate_record(null::pipeline.reader_jobs,
            (select to_jsonb(j) || jsonb_build_object('id', j2, 'created_at', clock_timestamp()) from pipeline.reader_jobs j where j.id = jb));
          insert into pipeline.reader_job_manifests select * from jsonb_populate_record(null::pipeline.reader_job_manifests,
            (select to_jsonb(m) || jsonb_build_object('job_id', j2, 'created_at', clock_timestamp(),
               'mappings', jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', 0, 'mapping_state', 'draft', 'mapping_sha256', 's2122-other-view')))
               from pipeline.reader_job_manifests m where m.job_id = jb));
          insert into pipeline.reader_job_results select * from jsonb_populate_record(null::pipeline.reader_job_results,
            (select to_jsonb(x) || jsonb_build_object('job_id', j2, 'reader_version', rv, 'recorded_at', clock_timestamp() + interval '1 minute',
                                                      'output', x.output || jsonb_build_object('international_view', false))
               from pipeline.reader_job_results x where x.job_id = jb and x.evidence_id = e1 and x.route = 'fields_v1'));
          insert into pipeline.reader_job_items select * from jsonb_populate_record(null::pipeline.reader_job_items,
            (select to_jsonb(i) || jsonb_build_object('job_id', j2, 'result_reader_version', rv, 'fenced', true, 'recorded_at', clock_timestamp() + interval '1 minute')
               from pipeline.reader_job_items i where i.job_id = jb and i.evidence_id = e1 and i.route = 'fields_v1'));
          if not found then raise exception 's2122-setup: the reading has no item for a newer reading'; end if;
        end;
      else
        insert into pipeline.layer4_review_items (entity_type, entity_id, field_code, status, created_at) values ('course', c, 'official_course_link', 'pending', now());
      end if;
      r := security.course_page_bind_copy_v1(c, other_ev, 's2122 rolled-back test', 's2122-test');
      expect := (case why when 'no_owner' then 'other_owner' when 'other_university' then 'other_owner' when 'view_changed' then 'no_read_under_declared_view'
                          when 'newer_read' then 'no_read_under_declared_view' when 'other_job_fence' then 'no_read_under_declared_view'
                          when 'locked_all' then 'locked' else why end);
      if r -> 'bound' is distinct from 'false'::jsonb or r ->> 'refused' is null
         or (why <> 'other_code' and r ->> 'refused' is distinct from expect)
         or (why = 'other_code' and r ->> 'refused' not in ('other_code', 'identity_unproven')) then
        raise exception '(1) % was not refused as it should be: %', why, r; end if;
      if not exists (select 1 from pipeline.admin_control_events a where a.id = (r ->> 'event')::bigint and a.action = 'bind_copy_refused'
                       and a.detail ->> 'refused' = r ->> 'refused' and a.detail ->> 'course_id' = c::text) then
        raise exception '(1) % has no matching refusal event: %', why, r; end if;
      if (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c) is distinct from e0 then raise exception '(1) % changed the binding', why; end if;
      raise exception 's2122-undo';
    exception when raise_exception then if sqlerrm <> 's2122-undo' then raise; end if;
    end;
  end loop;

  -- (2) bound, as the university's copy
  update pipeline.evidence_artifacts set entity_id = p where id = e1;
  r := security.course_page_bind_copy_v1(c, e1, 's2122 rolled-back test', 's2122-test');
  if r -> 'bound' is distinct from 'true'::jsonb then raise exception '(2) the verified international copy was not bound: %', r; end if;
  ev1 := (r ->> 'event')::bigint;
  if (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c) is distinct from e1
     or (select g.url from pipeline.coverage_course_pages g where g.course_id = c) is distinct from url then
    raise exception '(2) the binding is not the copy on the same address'; end if;
  if (select a.detail #>> '{old,evidence_id}' from pipeline.admin_control_events a where a.id = ev1) is distinct from e0::text then
    raise exception '(2) the event does not keep the replaced copy'; end if;

  -- (3) the governed intakes writer admits the printed date from the copy
  r := security.reader_job_admit_intakes_governed_v1(jb, 's2122 rolled-back test');
  select count(*) into n from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.start_date = d and x.evidence_id = e1;
  if n < 1 then raise exception '(3) the governed writer did not admit % from the bound copy: %', d, left(r::text, 900); end if;

  -- (4) the revert respects protections that appeared after the bind
  for why in select unnest(array['locked', 'locked_all', 'blocked', 'layer4_pending']) loop
    begin
      if why = 'locked' then insert into pipeline.manual_locks (entity, entity_id, field, mode, set_at) values ('course', c, 'official_url', 'value', now());
      elsif why = 'locked_all' then insert into pipeline.manual_locks (entity, entity_id, field, mode, set_at) values ('course', c, 'all', 'value', now());
      elsif why = 'blocked' then insert into pipeline.course_page_blocks (course_id, url, reason, created_at) values (c, url, 's2122 test', now());
      else insert into pipeline.layer4_review_items (entity_type, entity_id, field_code, status, created_at) values ('course', c, 'official_course_url', 'pending', now()); end if;
      r := security.course_page_bind_copy_revert_v1(ev1, 's2122 rolled-back test');
      if r -> 'reverted' is distinct from 'false'::jsonb or r ->> 'refused' is distinct from (case when why = 'locked_all' then 'locked' else why end) then
        raise exception '(4) a revert past a new % was not refused: %', why, r; end if;
      if (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c) is distinct from e1 then raise exception '(4) a refused revert (%) changed the binding', why; end if;
      raise exception 's2122-undo';
    exception when raise_exception then if sqlerrm <> 's2122-undo' then raise; end if;
    end;
  end loop;
  -- event 1 reverted, then the same bind again (event 2): event 1 can no longer undo event 2
  r := security.course_page_bind_copy_revert_v1(ev1, 's2122 rolled-back test');
  if r -> 'reverted' is distinct from 'true'::jsonb or (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c) is distinct from e0 then
    raise exception '(4) event 1 was not reverted: %', r; end if;
  r := security.course_page_bind_copy_v1(c, e1, 's2122 rolled-back test', 's2122-test');
  if r -> 'bound' is distinct from 'true'::jsonb then raise exception '(4) the second bind failed: %', r; end if;
  ev2 := (r ->> 'event')::bigint;
  r := security.course_page_bind_copy_revert_v1(ev1, 's2122 rolled-back test');
  if r -> 'reverted' is distinct from 'false'::jsonb or r ->> 'refused' is null
     or (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c) is distinct from e1 then
    raise exception '(4) event 1 undid event 2: %', r; end if;
  r := security.course_page_bind_copy_revert_v1(ev2, 's2122 rolled-back test');
  if r -> 'reverted' is distinct from 'true'::jsonb or (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c) is distinct from e0 then
    raise exception '(4) event 2 was not reverted: %', r; end if;
  r := security.course_page_bind_copy_revert_v1(ev2, 's2122 rolled-back test');
  if r -> 'reverted' is distinct from 'false'::jsonb or r ->> 'refused' is distinct from 'already_reverted' then raise exception '(4) a second revert of event 2 was not refused: %', r; end if;

  raise exception 'CF-DBTEST-PASSED s2122 (course %, copy % replaced %, date % admitted from job %)', c, e1, e0, d, jb;
end $t$;
