-- CF-247 s2158 the writer proofs and the saved-copy negatives the bind gate tests left out (S3-Build QA HOLDs on #2479 ×2, #2481 writer run and
-- #2483, 22 Dec 2026 04:20:52), rolled back. Test only: no migration. The fixture is s2128's writer fixture, taken from the live store, none named:
-- a course bound to one stored copy of its address, with another open stored copy of the same address whose newest signed (fenced) fields_v1 read
-- on the intended build prints the course's own CRICOS code, reports the international view and holds a dated intake on or after today that the
-- course does not hold (or, when every candidate already holds its read's dates, the first such candidate, whose intake on that date is set aside
-- first, rolled back). The intakes module is switched on; the switched-on version's page view is none with a marker.
--   saved_copy_none_writer (#2479 first HOLD, #2483): a version with the identical full digest under a new number is switched on; the copy binds
--                    (view none, address unchanged), then the governed intakes writer, scoped to the course, admits the printed date from the
--                    chosen copy (evidence id checked).
--   saved_copy_page_view (#2479 second HOLD): the same saved version with only its page view changed (another marker; the intakes block and the
--                    fee block intact) is refused no_read_under_declared_view, with a refusal event and the binding unchanged.
--   saved_copy_fee_block (#2479 second HOLD): the same saved version with only its fee block changed (page view and intakes block intact) is
--                    refused no_read_under_declared_view, with a refusal event and the binding unchanged.
--   mismatch_none_writer (#2481 writer run): the course's row is mismatch on its older copy; the copy binds, the row is bound, then the governed
--                    intakes writer admits the printed date from the new copy.
--   mismatch_other_code_writer (#2481 writer run): the same row with a copy printing only another course's code stays refused and mismatch, and
--                    the governed intakes writer writes no active intake for the course from that copy.
-- A missing prerequisite fails the test (s2158-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c uuid; p uuid; url text; e0 uuid; e1 uuid; jb uuid; vact int; vnew int; base jsonb; saved jsonb; r jsonb; n int; cand record; k text; d date; w jsonb;
        pv jsonb := '{"type":"none","marker":"s2128 international line"}'::jsonb; expect text; bld text := security.reader_build_intended_v1() ->> 'build';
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
    -- the read holds a dated intake on or after today that the course does not hold (the writer proof)
    select min((i ->> 'date')::date) into d from pipeline.reader_job_item_results ri,
           jsonb_array_elements(case when jsonb_typeof(ri.output -> 'intakes') = 'array' then ri.output -> 'intakes' else '[]'::jsonb end) i
     where ri.job_id = cand.job_id and ri.evidence_id = cand.e1 and ri.status = 'ok' and ri.output ->> 'intake_status' = 'read'
       and pg_input_is_valid(i ->> 'date', 'date') and (i ->> 'date')::date >= current_date
       and not exists (select 1 from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.start_date = (i ->> 'date')::date);
    if d is null then
      -- every future date of the read is already held: the first such candidate is the fallback, its intake on the read's first future date that
      -- the writer may take for the course (printed, or a calendar date in the course's level scope) set aside (rolled back) before each writer run
      if fb_c is null then
        select min((i ->> 'date')::date) into fb_d from pipeline.reader_job_item_results ri,
               jsonb_array_elements(case when jsonb_typeof(ri.output -> 'intakes') = 'array' then ri.output -> 'intakes' else '[]'::jsonb end) i
         where ri.job_id = cand.job_id and ri.evidence_id = cand.e1 and ri.status = 'ok' and ri.output ->> 'intake_status' = 'read'
           and pg_input_is_valid(i ->> 'date', 'date') and (i ->> 'date')::date >= current_date
           and security.calendar_level_in_scope_v1(c, i -> 'calendar_scope') is null;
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
  if c is null then raise exception 's2158-setup: no course bound to one copy with another signed international copy of its address under a switched-on intakes module, its read holding a future date'; end if;
  select v.mapping into base from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version = vact;
  base := jsonb_set(base, '{page_view}', pv);
  insert into pipeline.mapping_module_state (provider_id, module, active_version, updated_at)
  select p, m, vact, now() from unnest(array['intakes', 'fees', 'english']) m
  on conflict (provider_id, module) do update set active_version = excluded.active_version;
  select coalesce(max(version), 0) + 1 into vnew from pipeline.uni_adapter_mapping_versions where provider_id = p;

  for k in select unnest(array['saved_copy_none_writer', 'saved_copy_page_view', 'saved_copy_fee_block', 'mismatch_none_writer', 'mismatch_other_code_writer']) loop
    begin
      -- the switched-on version (vact) carries the none view with a marker; the read's job manifest is signed with its digest
      update pipeline.uni_adapter_mapping_versions set mapping = base where provider_id = p and version = vact;
      update pipeline.reader_job_manifests m
         set mappings = coalesce((select jsonb_agg(a) from jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) a
                                   where a ->> 'provider_id' is distinct from p::text), '[]'::jsonb)
                        || jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', vact, 'mapping_state', 'active',
                             'mapping_sha256', encode(sha256(convert_to(base::text, 'UTF8')), 'hex')))
       where m.job_id = jb;
      if not found then raise exception 's2158-setup: the read has no job manifest'; end if;
      update pipeline.reader_job_results x set output = x.output || '{"international_view": true}'::jsonb
       where x.job_id = jb and x.evidence_id = e1 and x.route = 'fields_v1';
      if k like 'saved_copy%' then
        -- a qualify's saved copy under a new number; the negatives change one block of it each, the intakes block always the same
        saved := case k when 'saved_copy_page_view' then jsonb_set(base, '{page_view}', '{"type":"none","marker":"s2158 another international line"}'::jsonb)
                        when 'saved_copy_fee_block' then jsonb_set(base, '{fee}', coalesce(case when jsonb_typeof(base -> 'fee') = 'object' then base -> 'fee' end, '{}'::jsonb)
                                                                                   || '{"s2158_note":"changed fee block"}'::jsonb)
                        else base end;
        insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, reason, created_at)
        values (p, vnew, saved, 'qualified', 's2158 rolled-back test', now());
        if security.mapping_module_digest_v1(p, vnew, 'intakes') is distinct from security.mapping_module_digest_v1(p, vact, 'intakes') then
          raise exception 's2158-setup: (%) the saved version does not carry the same intakes block', k; end if;
        if (encode(sha256(convert_to((select mapping::text from pipeline.uni_adapter_mapping_versions where provider_id = p and version = vnew), 'UTF8')), 'hex')
            = encode(sha256(convert_to((select mapping::text from pipeline.uni_adapter_mapping_versions where provider_id = p and version = vact), 'UTF8')), 'hex'))
           is distinct from (k = 'saved_copy_none_writer') then
          raise exception 's2158-setup: (%) the saved version''s full digest is not as the case needs', k; end if;
        if k = 'saved_copy_page_view' and ((select mapping -> 'fee' from pipeline.uni_adapter_mapping_versions where provider_id = p and version = vnew)
                                           is distinct from (base -> 'fee')) then raise exception 's2158-setup: (saved_copy_page_view) the fee block changed'; end if;
        if k = 'saved_copy_fee_block' and ((select mapping -> 'page_view' from pipeline.uni_adapter_mapping_versions where provider_id = p and version = vnew)
                                           is distinct from pv) then raise exception 's2158-setup: (saved_copy_fee_block) the page view changed'; end if;
        update pipeline.mapping_module_state set active_version = vnew where provider_id = p;
      end if;
      if k like 'mismatch%' then
        update pipeline.coverage_course_pages set status = 'mismatch' where course_id = c;
      end if;
      if k = 'mismatch_other_code_writer' then
        update catalogue.course_identifiers i set identifier = lpad(((left(i.identifier, 6)::int + 1) % 1000000)::text, 6, '0') || right(i.identifier, 1)
         where i.course_id = c and i.identifier ~ '^[0-9]{6}[A-Za-z]$';
        update catalogue.course_registrations cr set registration_code = lpad(((left(cr.registration_code, 6)::int + 1) % 1000000)::text, 6, '0') || right(cr.registration_code, 1)
         where cr.course_id = c and cr.registration_code ~ '^[0-9]{6}[A-Za-z]$';
        update catalogue.courses x set course_code = lpad(((left(x.course_code, 6)::int + 1) % 1000000)::text, 6, '0') || right(x.course_code, 1) where x.id = c;
        if not found then raise exception 's2158-setup: the course code could not be shifted'; end if;
      end if;

      r := security.course_page_bind_copy_v1(c, e1, 's2158 rolled-back test', 's2158-test');
      expect := case when k in ('saved_copy_page_view', 'saved_copy_fee_block') then 'no_read_under_declared_view'
                     when k = 'mismatch_other_code_writer' then 'other_code' else 'bound' end;
      if expect = 'bound' then
        if r -> 'bound' is distinct from 'true'::jsonb then raise exception '(%) the copy was not bound: %', k, r; end if;
        if (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c) is distinct from e1
           or (select g.url from pipeline.coverage_course_pages g where g.course_id = c) is distinct from url
           or (select g.status from pipeline.coverage_course_pages g where g.course_id = c) <> 'bound' then
          raise exception '(%) the binding is not the copy, bound, on the unchanged address', k; end if;
        if not exists (select 1 from pipeline.admin_control_events a where a.id = (r ->> 'event')::bigint and a.action = 'bind_copy'
                         and a.detail ->> 'course_id' = c::text and a.detail #>> '{old,evidence_id}' = e0::text) then
          raise exception '(%) no bind event keeping the replaced copy: %', k, r; end if;
        if r ->> 'view' is distinct from 'none' or r ->> 'address' is distinct from 'same' then raise exception '(%) the view or address basis is wrong: %', k, r; end if;
      else
        if r -> 'bound' is distinct from 'false'::jsonb
           or (k <> 'mismatch_other_code_writer' and r ->> 'refused' is distinct from expect)
           or (k = 'mismatch_other_code_writer' and r ->> 'refused' not in ('other_code', 'identity_unproven')) then
          raise exception '(%) was not refused as %: %', k, expect, r; end if;
        if not exists (select 1 from pipeline.admin_control_events a where a.id = (r ->> 'event')::bigint and a.action = 'bind_copy_refused'
                         and a.detail ->> 'refused' = r ->> 'refused' and a.detail ->> 'course_id' = c::text) then
          raise exception '(%) has no matching refusal event: %', k, r; end if;
        if (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c) is distinct from e0 then raise exception '(%) a refusal changed the binding', k; end if;
        if k = 'mismatch_other_code_writer' and (select g.status from pipeline.coverage_course_pages g where g.course_id = c) <> 'mismatch' then
          raise exception '(mismatch_other_code_writer) a refusal changed the row status'; end if;
      end if;

      if k like '%_writer' then
        -- the governed intakes writer on the read's job, scoped to the course
        if set_aside then
          perform set_config('cf.manual_edit', 'on', true);
          delete from pipeline.course_intake_dates z where z.intake_id in (select x.id from catalogue.course_intakes x
                                                                            where x.course_id = c and x.status = 'active' and x.start_date = d);
          delete from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.start_date = d;
          perform set_config('cf.manual_edit', '', true);
          if exists (select 1 from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.start_date = d) then
            raise exception 's2158-setup: (%) the held date % could not be set aside', k, d; end if;
        end if;
        w := security.reader_job_admit_intakes_governed_v2(jb, 's2158 rolled-back test', array[c]);
        if k = 'mismatch_other_code_writer' then
          if exists (select 1 from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.evidence_id = e1) then
            raise exception '(mismatch_other_code_writer) the governed writer wrote for the course from the refused copy %: %', e1,
              left(coalesce(jsonb_path_query_array(w, 'lax $.**.rows[*] ? (@.course_id == $c)', jsonb_build_object('c', c::text)), '[]'::jsonb)::text, 1500); end if;
        elsif not exists (select 1 from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.start_date = d and x.evidence_id = e1) then
          raise exception '(%) the governed writer did not admit % from the chosen copy % (set aside first %): course rows %, held now %', k, d, e1, set_aside,
            left(coalesce(jsonb_path_query_array(w, 'lax $.**.rows[*] ? (@.course_id == $c)', jsonb_build_object('c', c::text)), '[]'::jsonb)::text, 1500),
            (select jsonb_agg(jsonb_build_object('date', x.start_date, 'status', x.status, 'evidence', x.evidence_id)) from catalogue.course_intakes x
              where x.course_id = c and x.start_date = d); end if;
      end if;
      n := coalesce(n, 0) + 1;
      raise exception 's2158-undo';
    exception when raise_exception then if sqlerrm <> 's2158-undo' then raise; end if;
    end;
  end loop;
  if n is distinct from 5 then raise exception 's2158: % of 5 cases ran', n; end if;

  raise exception 'CF-DBTEST-PASSED s2158 (course %, copy % over %, printed date %, set aside first %, 5 cases)', c, e1, e0, d, set_aside;
end $t$;
