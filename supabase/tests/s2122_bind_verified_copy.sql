-- CF-247 s2122 bind a course to the verified stored copy of its own bound address (COORD (S2-COORD) release 107 P0-b; S3-Build QA HOLDs 21 Dec
-- 15:31), rolled back. The shape is taken from the live store, none named: a course bound to a copy whose newest signed reading is not the
-- international view, with another open stored copy of the same address whose newest signed (fenced) fields_v1 reading of the same bytes, on the
-- intended reader build, by a job that read the university's switched-on declared-view module version with its current digest, is the
-- international view and prints the course's own CRICOS code; that job read a dated intake on or after today that the course does not hold.
--   (1) refused, each with bound false, its reason, a matching refusal event and the binding unchanged: another address; the copy printing only
--       another code; the copy with no owner metadata, and with another university's; the copy closed (valid_to passed); the view the read applied
--       no longer the declared one (the switched-on version's digest changed); a link lock; a pending Layer 4 link item;
--   (2) bound, as the university's copy (an explicit university entity): the address unchanged, the event keeps the copy it replaced;
--   (3) admitted: reader_job_admit_intakes_governed_v1 on that copy's job writes the printed date from it;
--   (4) the revert: refused (binding unchanged) when a lock, a block or a pending Layer 4 link item appeared since; after revert of event 1 and a
--       second bind (event 2), event 1 is refused and event 2 kept; event 2 reverts once, a second revert is refused.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c uuid; p uuid; url text; e0 uuid; e1 uuid; jb uuid; d date; other_ev uuid; other_p uuid; r jsonb; ev1 bigint; ev2 bigint; n int;
        why text; bld text := security.reader_build_intended_v1() ->> 'build';
begin
  select z.course_id, z.provider_id, z.url, z.e0, z.e1, z.job_id, z.d into c, p, url, e0, e1, jb, d from (
    select g.course_id, g.provider_id, g.url, g.evidence_id e0, e.id e1, a.job_id,
           (select min((i ->> 'date')::date) from jsonb_array_elements(ri.output -> 'intakes') i
             where pg_input_is_valid(i ->> 'date', 'date') and (i ->> 'date')::date >= current_date
               and not exists (select 1 from catalogue.course_intakes x where x.course_id = g.course_id and x.status = 'active' and x.start_date = (i ->> 'date')::date)) d
      from (select s.provider_id, s.active_version v, encode(sha256(convert_to(m.mapping::text, 'UTF8')), 'hex') sha
              from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions m on m.provider_id = s.provider_id and m.version = s.active_version
             where s.module = 'intakes' and nullif(btrim(m.mapping -> 'page_view' ->> 'marker'), '') is not null
               and coalesce(m.mapping -> 'page_view' ->> 'type', 'none') not in ('none', 'not_found')) av
      join pipeline.coverage_course_pages g on g.provider_id = av.provider_id and g.status = 'bound' and g.evidence_id is not null
      join catalogue.courses cc on cc.id = g.course_id and cc.lifecycle_status = 'active' and nullif(btrim(cc.course_code), '') is not null
      cross join lateral (select r.output from pipeline.reader_job_results r join pipeline.evidence_artifacts e0 on e0.id = r.evidence_id
                           where r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e0.content_hash
                           order by r.recorded_at desc limit 1) b
      join pipeline.evidence_artifacts e on e.source_url = g.url and e.id <> g.evidence_id and e.storage_path is not null and (e.valid_to is null or e.valid_to > now())
                                         and (e.entity_id = g.course_id or e.entity_id = g.provider_id or (e.entity_id is null and e.metadata ->> 'provider_id' = g.provider_id::text))
      cross join lateral (select r.output, r.job_id from pipeline.reader_job_results r join pipeline.reader_job_manifests m on m.job_id = r.job_id
                           where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash and r.reader_build = bld
                             and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route
                                           and i.result_reader_version = r.reader_version and i.fenced)
                             and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) x
                                          where x ->> 'provider_id' = g.provider_id::text and x ->> 'mapping_version' = av.v::text and x ->> 'mapping_sha256' = av.sha)
                           order by r.recorded_at desc limit 1) a
      join pipeline.reader_job_item_results ri on ri.job_id = a.job_id and ri.evidence_id = e.id and ri.status = 'ok' and ri.output ->> 'intake_status' = 'read'
     where b.output -> 'international_view' is distinct from 'true'::jsonb
       and a.output -> 'international_view' = 'true'::jsonb
       and jsonb_typeof(a.output -> 'cricos_codes') = 'array' and (a.output -> 'cricos_codes') ? upper(cc.course_code)
       and security.cricos_code_ok_v1(g.provider_id, upper(cc.course_code))
       and jsonb_typeof(ri.output -> 'intakes') = 'array'
       and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = g.course_id)
       and not exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = g.course_id and i.status = 'pending'
                         and i.field_code in ('official_course_link', 'official_course_url', 'course_link'))
       and not exists (select 1 from pipeline.course_page_blocks k where k.course_id = g.course_id and k.url = g.url)
     limit 40) z
   where z.d is not null and (security.course_page_check_v1(z.course_id, z.url, null, 'cricos_code') ->> 'verdict') = 'pass' limit 1;
  if c is null then raise exception 'test setup: no course bound to a non-international copy with a verified international copy of its address'; end if;
  select x.id into other_p from catalogue.providers x where x.id <> p limit 1;

  -- (1) refusals: bound false, a permitted reason, a matching refusal event, the binding unchanged (a success-shaped answer fails the fixture)
  for why in select unnest(array['other_address', 'other_code', 'no_owner', 'other_university', 'closed_copy', 'view_changed', 'locked', 'layer4_pending']) loop
    begin
      other_ev := e1;
      if why = 'other_address' then
        select x.id into other_ev from pipeline.evidence_artifacts x
         where x.storage_path is not null and x.source_url is distinct from url and (x.entity_id = c or x.entity_id = p or x.metadata ->> 'provider_id' = p::text) limit 1;
        if other_ev is null then raise exception 's2122-undo'; end if;
      elsif why = 'other_code' then
        update pipeline.reader_job_results set output = jsonb_set(jsonb_set(output, '{cricos_codes}', '["000000Z"]'::jsonb), '{cricos}', '"000000Z"'::jsonb)
         where evidence_id = e1 and route = 'fields_v1' and status = 'ok';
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
      else
        insert into pipeline.layer4_review_items (entity_type, entity_id, field_code, status, created_at) values ('course', c, 'official_course_link', 'pending', now());
      end if;
      r := security.course_page_bind_copy_v1(c, other_ev, 's2122 rolled-back test', 's2122-test');
      if r -> 'bound' is distinct from 'false'::jsonb or r ->> 'refused' is null
         or r ->> 'refused' is distinct from case why when 'other_code' then r ->> 'refused' when 'no_owner' then 'other_owner' when 'other_university' then 'other_owner'
                                                      when 'view_changed' then 'no_read_under_declared_view' else why end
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
  for why in select unnest(array['locked', 'blocked', 'layer4_pending']) loop
    begin
      if why = 'locked' then insert into pipeline.manual_locks (entity, entity_id, field, mode, set_at) values ('course', c, 'official_url', 'value', now());
      elsif why = 'blocked' then insert into pipeline.course_page_blocks (course_id, url, reason, created_at) values (c, url, 's2122 test', now());
      else insert into pipeline.layer4_review_items (entity_type, entity_id, field_code, status, created_at) values ('course', c, 'official_course_url', 'pending', now()); end if;
      r := security.course_page_bind_copy_revert_v1(ev1, 's2122 rolled-back test');
      if r -> 'reverted' is distinct from 'false'::jsonb or r ->> 'refused' is distinct from why then raise exception '(4) a revert past a new % was not refused: %', why, r; end if;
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
