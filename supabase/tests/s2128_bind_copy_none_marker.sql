-- CF-247 s2128 the selected-copy gate: none binds only with a marker, JSON true on every path, none under the active digest only (COORD-S1 release
-- 115 §2, release 116 item 2; S3-Build QA HOLDs on #2462, 21 Dec 2026 20:18:47), rolled back. The shape is taken from the live store, none named:
-- a course bound to one stored copy of its address, with another open stored copy of the same address whose newest signed (fenced) fields_v1 read
-- on the intended build prints the course's own CRICOS code and reports the international view; the university has an intakes module switched on.
-- Each case sets the switched-on version's page_view (in place, with the read's job manifest re-signed to that version's digest, as a job reading
-- it would carry), then calls security.course_page_bind_copy_v1:
--   bound:   none with a marker (ANU); none with a marker and no fees or English module, the read reporting JSON true; a declared query and the copy
--            at the bound address plus that query (Curtin), the binding's address unchanged; a declared query and the copy at the bound address;
--            a query view read under an earlier version with the same intakes block and page view (equivalence kept); none after a fresh read under
--            the switched-on version's own digest.
--   refused: none with no marker or a blank marker (no_declared_view); none with a marker and the read reporting false, absent, null or the
--            string "true", with fees switched on and with no fees or English module (not_international_view: no neutral exemption); a query copy
--            of another query (other_address); page_view not_found (no_declared_view); none read under an earlier version with the same block and
--            the same marker (no_read_under_declared_view: the old digest); an earlier version with the same block but another page view
--            (no_read_under_declared_view); the copy printing only another course's code (other_code or identity_unproven).
-- s2130 (QA HOLDs on #2466, 21 Dec 2026 22:21:58): a none marker of JSON false or a tab only is no_declared_view; a query view that also carries
-- a marker binds the copy at the bound address plus exactly that query (declared_query, view query) and still refuses another query; a none
-- view whose read prints no code is refused identity_not_on_read although page text of the copy (planted, signed) names the course's code and
-- title; the positive none case moves the binding from the course's other copy (its reads set to the domestic view), then the governed intakes
-- writer on the read's job admits the printed date from the chosen copy (release 107 P0-b).
-- s2137 (QA HOLDs on #2474, 22 Dec 2026 01:24:33): none_fallback_omitted repeats none_fallback with both cricos and cricos_codes omitted from the
-- read (identity_not_on_read, not a NULL-skipped refusal); a marker with no type and a marker with a JSON null type, planted on the positive
-- none_marker fixture, are no_declared_view with the binding unchanged (explicit none stays the positive control). When every candidate course
-- already holds its read's future dates, the first such candidate is used and the writer case sets its intake on that date aside first.
-- s2141 (COORD-S1 release 122, P0): saved_copy_none: a none read under the tested version binds after a version with the same full digest (a
-- qualify's saved copy, new number) is switched on; same_block_none (another full digest) stays refused no_read_under_declared_view.
-- Every answer is checked with its logged event and the binding (unchanged on a refusal). A missing prerequisite fails the test (s2128-setup).
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c uuid; p uuid; url text; e0 uuid; e1 uuid; jb uuid; vact int; vnew int; base jsonb; r jsonb; n int; cand record; k text; d date; w jsonb; pj uuid;
        pv jsonb; iv jsonb; fees_on boolean; addr text; expect text; read_ver int; sep text; bld text := security.reader_build_intended_v1() ->> 'build';
        fb record; fb_c uuid; fb_p uuid; fb_e0 uuid; fb_v int; fb_d date; set_aside boolean := false;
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
    -- s2130: the read holds a dated intake on or after today that the course does not hold (the writer proof)
    select min((i ->> 'date')::date) into d from pipeline.reader_job_item_results ri,
           jsonb_array_elements(case when jsonb_typeof(ri.output -> 'intakes') = 'array' then ri.output -> 'intakes' else '[]'::jsonb end) i
     where ri.job_id = cand.job_id and ri.evidence_id = cand.e1 and ri.status = 'ok' and ri.output ->> 'intake_status' = 'read'
       and pg_input_is_valid(i ->> 'date', 'date') and (i ->> 'date')::date >= current_date
       and not exists (select 1 from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.start_date = (i ->> 'date')::date);
    if d is null then
      -- s2137: the course already holds every future date of the read (Admit now has filled it); the first such candidate is kept as a
      -- fallback, whose active intake on the read's first future date the writer may take for the course (printed, or a calendar date in the
      -- course's level scope: security.calendar_level_in_scope_v1) the writer case sets aside (rolled back) before the writer runs
      if fb_c is null then
        select min((i ->> 'date')::date) into fb_d from pipeline.reader_job_item_results ri,
               jsonb_array_elements(case when jsonb_typeof(ri.output -> 'intakes') = 'array' then ri.output -> 'intakes' else '[]'::jsonb end) i
         where ri.job_id = cand.job_id and ri.evidence_id = cand.e1 and ri.status = 'ok' and ri.output ->> 'intake_status' = 'read'
           and pg_input_is_valid(i ->> 'date', 'date') and (i ->> 'date')::date >= current_date
           and security.calendar_level_in_scope_v1(c, i -> 'calendar_scope') is null;  -- a date the writer may take for this course (printed, or in its calendar scope)
        if fb_d is not null then fb := cand; fb_c := c; fb_p := p; fb_e0 := e0; fb_v := vact; end if;
      end if;
      c := null; vact := null; continue;
    end if;
    e1 := cand.e1; jb := cand.job_id; url := cand.source_url;
    exit;
  end loop;
  if c is null and fb_c is not null then
    c := fb_c; p := fb_p; e0 := fb_e0; vact := fb_v; d := fb_d; e1 := fb.e1; jb := fb.job_id; url := fb.source_url; set_aside := true;
  end if;
  if c is null then raise exception 's2128-setup: no course bound to one copy with another signed international copy of its address under a switched-on intakes module, its read holding a date the course does not'; end if;
  select v.mapping into base from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version = vact;
  sep := case when position('?' in url) > 0 then '&' else '?' end;
  -- every module of the university reads the same switched-on version, so the intakes module's page view is the one judged; the fees and English
  -- modules are switched on or off per case
  insert into pipeline.mapping_module_state (provider_id, module, active_version, updated_at)
  select p, m, vact, now() from unnest(array['intakes', 'fees', 'english']) m
  on conflict (provider_id, module) do update set active_version = excluded.active_version;
  select coalesce(max(version), 0) + 1 into vnew from pipeline.uni_adapter_mapping_versions where provider_id = p;

  for k in select unnest(array['none_no_marker', 'none_blank_marker', 'none_marker', 'none_false', 'none_absent', 'none_null', 'none_string',
                               'neutral_true', 'neutral_false', 'neutral_absent', 'neutral_null', 'neutral_string', 'query', 'query_same', 'query_other',
                               'not_found', 'same_block_query', 'same_block_none', 'fresh_none', 'same_block_other_view', 'other_code',
                               'none_false_marker', 'none_tab_marker', 'query_marker', 'query_marker_other', 'none_fallback',
                               'none_fallback_omitted', 'none_marker_no_type', 'none_marker_null_type', 'saved_copy_none']) loop
    begin
      pv := case when k = 'none_no_marker' then '{"type":"none"}'::jsonb
                 when k = 'none_blank_marker' then '{"type":"none","marker":"   "}'::jsonb
                 when k = 'none_false_marker' then '{"type":"none","marker":false}'::jsonb
                 when k = 'none_tab_marker' then jsonb_build_object('type', 'none', 'marker', chr(9) || chr(9))
                 when k in ('query_marker', 'query_marker_other') then '{"type":"query","query":"s2128view=int","marker":"s2128 international line"}'::jsonb
                 when k like 'query%' or k in ('same_block_query', 'same_block_other_view') then '{"type":"query","query":"s2128view=int"}'::jsonb
                 when k = 'not_found' then '{"type":"not_found"}'::jsonb
                 when k = 'none_marker_no_type' then '{"marker":"s2128 international line"}'::jsonb
                 when k = 'none_marker_null_type' then '{"type":null,"marker":"s2128 international line"}'::jsonb
                 else '{"type":"none","marker":"s2128 international line"}'::jsonb end;
      iv := case when k in ('none_false', 'neutral_false') then 'false'::jsonb when k in ('none_null', 'neutral_null') then 'null'::jsonb
                 when k in ('none_string', 'neutral_string') then '"true"'::jsonb when k in ('none_absent', 'neutral_absent') then null
                 else 'true'::jsonb end;
      fees_on := k not like 'neutral%';
      addr := case k when 'query' then url || sep || 's2128view=int' when 'query_marker' then url || sep || 's2128view=int'
                     when 'query_other' then url || sep || 's2128other=1' when 'query_marker_other' then url || sep || 's2128other=1' else url end;
      read_ver := vact;
      -- the switched-on version's view, and the read's job manifest signed with that version's digest
      update pipeline.uni_adapter_mapping_versions set mapping = jsonb_set(base, '{page_view}', pv) where provider_id = p and version = vact;
      if k in ('same_block_query', 'same_block_none', 'fresh_none', 'same_block_other_view', 'saved_copy_none') then
        -- a newer version with the same intakes block (and a changed note) is switched on; the job read the earlier version (vact), except
        -- fresh_none, whose job read the newer version itself
        insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, reason, created_at)
        values (p, vnew, jsonb_set(base, '{page_view}', case when k = 'same_block_other_view' then '{"type":"query","query":"s2128another=1"}'::jsonb else pv end)
                         || case when k = 'saved_copy_none' then '{}'::jsonb else jsonb_build_object('s2128_note', 'same field block') end,
                'qualified', 's2128 rolled-back test', now());
        if security.mapping_module_digest_v1(p, vnew, 'intakes') is distinct from security.mapping_module_digest_v1(p, vact, 'intakes') then
          raise exception 's2128-setup: the newer version does not carry the same intakes block'; end if;
        -- s2141: saved_copy_none is a qualify's saved copy (the same full digest under a new number); every other newer version differs
        if (encode(sha256(convert_to((select mapping::text from pipeline.uni_adapter_mapping_versions where provider_id = p and version = vnew), 'UTF8')), 'hex')
            = encode(sha256(convert_to((select mapping::text from pipeline.uni_adapter_mapping_versions where provider_id = p and version = vact), 'UTF8')), 'hex'))
           is distinct from (k = 'saved_copy_none') then
          raise exception 's2128-setup: (%) the newer version''s full digest is not as the case needs', k; end if;
        update pipeline.mapping_module_state set active_version = vnew where provider_id = p;
        if k = 'fresh_none' then read_ver := vnew; end if;
      end if;
      update pipeline.reader_job_manifests m
         set mappings = coalesce((select jsonb_agg(a) from jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) a
                                   where a ->> 'provider_id' is distinct from p::text), '[]'::jsonb)
                        || jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', read_ver, 'mapping_state', 'active',
                             'mapping_sha256', (select encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') from pipeline.uni_adapter_mapping_versions v
                                                 where v.provider_id = p and v.version = read_ver)))
       where m.job_id = jb;
      if not found then raise exception 's2128-setup: the read has no job manifest'; end if;
      if not fees_on then update pipeline.mapping_module_state set active_version = null where provider_id = p and module in ('fees', 'english'); end if;
      update pipeline.reader_job_results x set output = case when iv is null then x.output - 'international_view' else x.output || jsonb_build_object('international_view', iv) end
       where x.job_id = jb and x.evidence_id = e1 and x.route = 'fields_v1';
      if addr is distinct from url then update pipeline.evidence_artifacts set source_url = addr where id = e1;
        if (select source_url from pipeline.evidence_artifacts where id = e1) is distinct from addr then raise exception 's2128-setup: the copy address could not be set'; end if;
      end if;
      if k = 'other_code' then
        update catalogue.course_identifiers i set identifier = lpad(((left(i.identifier, 6)::int + 1) % 1000000)::text, 6, '0') || right(i.identifier, 1)
         where i.course_id = c and i.identifier ~ '^[0-9]{6}[A-Za-z]$';
        update catalogue.course_registrations cr set registration_code = lpad(((left(cr.registration_code, 6)::int + 1) % 1000000)::text, 6, '0') || right(cr.registration_code, 1)
         where cr.course_id = c and cr.registration_code ~ '^[0-9]{6}[A-Za-z]$';
        update catalogue.courses x set course_code = lpad(((left(x.course_code, 6)::int + 1) % 1000000)::text, 6, '0') || right(x.course_code, 1) where x.id = c;
        if not found then raise exception 's2128-setup: the course code could not be shifted'; end if;
      end if;

      if k in ('none_fallback', 'none_fallback_omitted') then
        -- s2130: the read prints no code; signed page text of the same bytes names the course's code and title (the stored-copy fallback);
        -- s2137: none_fallback_omitted leaves both code keys out of the read
        update pipeline.reader_job_results x
           set output = case when k = 'none_fallback_omitted' then x.output - 'cricos' - 'cricos_codes'
                             else (x.output - 'cricos') || jsonb_build_object('cricos_codes', '[]'::jsonb) end
         where x.job_id = jb and x.evidence_id = e1 and x.route = 'fields_v1';
        if k = 'none_fallback_omitted' and exists (select 1 from pipeline.reader_job_results x where x.job_id = jb and x.evidence_id = e1
                                                      and x.route = 'fields_v1' and (x.output ? 'cricos' or x.output ? 'cricos_codes')) then
          raise exception 's2128-setup: (none_fallback_omitted) a code key is still on the read'; end if;
        -- its own page text job (one item per job and copy)
        pj := gen_random_uuid();
        insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, items_done, state, requested_by, reason, created_at, finished_at)
        values (pj, 'page_text_v1', 's2128-page-text', 's2128-test', 1, 1, 'done', 'ondemand-submit', 's2128 rolled-back test', now(), now());
        insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, recorded_at, evidence_sha256)
        select e1, 'page_text_v1', 's2128-page-text', pj, 'ok',
               jsonb_build_object('title', cc.canonical_title, 'headings', jsonb_build_array(jsonb_build_object('level', 1, 'text', cc.canonical_title)),
                                  'codes', jsonb_build_array(jsonb_build_object('code', upper(cc.course_code), 'kind', 'cricos')), 'text', cc.canonical_title || ' ' || cc.course_code),
               now(), ea.content_hash
          from catalogue.courses cc, pipeline.evidence_artifacts ea where cc.id = c and ea.id = e1;
        insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, recorded_at, fenced)
        values (pj, e1, 'page_text_v1', 's2128-page-text', 'new', 'ok', now(), true);
        if not exists (select 1 from security.stored_copy_identity_v1(p, e1) i where i.course_id = c) then
          raise exception 's2128-setup: (%) the planted page text does not give the stored-copy fallback', k; end if;
      end if;
      if k in ('none_marker', 'none_marker_no_type', 'none_marker_null_type') then
        -- s2130 (release 107 P0-b); s2137: the two undeclared shapes on the same fixture: the binding moves from the course's other copy, whose reads are the domestic view
        update pipeline.reader_job_results x set output = x.output || '{"international_view": false}'::jsonb where x.evidence_id = e0 and x.route = 'fields_v1';
      end if;

      r := security.course_page_bind_copy_v1(c, e1, 's2128 rolled-back test', 's2128-test');
      expect := case when k in ('none_no_marker', 'none_blank_marker', 'not_found', 'none_false_marker', 'none_tab_marker',
                               'none_marker_no_type', 'none_marker_null_type') then 'no_declared_view'
                     when k in ('none_fallback', 'none_fallback_omitted') then 'identity_not_on_read'
                     when k in ('none_false', 'none_absent', 'none_null', 'none_string', 'neutral_false', 'neutral_absent', 'neutral_null', 'neutral_string')
                       then 'not_international_view'
                     when k in ('query_other', 'query_marker_other') then 'other_address'
                     when k in ('same_block_none', 'same_block_other_view') then 'no_read_under_declared_view'
                     when k = 'other_code' then 'other_code' else 'bound' end;
      if expect = 'bound' then
        if r -> 'bound' is distinct from 'true'::jsonb then raise exception '(%) the copy was not bound: %', k, r; end if;
        if (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c) is distinct from e1
           or (select g.url from pipeline.coverage_course_pages g where g.course_id = c) is distinct from url then
          raise exception '(%) the binding is not the copy on the unchanged address', k; end if;
        if not exists (select 1 from pipeline.admin_control_events a where a.id = (r ->> 'event')::bigint and a.action = 'bind_copy'
                         and a.detail ->> 'course_id' = c::text and a.detail #>> '{old,evidence_id}' = e0::text) then
          raise exception '(%) no bind event keeping the replaced copy: %', k, r; end if;
        if r ? 'audience_neutral' then raise exception '(%) the answer still carries the audience-neutral exemption: %', k, r; end if;
        if r ->> 'address' is distinct from (case when k in ('query', 'query_marker') then 'declared_query' else 'same' end) then raise exception '(%) the address basis is wrong: %', k, r; end if;
        if r ->> 'view' is distinct from (case when k like 'query%' or k = 'same_block_query' then 'query' else 'none' end) then raise exception '(%) the view kind is wrong: %', k, r; end if;
        if k = 'none_marker' then
          -- s2130 (release 107 P0-b): the governed intakes writer on the read's job admits the printed date from the chosen copy
          if set_aside then
            -- s2137: the fallback course holds the date already; it is set aside here (rolled back) so the writer must admit it again
            perform set_config('cf.manual_edit', 'on', true);
            delete from pipeline.course_intake_dates z where z.intake_id in (select x.id from catalogue.course_intakes x
                                                                              where x.course_id = c and x.status = 'active' and x.start_date = d);
            delete from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.start_date = d;
            perform set_config('cf.manual_edit', '', true);
            if exists (select 1 from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.start_date = d) then
              raise exception 's2128-setup: (none_marker) the held date % could not be set aside', d; end if;
          end if;
          w := security.reader_job_admit_intakes_governed_v1(jb, 's2128 rolled-back test');
          if not exists (select 1 from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.start_date = d and x.evidence_id = e1) then
            raise exception '(none_marker) the governed writer did not admit % from the chosen copy % (set aside first %): course rows %, held now %', d, e1, set_aside,
              left(coalesce(jsonb_path_query_array(w, 'lax $.**.rows[*] ? (@.course_id == $c)', jsonb_build_object('c', c::text)), '[]'::jsonb)::text, 1500),
              (select jsonb_agg(jsonb_build_object('date', x.start_date, 'status', x.status, 'evidence', x.evidence_id)) from catalogue.course_intakes x
                where x.course_id = c and x.start_date = d); end if;
        end if;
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
      raise exception 's2128-undo';
    exception when raise_exception then if sqlerrm <> 's2128-undo' then raise; end if;
    end;
  end loop;
  if n is distinct from 30 then raise exception 's2128: % of 30 cases ran', n; end if;

  raise exception 'CF-DBTEST-PASSED s2128 (course %, copy % over %, printed date %, set aside first %, 30 cases)', c, e1, e0, d, set_aside;
end $t$;
