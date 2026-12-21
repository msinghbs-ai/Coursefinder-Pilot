-- CF-247 s2126 (QA HOLDs on #2461, 21 Dec 2026 18:27), rolled back. A course with a switched-on intakes module whose bound page's newest
-- successful fields_v1 result is fenced by its own job, current (read_due_v1 not stale), international (JSON true), prints its own code and dated
-- intakes (none named; taken from the live store). A fees module is switched on in the transaction so the university is not audience-neutral
-- unless a case says so. Each case starts from the course with no active intake row (its rows set inactive, their keys moved aside) and is undone:
--   (1) signed and current: Admit now inserts the dated rows (control);
--   (2) unsigned: the result's own item is not fenced (another job's reused fenced item exists): nothing inserted, no receipt, NO_INTAKE_ROW;
--   (3) stale configuration: the switched-on intakes version changes after the read (its digest no longer the one the job sent): nothing inserted;
--   (4) audience: international_view absent, null, the string "true", false: nothing inserted;
--   (5) no intakes-only exemption (release 115 §1(c), 116 §1(c)): intakes declared none, no fees or English module, international_view
--       false: nothing inserted, no receipt (JSON true only);
--   (6) commencement year: a month-only entry "January <y-1>" given year y (year from a heading) is held month_only_year_not_proved, nothing
--       inserted; "<Month> <y>" given year y is a month-only row: year y, no start date, the printed month in its label, one month_only_insert
--       receipt, no dated fill; the same check fails when a day is planted on the row (negative control);
--   (7) cycle, then Admit now, then the cycle again: one month_only_insert receipt for the row, zero dated fills, Admit now writes no second receipt.
-- A missing prerequisite fails the test (s2126-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c uuid; p uuid; code text; ev uuid; rv text; jb uuid; o jsonb; r jsonb; d date; y int; n int; ids uuid[]; k text; cand record; mon text; mo int;
        vact int; base jsonb; row_id uuid; ok boolean;
begin
  for cand in
    select z.* from (
      select distinct on (g.course_id) g.course_id, co.provider_id, co.course_code, x.evidence_id, x.reader_version, x.job_id, x.output, x.recorded_at,
             exists (select 1 from pipeline.reader_job_items i where i.job_id = x.job_id and i.evidence_id = x.evidence_id and i.route = x.route
                       and i.result_reader_version = x.reader_version and i.fenced) signed
        from pipeline.coverage_course_pages g
        join pipeline.evidence_artifacts e on e.id = g.evidence_id
        join catalogue.courses co on co.id = g.course_id and co.lifecycle_status = 'active'
        join pipeline.reader_job_results x on x.evidence_id = g.evidence_id and x.route = 'fields_v1' and x.status = 'ok' and x.evidence_sha256 = e.content_hash
       where g.status = 'bound' and x.recorded_at > now() - interval '14 days'  -- fixed: fixture search window
         and exists (select 1 from pipeline.mapping_module_state m where m.provider_id = co.provider_id and m.module = 'intakes' and m.active_version is not null)
         and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = co.id)
         and exists (select 1 from catalogue.course_intakes i where i.course_id = co.id and i.status = 'active')
       order by g.course_id, x.recorded_at desc) z
     where z.signed and z.output->>'intake_status' = 'read' and upper(coalesce(z.output->>'cricos', '')) = upper(z.course_code)
       and z.output->'international_view' = 'true'::jsonb
       and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(z.output->'intakes') = 'array' then z.output->'intakes' else '[]'::jsonb end) e
                    where e->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and e->>'year' ~ '^\d{4}$')
     limit 400  -- fixed: fixture sample size
  loop
    continue when coalesce(security.read_due_v1(cand.course_id, cand.evidence_id, 'fields_v1', 'intakes') ->> 'why', '')
                  in ('build_unconfirmed', 'build_superseded', 'module_switched_on', 'rules_changed');
    continue when not exists (select 1 from pipeline.reader_job_manifests m where m.job_id = cand.job_id);
    -- s2127: a dated entry the calendar level scope does not hold (the scope rule has its own test, s2127)
    continue when not exists (select 1 from jsonb_array_elements(case when jsonb_typeof(cand.output->'intakes') = 'array' then cand.output->'intakes' else '[]'::jsonb end) e
                               where e->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and e->>'year' ~ '^\d{4}$'
                                 and security.intake_calendar_date_fault_v1(cand.course_id, cand.provider_id, e) is null);
    c := cand.course_id; p := cand.provider_id; code := cand.course_code; ev := cand.evidence_id; rv := cand.reader_version; jb := cand.job_id; o := cand.output;
    exit;
  end loop;
  if c is null then raise exception 's2126-setup: no course whose newest signed, current, international reading prints its own code and dated intakes'; end if;
  select (e->>'date')::date, (e->>'year')::int into d, y from jsonb_array_elements(o->'intakes') e where e->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and e->>'year' ~ '^\d{4}$'
     and security.intake_calendar_date_fault_v1(c, p, e) is null limit 1;
  mo := extract(month from d)::int;
  select s.active_version into vact from pipeline.mapping_module_state s where s.provider_id = p and s.module = 'intakes';
  select v.mapping into base from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version = vact;
  -- a fees module switched on (the same version), so the university is not audience-neutral unless a case turns it off
  insert into pipeline.mapping_module_state (provider_id, module, active_version, updated_at) values (p, 'fees', vact, now())
  on conflict (provider_id, module) do update set active_version = excluded.active_version;

  for k in select unnest(array['signed', 'unsigned', 'stale', 'iv_absent', 'iv_null', 'iv_string', 'iv_false', 'neutral', 'year_other', 'month_only', 'cycle_first']) loop
    begin
      update catalogue.course_intakes set status = 'inactive', source_intake_key = coalesce(source_intake_key, 'k') || ':s2126-aside'
       where course_id = c and status = 'active';
      if exists (select 1 from catalogue.course_intakes i where i.course_id = c and i.status = 'active') then raise exception 's2126-setup: the course still has an active row'; end if;
      if k = 'unsigned' then
        -- QA: A, the result's own job, is not fenced; B reuses the same bytes in a fenced item - B's fence does not sign A's result
        update pipeline.reader_job_items set fenced = false where job_id = jb and evidence_id = ev and route = 'fields_v1';
        if not found then raise exception 's2126-setup: the reading has no item'; end if;
        declare jb2 uuid := gen_random_uuid();
        begin
          insert into pipeline.reader_jobs select * from jsonb_populate_record(null::pipeline.reader_jobs,
            (select to_jsonb(j) || jsonb_build_object('id', jb2, 'created_at', clock_timestamp()) from pipeline.reader_jobs j where j.id = jb));
          insert into pipeline.reader_job_items select * from jsonb_populate_record(null::pipeline.reader_job_items,
            (select to_jsonb(i) || jsonb_build_object('job_id', jb2, 'fenced', true) from pipeline.reader_job_items i where i.job_id = jb and i.evidence_id = ev and i.route = 'fields_v1'));
        end;
      elsif k = 'stale' then
        update pipeline.uni_adapter_mapping_versions set mapping = base || jsonb_build_object('intake_block_re', 's2126 changed after the read')
         where provider_id = p and version = vact;
        if coalesce(security.read_due_v1(c, ev, 'fields_v1', 'intakes') ->> 'why', '') <> 'module_switched_on' then
          raise exception 's2126-setup: the read is not stale after the change: %', security.read_due_v1(c, ev, 'fields_v1', 'intakes'); end if;
      elsif k like 'iv_%' then
        update pipeline.reader_job_results set output = case k when 'iv_absent' then output - 'international_view'
                                                                when 'iv_null' then output || '{"international_view": null}'::jsonb
                                                                when 'iv_string' then output || '{"international_view": "true"}'::jsonb
                                                                else output || '{"international_view": false}'::jsonb end
         where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
      elsif k = 'neutral' then
        update pipeline.mapping_module_state set active_version = null where provider_id = p and module in ('fees', 'english');
        update pipeline.uni_adapter_mapping_versions set mapping = jsonb_set(base, '{page_view}', '{"type":"none"}'::jsonb) where provider_id = p and version = vact;
        update pipeline.reader_job_manifests m
           set mappings = coalesce((select jsonb_agg(a) from jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) a
                                     where a ->> 'provider_id' is distinct from p::text), '[]'::jsonb)
                          || jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', vact, 'mapping_state', 'active',
                               'mapping_sha256', (select encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version = vact)))
         where m.job_id = jb;
        update pipeline.reader_job_results set output = output || '{"international_view": false}'::jsonb where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
        if coalesce(security.read_due_v1(c, ev, 'fields_v1', 'intakes') ->> 'why', '') in ('build_unconfirmed', 'build_superseded', 'module_switched_on', 'rules_changed') then
          raise exception 's2126-setup: the neutral read is stale: %', security.read_due_v1(c, ev, 'fields_v1', 'intakes'); end if;
      elsif k in ('year_other', 'month_only', 'cycle_first') then
        -- no calendar date fill in these cases (a fixture with no approved calendar match): the row's day can only come from the read
        update pipeline.platform_toolset_settings set value = to_jsonb(false) where toolset_key = 'pipeline' and key = 'intake_dates.apply_enabled';
        mon := to_char(make_date(y, mo, 1), 'FMMonth') || ' ' || case when k = 'year_other' then (y - 1)::text else y::text end;
        update pipeline.reader_job_results set output = output || jsonb_build_object('intakes',
                 jsonb_build_array(jsonb_build_object('kind', 'month', 'period', mon, 'year', y::text, 'date', null, 'quote', mon)))
         where evidence_id = ev and route = 'fields_v1' and reader_version = rv;
      end if;

      if k = 'cycle_first' then
        r := security.reader_job_admit_intakes_v1(jb, null);   -- the cycle's writer first
        r := security.admit_now_intakes_v1(p, array[c], gen_random_uuid(), null);
        r := security.reader_job_admit_intakes_v1(jb, null);   -- and again
      else
        r := security.admit_now_intakes_v1(p, array[c], gen_random_uuid(), null);
      end if;
      ids := array(select i.id from catalogue.course_intakes i where i.course_id = c and i.status = 'active' order by i.id);

      if k = 'signed' then
        if not exists (select 1 from catalogue.course_intakes i where i.id = any (ids) and i.start_date = d) then
          raise exception '(%) the dated intake % was not inserted: %', k, d, left(r::text, 600); end if;
      elsif k in ('month_only', 'cycle_first') then
        select i.id into row_id from catalogue.course_intakes i where i.id = any (ids) and i.intake_year = y and i.start_date is null
           and lower(i.intake_label) ~ ('\m' || lower(to_char(make_date(2000, mo, 1), 'FMMonth')) || '\M');
        if row_id is null or cardinality(ids) <> 1 then raise exception '(%) not one month-only row for % %: % (%)', k, mo, y, ids, left(r::text, 600); end if;
        select count(*) into n from pipeline.admin_control_events a where a.area = 'intakes' and a.action = 'month_only_insert' and a.target = row_id::text;
        if n <> 1 then raise exception '(%) the month-only row has % month_only_insert receipts, not one', k, n; end if;
        if exists (select 1 from pipeline.admin_control_events a where a.area = 'intakes' and a.action = 'admit_now_intake_insert' and a.target = row_id::text) then
          raise exception '(%) Admit now wrote a second receipt for the month-only row', k; end if;
        if k = 'month_only' and coalesce(r->'held_by_reason'->>'MONTH_ONLY_NO_DAY', r->'held'->>'MONTH_ONLY_NO_DAY') is null then
          raise exception '(6) the month-only row was not held MONTH_ONLY_NO_DAY: %', left(r::text, 600); end if;
        if coalesce((r->>'filled')::int, 0) <> 0 then raise exception '(%) a month-only row counted as a dated fill: %', k, left(r::text, 600); end if;
        -- negative control: the same check fails once a day is planted on the row
        update catalogue.course_intakes set start_date = make_date(y, mo, 1) where id = row_id;
        ok := exists (select 1 from catalogue.course_intakes i where i.id = row_id and i.intake_year = y and i.start_date is null);
        if ok then raise exception '(%) the month-only check passed a row with a day', k; end if;
      else
        if cardinality(ids) <> 0 then raise exception '(%) a row was inserted: % (%)', k, ids, left(r::text, 600); end if;
        if exists (select 1 from pipeline.admin_control_events a where a.area = 'intakes' and a.action in ('admit_now_intake_insert', 'month_only_insert')
                     and a.detail->>'course_id' = c::text and a.created_at >= now()) then
          raise exception '(%) a receipt was written for a refused read', k; end if;
        if k = 'year_other' then
          if not exists (select 1 from jsonb_array_elements(case when jsonb_typeof(r->'rows') = 'array' then r->'rows' else '[]'::jsonb end) w where w->>'reason' = 'month_only_year_not_proved')
             and coalesce(r->'held_by_reason'->>'MONTH_ONLY_YEAR_NOT_PROVED', r->'held'->>'MONTH_ONLY_YEAR_NOT_PROVED') is null then
            raise exception '(6) the other-year month was not held month_only_year_not_proved: %', left(r::text, 600); end if;
        elsif coalesce(r->'held_by_reason'->>'NO_INTAKE_ROW', r->'held'->>'NO_INTAKE_ROW') is null then
          raise exception '(%) the course is not held NO_INTAKE_ROW: %', k, left(r::text, 600); end if;
      end if;
      raise exception 's2126-undo';
    exception when raise_exception then if sqlerrm <> 's2126-undo' then raise; end if;
    end;
  end loop;

  raise exception 'CF-DBTEST-PASSED s2126 (course %, job %, 11 cases)', c, jb;
end $t$;
