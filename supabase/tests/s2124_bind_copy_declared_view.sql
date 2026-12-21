-- CF-247 s2124 the selected-copy gate accepts the view a switched-on module declares (COORD-S1 release 114 §2, release 113 addendum §3), rolled
-- back. The shape is taken from the live store, none named: a course bound to one stored copy of its address, with another open stored copy of
-- the same address whose newest signed (fenced) fields_v1 read on the intended build prints the course's own CRICOS code and reports the
-- international view; the university has an intakes module switched on. Each case sets the switched-on version's page_view (in place, with the
-- read's job manifest re-signed to that version's digest, as a job reading it would carry), then calls security.course_page_bind_copy_v1:
--   bound:   none with a fees module on (both panels: UQ, UNSW); none with a marker (ANU); intakes none with no fees or English module and the read
--            not reporting the international view (audience-neutral start dates: Western Sydney); a declared query and the copy at the bound
--            address plus that query (Curtin), the binding's address unchanged; a declared query and the copy at the bound address itself; a read
--            whose job sent an earlier version with the same intakes block and page view (Western Sydney v37 → v39).
--   refused: none with fees on and the read reporting false, absent, null or the string "true" (not_international_view); a query copy of another
--            query (other_address); page_view not_found (no_declared_view); an earlier version with the same block but another page view
--            (no_read_under_declared_view); the copy printing only another course's code (other_code or identity_unproven).
-- Every answer is checked with its logged event and the binding (unchanged on a refusal). A missing prerequisite fails the test (s2124-setup).
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c uuid; p uuid; url text; e0 uuid; e1 uuid; jb uuid; vact int; vnew int; base jsonb; r jsonb; n int; cand record; k text;
        pv jsonb; iv jsonb; fees_on boolean; addr text; expect text; read_ver int; sep text; bld text := security.reader_build_intended_v1() ->> 'build';
begin
  -- the newest signed (fenced) reads on the intended build that report the international view (a bounded, fixed sample), checked in turn
  for cand in
    select * from (
      select distinct on (r.evidence_id) r.evidence_id e1, r.job_id, r.output, r.recorded_at, e.source_url, e.entity_id, e.metadata
        from pipeline.reader_job_results r join pipeline.evidence_artifacts e on e.id = r.evidence_id
       where r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash and e.storage_path is not null
         and (e.valid_to is null or e.valid_to > now()) and r.recorded_at > now() - interval '30 days'
         and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route
                       and i.result_reader_version = r.reader_version and i.fenced and i.job_id = r.job_id)
       order by r.evidence_id, r.recorded_at desc) z
     where z.output -> 'international_view' = 'true'::jsonb and jsonb_typeof(z.output -> 'cricos_codes') = 'array'
       and exists (select 1 from pipeline.reader_job_results r2 where r2.evidence_id = z.e1 and r2.job_id = z.job_id and r2.reader_build = bld)
       and exists (select 1 from pipeline.reader_job_manifests m where m.job_id = z.job_id)
     order by z.recorded_at desc limit 600  -- fixed: test sample size
  loop
    select g.course_id, g.provider_id, g.evidence_id into c, p, e0 from pipeline.coverage_course_pages g
      join catalogue.courses cc on cc.id = g.course_id and cc.lifecycle_status = 'active' and cc.course_code ~ '^[0-9]{6}[A-Za-z]$'
     where g.url = cand.source_url and g.status = 'bound' and g.evidence_id is not null and g.evidence_id <> cand.e1
       and (cand.output -> 'cricos_codes') ? upper(cc.course_code) and jsonb_array_length(cand.output -> 'cricos_codes') = 1
       and (cand.entity_id = g.course_id or cand.entity_id = g.provider_id or (cand.entity_id is null and cand.metadata ->> 'provider_id' = g.provider_id::text))
     limit 1;
    continue when c is null;
    select s.active_version into vact from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
     where s.provider_id = p and s.module = 'intakes' and s.active_version is not null and security.workflow_requalify_block_v1(v.mapping, 'intakes') is not null;
    if vact is null
       or not security.cricos_code_ok_v1(p, (select upper(course_code) from catalogue.courses where id = c))
       or exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c)
       or exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = c and i.status = 'pending'
                    and i.field_code in ('official_course_link', 'official_course_url', 'course_link'))
       or exists (select 1 from pipeline.course_page_blocks b where b.course_id = c and b.url = cand.source_url)
       or (security.course_page_check_v1(c, cand.source_url, null, 'cricos_code') ->> 'verdict') is distinct from 'pass' then
      c := null; vact := null; continue;
    end if;
    e1 := cand.e1; jb := cand.job_id; url := cand.source_url;
    exit;
  end loop;
  if c is null then raise exception 's2124-setup: no course bound to one copy with another signed international copy of its address under a switched-on intakes module'; end if;
  select v.mapping into base from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version = vact;
  sep := case when position('?' in url) > 0 then '&' else '?' end;
  -- every module of the university reads the same switched-on version, so the intakes module's page view is the one judged; the fees and English
  -- modules are switched on or off per case
  insert into pipeline.mapping_module_state (provider_id, module, active_version, updated_at)
  select p, m, vact, now() from unnest(array['intakes', 'fees', 'english']) m
  on conflict (provider_id, module) do update set active_version = excluded.active_version;
  select coalesce(max(version), 0) + 1 into vnew from pipeline.uni_adapter_mapping_versions where provider_id = p;

  for k in select unnest(array['none_dual', 'none_marker', 'none_false', 'none_absent', 'none_null', 'none_string', 'neutral', 'query', 'query_same',
                               'query_other', 'not_found', 'same_block', 'same_block_other_view', 'other_code']) loop
    begin
      pv := case when k = 'none_marker' then '{"type":"none","marker":"s2124 international line"}'::jsonb
                 when k like 'query%' then '{"type":"query","query":"s2124view=int"}'::jsonb
                 when k = 'not_found' then '{"type":"not_found"}'::jsonb
                 else '{"type":"none"}'::jsonb end;
      iv := case k when 'none_false' then 'false'::jsonb when 'neutral' then 'false'::jsonb when 'none_null' then 'null'::jsonb
                   when 'none_string' then '"true"'::jsonb when 'none_absent' then null else 'true'::jsonb end;
      fees_on := k <> 'neutral';
      addr := case k when 'query' then url || sep || 's2124view=int' when 'query_other' then url || sep || 's2124other=1' else url end;
      read_ver := vact;
      -- the switched-on version's view, and the read's job manifest signed with that version's digest
      update pipeline.uni_adapter_mapping_versions set mapping = jsonb_set(base, '{page_view}', pv) where provider_id = p and version = vact;
      if k in ('same_block', 'same_block_other_view') then
        -- the job read the earlier version (vact); a newer version with the same intakes block is switched on
        insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, reason, created_at)
        values (p, vnew, jsonb_set(base, '{page_view}', case when k = 'same_block' then pv else '{"type":"none","marker":"s2124 another view"}'::jsonb end)
                         || jsonb_build_object('s2124_note', 'same field block'), 'qualified', 's2124 rolled-back test', now());
        if security.mapping_module_digest_v1(p, vnew, 'intakes') is distinct from security.mapping_module_digest_v1(p, vact, 'intakes') then
          raise exception 's2124-setup: the newer version does not carry the same intakes block'; end if;
        update pipeline.mapping_module_state set active_version = vnew where provider_id = p;
      end if;
      update pipeline.reader_job_manifests m
         set mappings = coalesce((select jsonb_agg(a) from jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) a
                                   where a ->> 'provider_id' is distinct from p::text), '[]'::jsonb)
                        || jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', read_ver, 'mapping_state', 'active',
                             'mapping_sha256', (select encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') from pipeline.uni_adapter_mapping_versions v
                                                 where v.provider_id = p and v.version = read_ver)))
       where m.job_id = jb;
      if not found then raise exception 's2124-setup: the read has no job manifest'; end if;
      if not fees_on then update pipeline.mapping_module_state set active_version = null where provider_id = p and module in ('fees', 'english'); end if;
      update pipeline.reader_job_results x set output = case when iv is null then x.output - 'international_view' else x.output || jsonb_build_object('international_view', iv) end
       where x.job_id = jb and x.evidence_id = e1 and x.route = 'fields_v1';
      if addr is distinct from url then update pipeline.evidence_artifacts set source_url = addr where id = e1;
        if (select source_url from pipeline.evidence_artifacts where id = e1) is distinct from addr then raise exception 's2124-setup: the copy address could not be set'; end if;
      end if;
      if k = 'other_code' then
        update catalogue.course_identifiers i set identifier = lpad(((left(i.identifier, 6)::int + 1) % 1000000)::text, 6, '0') || right(i.identifier, 1)
         where i.course_id = c and i.identifier ~ '^[0-9]{6}[A-Za-z]$';
        update catalogue.course_registrations cr set registration_code = lpad(((left(cr.registration_code, 6)::int + 1) % 1000000)::text, 6, '0') || right(cr.registration_code, 1)
         where cr.course_id = c and cr.registration_code ~ '^[0-9]{6}[A-Za-z]$';
        update catalogue.courses x set course_code = lpad(((left(x.course_code, 6)::int + 1) % 1000000)::text, 6, '0') || right(x.course_code, 1) where x.id = c;
        if not found then raise exception 's2124-setup: the course code could not be shifted'; end if;
      end if;

      r := security.course_page_bind_copy_v1(c, e1, 's2124 rolled-back test', 's2124-test');
      expect := case k when 'none_false' then 'not_international_view' when 'none_absent' then 'not_international_view' when 'none_null' then 'not_international_view'
                       when 'none_string' then 'not_international_view' when 'query_other' then 'other_address' when 'not_found' then 'no_declared_view'
                       when 'same_block_other_view' then 'no_read_under_declared_view' when 'other_code' then 'other_code' else 'bound' end;
      if expect = 'bound' then
        if r -> 'bound' is distinct from 'true'::jsonb then raise exception '(%) the copy was not bound: %', k, r; end if;
        if (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c) is distinct from e1
           or (select g.url from pipeline.coverage_course_pages g where g.course_id = c) is distinct from url then
          raise exception '(%) the binding is not the copy on the unchanged address', k; end if;
        if not exists (select 1 from pipeline.admin_control_events a where a.id = (r ->> 'event')::bigint and a.action = 'bind_copy'
                         and a.detail ->> 'course_id' = c::text and a.detail #>> '{old,evidence_id}' = e0::text) then
          raise exception '(%) no bind event keeping the replaced copy: %', k, r; end if;
        if (r -> 'audience_neutral') is distinct from to_jsonb(k = 'neutral') then raise exception '(%) audience_neutral is wrong: %', k, r; end if;
        if r ->> 'address' is distinct from (case k when 'query' then 'declared_query' else 'same' end) then raise exception '(%) the address basis is wrong: %', k, r; end if;
        if r ->> 'view' is distinct from (case when k like 'query%' then 'query' else 'none' end) then raise exception '(%) the view kind is wrong: %', k, r; end if;
      else
        if r -> 'bound' is distinct from 'false'::jsonb
           or (k <> 'other_code' and r ->> 'refused' is distinct from expect)
           or (k = 'other_code' and r ->> 'refused' not in ('other_code', 'identity_unproven')) then
          raise exception '(%) was not refused as %: %', k, expect, r; end if;
        if not exists (select 1 from pipeline.admin_control_events a where a.id = (r ->> 'event')::bigint and a.action = 'bind_copy_refused'
                         and a.detail ->> 'refused' = r ->> 'refused' and a.detail ->> 'course_id' = c::text) then
          raise exception '(%) has no matching refusal event: %', k, r; end if;
        if (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c) is distinct from e0 then raise exception '(%) a refusal changed the binding', k; end if;
      end if;
      n := coalesce(n, 0) + 1;
      raise exception 's2124-undo';
    exception when raise_exception then if sqlerrm <> 's2124-undo' then raise; end if;
    end;
  end loop;
  if n is distinct from 14 then raise exception 's2124: % of 14 cases ran', n; end if;

  raise exception 'CF-DBTEST-PASSED s2124 (course %, copy % over %, 14 cases)', c, e1, e0;
end $t$;
