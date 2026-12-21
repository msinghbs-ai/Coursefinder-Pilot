-- CF-247 s2122 bind a course to the verified stored copy of its own bound address (COORD (S2-COORD) release 107 P0-b), rolled back. The shape is
-- taken from the live store, none named: a course bound to a copy whose newest signed reading is not the international view, with another stored
-- copy of the same address (the course's own or its university's) whose newest signed reading on the same bytes is the international view and
-- prints the course's own CRICOS code, at a university with a switched-on module that declares its page view; that copy's reader job read a
-- dated intake on or after today that the course does not hold.
--   (1) refused, each with its reason and a log line: a copy of another address (other_address); the same copy when its reading prints only
--       another course's code (other_code); the course's link locked (locked); a pending Layer 4 link item (layer4_pending);
--   (2) bound: the course moves to its international copy; the address is unchanged; the event keeps the copy it replaced;
--   (3) admitted: reader_job_admit_intakes_governed_v1 on that copy's job writes the printed date from it (an active intake row whose evidence is
--       the copy), through the governed writer and its fence;
--   (4) reversible: the revert restores the replaced copy; a second revert is refused.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c uuid; p uuid; url text; e0 uuid; e1 uuid; jb uuid; d date; other_ev uuid; r jsonb; ev bigint; n int;
begin
  select z.course_id, z.provider_id, z.url, z.e0, z.e1, z.job_id, z.d into c, p, url, e0, e1, jb, d from (
    select g.course_id, g.provider_id, g.url, g.evidence_id e0, e.id e1, ri.job_id,
           (select min((i ->> 'date')::date) from jsonb_array_elements(ri.output -> 'intakes') i
             where pg_input_is_valid(i ->> 'date', 'date') and (i ->> 'date')::date >= current_date
               and not exists (select 1 from catalogue.course_intakes x where x.course_id = g.course_id and x.status = 'active' and x.start_date = (i ->> 'date')::date)) d
      from pipeline.coverage_course_pages g
      join catalogue.courses cc on cc.id = g.course_id and cc.lifecycle_status = 'active' and nullif(btrim(cc.course_code), '') is not null
      cross join lateral (select r.output from pipeline.reader_job_results r join pipeline.evidence_artifacts e0 on e0.id = r.evidence_id
                           where r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e0.content_hash
                           order by r.recorded_at desc limit 1) b
      join pipeline.evidence_artifacts e on e.source_url = g.url and e.id <> g.evidence_id and e.storage_path is not null
                                         and (e.entity_id = g.course_id or (e.entity_id is null and e.metadata ->> 'provider_id' = g.provider_id::text))
      cross join lateral (select r.output, r.job_id from pipeline.reader_job_results r
                           where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
                           order by r.recorded_at desc limit 1) a
      join pipeline.reader_job_item_results ri on ri.job_id = a.job_id and ri.evidence_id = e.id and ri.status = 'ok' and ri.output ->> 'intake_status' = 'read'
     where g.status = 'bound' and g.evidence_id is not null
       and b.output -> 'international_view' is distinct from 'true'::jsonb
       and a.output -> 'international_view' = 'true'::jsonb
       and jsonb_typeof(a.output -> 'cricos_codes') = 'array' and (a.output -> 'cricos_codes') ? upper(cc.course_code)
       and security.cricos_code_ok_v1(g.provider_id, upper(cc.course_code))
       and jsonb_typeof(ri.output -> 'intakes') = 'array'
       and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = g.course_id)
       and not exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = g.course_id and i.status = 'pending'
                         and i.field_code in ('official_course_link', 'official_course_url', 'course_link'))
       and not exists (select 1 from pipeline.course_page_blocks k where k.course_id = g.course_id and k.url = g.url)
       and g.provider_id in (select s.provider_id from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
                              where s.module in ('intakes', 'fees', 'english') and nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null
                                and coalesce(v.mapping -> 'page_view' ->> 'type', 'none') not in ('none', 'not_found'))
     limit 40) z
   where z.d is not null and (security.course_page_check_v1(z.course_id, z.url, null, 'cricos_code') ->> 'verdict') = 'pass' limit 1;
  if c is null then raise exception 'test setup: no course bound to a non-international copy with a verified international copy of its address'; end if;

  -- (1) refusals
  select x.id into other_ev from pipeline.evidence_artifacts x
   where x.storage_path is not null and x.source_url is distinct from url and (x.entity_id = c or x.metadata ->> 'provider_id' = p::text) limit 1;
  if other_ev is not null then
    r := security.course_page_bind_copy_v1(c, other_ev, 's2122 rolled-back test', 's2122-test');
    if r ->> 'refused' is distinct from 'other_address' then raise exception '(1) a copy of another address was not refused: %', r; end if;
  end if;
  begin
    update pipeline.reader_job_results set output = jsonb_set(jsonb_set(output, '{cricos_codes}', '["000000Z"]'::jsonb), '{cricos}', '"000000Z"'::jsonb)
     where evidence_id = e1 and route = 'fields_v1' and status = 'ok';
    r := security.course_page_bind_copy_v1(c, e1, 's2122 rolled-back test', 's2122-test');
    if r ->> 'refused' not in ('other_code', 'identity_unproven') then raise exception '(1) a copy printing only another code was not refused: %', r; end if;
    raise exception 's2122-undo';
  exception when raise_exception then if sqlerrm <> 's2122-undo' then raise; end if;
  end;
  begin
    insert into pipeline.manual_locks (entity, entity_id, field, mode, set_at) values ('course', c, 'course_url', 'value', now());
    r := security.course_page_bind_copy_v1(c, e1, 's2122 rolled-back test', 's2122-test');
    if r ->> 'refused' is distinct from 'locked' then raise exception '(1) a locked link was not refused: %', r; end if;
    raise exception 's2122-undo';
  exception when raise_exception then if sqlerrm <> 's2122-undo' then raise; end if;
  end;
  begin
    insert into pipeline.layer4_review_items (entity_type, entity_id, field_code, status, created_at)
    values ('course', c, 'official_course_link', 'pending', now());
    r := security.course_page_bind_copy_v1(c, e1, 's2122 rolled-back test', 's2122-test');
    if r ->> 'refused' is distinct from 'layer4_pending' then raise exception '(1) a pending Layer 4 link item was not respected: %', r; end if;
    raise exception 's2122-undo';
  exception when raise_exception then if sqlerrm <> 's2122-undo' then raise; end if;
  end;
  if (select count(*) from pipeline.admin_control_events a where a.action = 'bind_copy_refused' and a.detail ->> 'course_id' = c::text and a.detail ->> 'lane' = 's2122-test') < 1 then
    raise exception '(1) a refusal was not logged'; end if;

  -- (2) bound to the international copy; the address unchanged
  r := security.course_page_bind_copy_v1(c, e1, 's2122 rolled-back test', 's2122-test');
  if r -> 'bound' is distinct from 'true'::jsonb then raise exception '(2) the verified international copy was not bound: %', r; end if;
  ev := (r ->> 'event')::bigint;
  if (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c) is distinct from e1
     or (select g.url from pipeline.coverage_course_pages g where g.course_id = c) is distinct from url then
    raise exception '(2) the binding is not the copy on the same address'; end if;
  if (select a.detail #>> '{old,evidence_id}' from pipeline.admin_control_events a where a.id = ev) is distinct from e0::text then
    raise exception '(2) the event does not keep the replaced copy'; end if;

  -- (3) the governed intakes writer admits the printed date from the copy
  r := security.reader_job_admit_intakes_governed_v1(jb, 's2122 rolled-back test');
  select count(*) into n from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.start_date = d and x.evidence_id = e1;
  if n < 1 then raise exception '(3) the governed writer did not admit % from the bound copy: %', d, left(r::text, 900); end if;

  -- (4) reversible
  r := security.course_page_bind_copy_revert_v1(ev, 's2122 rolled-back test');
  if r -> 'reverted' is distinct from 'true'::jsonb or (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c) is distinct from e0 then
    raise exception '(4) the binding was not reverted: %', r; end if;
  r := security.course_page_bind_copy_revert_v1(ev, 's2122 rolled-back test');
  if r -> 'reverted' is distinct from 'false'::jsonb then raise exception '(4) a second revert was not refused: %', r; end if;

  raise exception 'CF-DBTEST-PASSED s2122 (course %, copy % replaced %, date % admitted from job %)', c, e1, e0, d, jb;
end $t$;
