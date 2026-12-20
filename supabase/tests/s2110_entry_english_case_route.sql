-- CF-247 s2110 case route for english and entry (COORD-S1 release 94 §4(a); S3-FieldConfig-EN EN-1, S3-FieldConfig-AE AE-2), rolled back.
-- The English job is found by its id prefix (381fba94, a finished fields_v1 job on the intended build that read its university at a saved
-- mapping version with an English block); the entry job by its prefix (0a20a828, a finished entry_tables_v1 job on the intended build that read a
-- registered entry source). Cases, fixtures and negatives are planted inside sub-blocks that are rolled back.
--   (1) English: two positives (the job's own proof values) and one must-be-empty page are set; the qualifier passes english, saves its module
--       row, the case check applies with no reason and the switch-on activates the version for english;
--   (2) English refusals: each required proof key removed, null, a string or reversed (11 keys, 44 mutations), the reporting year unproved and
--       not exempt, an overall or minimum band that differs, a must-be-empty case on a page with an English read, a positive on a page with
--       none; a stored result changed after the qualification makes the switch-on refuse CASE_RECHECK_FAILED with the active version unchanged;
--   (3) entry: on the registered entry source (rows planted to the job's own complete, quoted rows) and a planted registered page that reads no
--       rows, the qualifier judges entry only on the entry_tables_v1 job (an English case of the same version is listed as skipped), passes,
--       and the switch-on activates the version for entry;
--   (4) entry refusals: an incomplete row, a grade not in its own quote, an unproven table, a stated row count that differs, a row the case says
--       is absent, a course name that is no exact active title, an expected row not read, rows on a must-be-empty page;
--   (5) scope and input: an inactive registration is out of scope for entry; the registered source is not an English page; malformed English and
--       entry expectations are refused; a job whose route reads none of the version's case modules is refused.
-- s2117 (release 97 §3(b)-(c)): the planted empty page is in the reader's valid empty form (proven false: the route's proven is rows > 0), and the
-- row-count refusal asserts matched JSON false with its reason.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare jb uuid; pv uuid; ver int; bld text; conf timestamptz; prev int; r jsonb; s jsonb; ev uuid; ev2 uuid; evn uuid; pr jsonb; k text; mu text;
        n_ok int := 0; got text; ejb uuid; epv uuid; ever int; eev uuid; enev uuid; rows_ok jsonb; o jsonb; ej pipeline.reader_jobs%rowtype; vsha text;
        eprev int; tgt int;
begin
  bld := security.reader_build_intended_v1()->>'build';
  select c.confirmed_at into conf from pipeline.reader_build_confirmations c where c.build = bld and c.superseded_at is null order by c.confirmed_at desc limit 1;

  -- the English job and the version it read
  select j.id into jb from pipeline.reader_jobs j where j.id::text like '381fba94%' and j.route = 'fields_v1' and j.state = 'done';
  if jb is null then raise exception 'test setup: the English job was not found'; end if;
  if (select j.reader_build from pipeline.reader_jobs j where j.id = jb) is distinct from bld then raise exception 'test setup: the English job is not on the intended build'; end if;
  select (mm->>'provider_id')::uuid, (mm->>'mapping_version')::int into pv, ver from pipeline.reader_job_manifests mf
   cross join lateral jsonb_array_elements(mf.mappings) mm where mf.job_id = jb and mm->>'mapping_version' ~ '^[0-9]+$' limit 1;
  if ver is null then raise exception 'test setup: the English job read no saved mapping version'; end if;
  -- two in-scope pages whose English proof passes every check, and one in-scope page with no English read
  select jsonb_agg(x.evidence_id order by x.evidence_id) into s from (
    select r2.evidence_id from pipeline.reader_job_item_results r2
     cross join lateral (select e from jsonb_array_elements(coalesce(r2.output->'d74_proof'->'rows', '[]'::jsonb)) e where e->>'field' = 'english' limit 1) p
     where r2.job_id = jb and r2.status = 'ok' and p.e->'portable' = 'true'::jsonb and jsonb_typeof(p.e->'overall') = 'number' and jsonb_typeof(p.e->'minimum_band') = 'number'
       and p.e->'checks'->'international_view' = 'true' and p.e->'checks'->'source_allowed' = 'true' and p.e->'checks'->'quote_len' = 'true'
       and p.e->'checks'->'quote_on_page' = 'true' and p.e->'checks'->'band_range' = 'true' and p.e->'checks'->'overall_proved' = 'true'
       and p.e->'checks'->'minimum_proved' = 'true' and p.e->'checks'->'domestic_view' = 'false' and p.e->'checks'->'block_incomplete' = 'false'
       and p.e->'checks'->'excluded' = 'false' and p.e->'checks'->'bands_differ' = 'false'
       and (p.e->'checks'->'reporting_year' = 'true' or p.e->'checks'->'year_not_required' = 'true')
       and security.case_evidence_in_scope_v1(pv, 'english', r2.evidence_id)
     order by r2.evidence_id limit 2) x;
  if jsonb_array_length(coalesce(s, '[]'::jsonb)) <> 2 then raise exception 'test setup: two passing in-scope English pages were not found'; end if;
  ev := (s->>0)::uuid; ev2 := (s->>1)::uuid;
  select r2.evidence_id into evn from pipeline.reader_job_item_results r2
   where r2.job_id = jb and r2.status = 'ok' and jsonb_typeof(r2.output->'ielts') is distinct from 'object'
     and not exists (select 1 from jsonb_array_elements(coalesce(r2.output->'d74_proof'->'rows', '[]'::jsonb)) e where e->>'field' = 'english')
     and security.case_evidence_in_scope_v1(pv, 'english', r2.evidence_id)
   order by r2.evidence_id limit 1;
  if evn is null then raise exception 'test setup: no in-scope page without an English read'; end if;
  select m.active_version into prev from pipeline.mapping_module_state m where m.provider_id = pv and m.module = 'english';

  -- (1) English cases pass, save and switch on
  begin
    foreach k in array array[ev::text, ev2::text] loop
      select e into pr from pipeline.reader_job_item_results r2 cross join lateral jsonb_array_elements(r2.output->'d74_proof'->'rows') e
       where r2.job_id = jb and r2.evidence_id = k::uuid and r2.status = 'ok' and e->>'field' = 'english' limit 1;
      perform security.mapping_qualify_case_set_v1(pv, ver, 'english', k::uuid,
        jsonb_strip_nulls(jsonb_build_object('overall', pr->'overall', 'minimum_band', pr->'minimum_band', 'components', pr->'components')), false, 's2110 rolled-back English positive');
    end loop;
    perform security.mapping_qualify_case_set_v1(pv, ver, 'english', evn, null, true, 's2110 rolled-back English must-be-empty');
    if (select count(*) from pipeline.mapping_qualify_field_cases c where c.provider_id = pv and c.version = ver and c.module = 'english') <> 3 then
      raise exception '(1) the three English cases were not kept'; end if;
    r := security.uni_adapter_mapping_qualify_cases_v1(pv, ver, jb, 's2110 rolled-back English qualification');
    if not coalesce(r->'modules_passed' ? 'english', false) or (r#>>'{modules,english,matched}')::int <> 3 then raise exception '(1) English did not pass: %', r; end if;
    tgt := coalesce((r#>>'{saved,successor_version}')::int, ver);
    s := security.mapping_case_switch_v1(pv, 'english', tgt, bld, conf);
    if s->'applies' is distinct from 'true'::jsonb or s->>'why' is not null then raise exception '(1) the English case check refused: %', s; end if;
    r := security.mapping_module_activate_service_v1(pv, 'english', tgt, 's2110 rolled-back test', 'coordination');
    if r->'activated' is distinct from 'true'::jsonb then raise exception '(1) the English switch-on refused: %', r; end if;
    if (select m.active_version from pipeline.mapping_module_state m where m.provider_id = pv and m.module = 'english') is distinct from tgt then
      raise exception '(1) the English version is not active after the switch-on'; end if;
    raise exception 's2110-undo';
  exception when raise_exception then if sqlerrm <> 's2110-undo' then raise; end if;
  end;

  -- (2) English refusals
  begin
    select e into pr from pipeline.reader_job_item_results r2 cross join lateral jsonb_array_elements(r2.output->'d74_proof'->'rows') e
     where r2.job_id = jb and r2.evidence_id = ev and r2.status = 'ok' and e->>'field' = 'english' limit 1;
    perform security.mapping_qualify_case_set_v1(pv, ver, 'english', ev, jsonb_build_object('overall', pr->'overall', 'minimum_band', pr->'minimum_band'), false, 's2110 rolled-back positive');
    if (security.mapping_case_verdict_v1(pv, ver, 'english', jb, ev)->>'matched')::boolean is not true then raise exception '(2) the unmutated English positive does not match'; end if;
    foreach k in array array['international_view', 'source_allowed', 'quote_len', 'quote_on_page', 'band_range', 'overall_proved', 'minimum_proved',
                             'domestic_view', 'block_incomplete', 'excluded', 'bands_differ'] loop
      foreach mu in array array['remove', 'null', 'string', 'reverse'] loop
        begin
          update pipeline.reader_job_results x
             set output = jsonb_set(x.output, '{d74_proof,rows}',
                   (select jsonb_agg(case when e->>'field' <> 'english' then e
                                          when mu = 'remove' then e #- array['checks', k]
                                          when mu = 'null' then jsonb_set(e, array['checks', k], 'null'::jsonb)
                                          when mu = 'string' then jsonb_set(e, array['checks', k], to_jsonb(e->'checks'->>k))
                                          else jsonb_set(e, array['checks', k], to_jsonb(not (e->'checks'->>k)::boolean)) end)
                      from jsonb_array_elements(x.output->'d74_proof'->'rows') e))
            from pipeline.reader_job_items i
           where i.job_id = jb and i.evidence_id = ev and x.evidence_id = i.evidence_id and x.route = i.route and x.reader_version = i.result_reader_version and x.status = 'ok';
          if (security.mapping_case_verdict_v1(pv, ver, 'english', jb, ev)->>'matched')::boolean is not false then raise exception '(2) % % still matched', k, mu; end if;
          n_ok := n_ok + 1;
          raise exception 's2110-undo';
        exception when raise_exception then if sqlerrm <> 's2110-undo' then raise; end if;
        end;
      end loop;
    end loop;
    if n_ok <> 44 then raise exception '(2) % of 44 English flag mutations checked', n_ok; end if;
    -- the reporting year neither proved nor exempt
    begin
      update pipeline.reader_job_results x
         set output = jsonb_set(x.output, '{d74_proof,rows}', (select jsonb_agg(case when e->>'field' <> 'english' then e
                        else jsonb_set(jsonb_set(e, '{checks,reporting_year}', 'false'::jsonb), '{checks,year_not_required}', 'false'::jsonb) end)
                        from jsonb_array_elements(x.output->'d74_proof'->'rows') e))
        from pipeline.reader_job_items i
       where i.job_id = jb and i.evidence_id = ev and x.evidence_id = i.evidence_id and x.route = i.route and x.reader_version = i.result_reader_version and x.status = 'ok';
      got := security.mapping_case_verdict_v1(pv, ver, 'english', jb, ev)->>'why';
      if got is distinct from 'the reporting year is not proved and not exempt' then raise exception '(2) the unproved reporting year was not refused: %', got; end if;
      raise exception 's2110-undo';
    exception when raise_exception then if sqlerrm <> 's2110-undo' then raise; end if;
    end;
    -- values that differ
    perform security.mapping_qualify_case_set_v1(pv, ver, 'english', ev, jsonb_build_object('overall', (pr->>'overall')::numeric + 0.5, 'minimum_band', pr->'minimum_band'), false, 's2110 rolled-back wrong overall');
    if security.mapping_case_verdict_v1(pv, ver, 'english', jb, ev)->>'why' is distinct from 'overall differs' then raise exception '(2) a different overall was not refused'; end if;
    perform security.mapping_qualify_case_set_v1(pv, ver, 'english', ev, jsonb_build_object('overall', pr->'overall', 'minimum_band', (pr->>'minimum_band')::numeric - 0.5), false, 's2110 rolled-back wrong minimum');
    if security.mapping_case_verdict_v1(pv, ver, 'english', jb, ev)->>'why' is distinct from 'minimum band differs' then raise exception '(2) a different minimum band was not refused'; end if;
    -- a must-be-empty case on a page with an English read; a positive on a page with none
    perform security.mapping_qualify_case_set_v1(pv, ver, 'english', ev, null, true, 's2110 rolled-back empty on a read page');
    if (security.mapping_case_verdict_v1(pv, ver, 'english', jb, ev)->>'matched')::boolean is not false then raise exception '(2) a must-be-empty case on an English page matched'; end if;
    perform security.mapping_qualify_case_set_v1(pv, ver, 'english', evn, jsonb_build_object('overall', 6.5, 'minimum_band', 6), false, 's2110 rolled-back positive on an empty page');
    if security.mapping_case_verdict_v1(pv, ver, 'english', jb, evn)->>'why' is distinct from 'no English proof row' then raise exception '(2) a positive on a page with no English read was not refused'; end if;
    raise exception 's2110-undo';
  exception when raise_exception then if sqlerrm <> 's2110-undo' then raise; end if;
  end;
  -- a stored result changed after the qualification: the switch-on re-checks and refuses
  begin
    foreach k in array array[ev::text, ev2::text] loop
      select e into pr from pipeline.reader_job_item_results r2 cross join lateral jsonb_array_elements(r2.output->'d74_proof'->'rows') e
       where r2.job_id = jb and r2.evidence_id = k::uuid and r2.status = 'ok' and e->>'field' = 'english' limit 1;
      perform security.mapping_qualify_case_set_v1(pv, ver, 'english', k::uuid, jsonb_build_object('overall', pr->'overall', 'minimum_band', pr->'minimum_band'), false, 's2110 rolled-back positive');
    end loop;
    perform security.mapping_qualify_case_set_v1(pv, ver, 'english', evn, null, true, 's2110 rolled-back must-be-empty');
    r := security.uni_adapter_mapping_qualify_cases_v1(pv, ver, jb, 's2110 rolled-back English qualification');
    if not coalesce(r->'modules_passed' ? 'english', false) then raise exception '(2) recheck setup: English did not pass: %', r; end if;
    tgt := coalesce((r#>>'{saved,successor_version}')::int, ver);
    update pipeline.reader_job_results x
       set output = jsonb_set(x.output, '{d74_proof,rows}', (select jsonb_agg(case when e->>'field' <> 'english' then e
                      else jsonb_set(e, '{checks,quote_on_page}', 'false'::jsonb) end) from jsonb_array_elements(x.output->'d74_proof'->'rows') e))
      from pipeline.reader_job_items i
     where i.job_id = jb and i.evidence_id = ev2 and x.evidence_id = i.evidence_id and x.route = i.route and x.reader_version = i.result_reader_version and x.status = 'ok';
    r := security.mapping_module_activate_service_v1(pv, 'english', tgt, 's2110 rolled-back recheck', 'coordination');
    if r->'activated' is distinct from 'false'::jsonb or r->>'refused' not like 'CASE_RECHECK_FAILED: %' then raise exception '(2) the changed result was not refused: %', r; end if;
    if (select m.active_version from pipeline.mapping_module_state m where m.provider_id = pv and m.module = 'english') is distinct from prev then
      raise exception '(2) the refused switch-on changed the active English version'; end if;
    raise exception 's2110-undo';
  exception when raise_exception then if sqlerrm <> 's2110-undo' then raise; end if;
  end;

  -- (3) entry: the registered entry source and a planted registered page with no rows
  select j.* into ej from pipeline.reader_jobs j where j.id::text like '0a20a828%' and j.route = 'entry_tables_v1' and j.state = 'done';
  if ej.id is null then raise exception 'test setup: the entry job was not found'; end if;
  if ej.reader_build is distinct from bld then raise exception 'test setup: the entry job is not on the intended build'; end if;
  ejb := ej.id;
  select i.evidence_id, s2.provider_id into eev, epv from pipeline.reader_job_items i
    join pipeline.entry_matrix_sources s2 on s2.evidence_id = i.evidence_id and s2.status = 'read' where i.job_id = ejb order by i.evidence_id limit 1;
  if eev is null then raise exception 'test setup: the entry job read no registered entry source'; end if;
  select max(v.version) into ever from pipeline.uni_adapter_mapping_versions v where v.provider_id = epv and v.state in ('qualified', 'active');
  if ever is null then raise exception 'test setup: the entry university has no qualified or active version'; end if;
  select r2.output into o from pipeline.reader_job_item_results r2 where r2.job_id = ejb and r2.evidence_id = eev and r2.status = 'ok';
  select jsonb_agg(x) into rows_ok from jsonb_array_elements(coalesce(o#>'{result,rows}', '[]'::jsonb)) x
   where nullif(btrim(x->>'country_code'), '') is not null and nullif(btrim(x->>'qualification_name'), '') is not null and nullif(btrim(x->>'min_grade'), '') is not null
     and security.gdam_printed_v1(x->>'quote', x->>'min_grade') and security.gdam_printed_v1(x->>'quote', x->>'qualification_name') and nullif(btrim(x->>'course_name'), '') is null;
  if jsonb_array_length(coalesce(rows_ok, '[]'::jsonb)) < 3 then raise exception 'test setup: fewer than three complete quoted entry rows'; end if;
  -- the job's own complete, quoted rows only, proven (the fixture keeps the reader's rows and drops the rest)
  update pipeline.reader_job_results x set output = jsonb_set(jsonb_set(jsonb_set(x.output, '{result,rows}', rows_ok), '{proven}', 'true'::jsonb), '{ok}', 'true'::jsonb) #- '{result,qualification_rows}'
    from pipeline.reader_job_items i
   where i.job_id = ejb and i.evidence_id = eev and x.evidence_id = i.evidence_id and x.route = i.route and x.reader_version = i.result_reader_version and x.status = 'ok';
  -- a second registered page of the same university, read by the same job, with no rows
  -- (another stored page on the registered source's own host: a constant prefix, so the source-address index is used)
  select lower(split_part(x.source_url, '/', 1) || '//' || split_part(x.source_url, '/', 3) || '/') into got from pipeline.evidence_artifacts x where x.id = eev;
  execute format('select e.id from pipeline.evidence_artifacts e where lower(e.source_url) like %L and e.id <> %L
                    and not exists (select 1 from pipeline.coverage_course_pages g where g.evidence_id = e.id)
                    and not exists (select 1 from pipeline.entry_matrix_sources s3 where s3.evidence_id = e.id)
                    and security.provider_page_host_v1(%L, e.source_url) = ''own'' order by lower(e.source_url), e.id limit 1', got || '%', eev, epv) into enev;
  if enev is null then raise exception 'test setup: no other own page of the entry university'; end if;
  insert into pipeline.entry_matrix_sources (id, provider_id, url, status, evidence_id, found_via, created_at, updated_at)
  select gen_random_uuid(), epv, e.source_url || '#s2110-fixture', 'read', e.id, 'manual', now(), now() from pipeline.evidence_artifacts e where e.id = enev;
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256, reader_build, settings_sha256)
  select enev, 'entry_tables_v1', i.result_reader_version, ejb, 'ok', '{"ok": true, "proven": false, "result": {"rows": []}}'::jsonb,
         (select e.content_hash from pipeline.evidence_artifacts e where e.id = enev), ej.reader_build, ej.settings_sha256
    from pipeline.reader_job_items i where i.job_id = ejb and i.evidence_id = eev;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status)
  select ejb, enev, i.route, i.result_reader_version, i.outcome, i.status from pipeline.reader_job_items i where i.job_id = ejb and i.evidence_id = eev;
  -- the job's manifest names the version it is qualified against (the fixture job was a test read)
  select encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') into vsha from pipeline.uni_adapter_mapping_versions v where v.provider_id = epv and v.version = ever;
  insert into pipeline.reader_job_manifests (job_id, route, domains, reader_version, mappings, items, items_count, settings_json_sha256)
  values (ejb, 'entry_tables_v1', array['entry'], ej.reader_version,
          jsonb_build_array(jsonb_build_object('provider_id', epv, 'mapping_version', ever, 'mapping_sha256', vsha)), '[]'::jsonb, 0, coalesce(ej.settings_sha256, 'none'));
  if not security.case_evidence_in_scope_v1(epv, 'entry', eev) or not security.case_evidence_in_scope_v1(epv, 'entry', enev) then
    raise exception '(3) a registered entry source is out of scope'; end if;
  select m.active_version into eprev from pipeline.mapping_module_state m where m.provider_id = epv and m.module = 'entry';
  begin
    perform security.mapping_qualify_case_set_v1(epv, ever, 'entry', eev,
      jsonb_build_object('rows', jsonb_build_array(
          (select jsonb_object_agg(kv.key, kv.value) from jsonb_each(rows_ok->0) kv where kv.key in ('country_code', 'qualification_name', 'min_grade')),
          (select jsonb_object_agg(kv.key, kv.value) from jsonb_each(rows_ok->1) kv where kv.key in ('country_code', 'qualification_name', 'min_grade'))),
        'absent', jsonb_build_array(jsonb_build_object('country_code', 's2110-no-such-country')),
        'row_count', jsonb_array_length(rows_ok)), false, 's2110 rolled-back entry positive');
    perform security.mapping_qualify_case_set_v1(epv, ever, 'entry', enev, null, true, 's2110 rolled-back entry must-be-empty');
    -- an English case of the same version, which an entry_tables_v1 job does not judge
    perform security.mapping_qualify_case_set_v1(epv, ever, 'english', eev, jsonb_build_object('overall', 6.5, 'minimum_band', 6), false, 's2110 rolled-back skipped English');
    r := security.uni_adapter_mapping_qualify_cases_v1(epv, ever, ejb, 's2110 rolled-back entry qualification');
    if not coalesce(r->'modules_passed' ? 'entry', false) or (r#>>'{modules,entry,matched}')::int <> 2 then raise exception '(3) entry did not pass: %', r; end if;
    if r->'modules' ? 'english' or not coalesce(r->'modules_skipped' ? 'english', false) or r->>'route' is distinct from 'entry_tables_v1' then
      raise exception '(3) the English case was judged on the entry job: %', r; end if;
    tgt := coalesce((r#>>'{saved,successor_version}')::int, ever);
    s := security.mapping_case_switch_v1(epv, 'entry', tgt, bld, conf);
    if s->'applies' is distinct from 'true'::jsonb or s->>'why' is not null then raise exception '(3) the entry case check refused: %', s; end if;
    r := security.mapping_module_activate_service_v1(epv, 'entry', tgt, 's2110 rolled-back test', 'coordination');
    if r->'activated' is distinct from 'true'::jsonb then raise exception '(3) the entry switch-on refused: %', r; end if;
    if (select m.active_version from pipeline.mapping_module_state m where m.provider_id = epv and m.module = 'entry') is distinct from tgt then
      raise exception '(3) the entry version is not active after the switch-on'; end if;
    raise exception 's2110-undo';
  exception when raise_exception then if sqlerrm <> 's2110-undo' then raise; end if;
  end;

  -- (4) entry refusals, each on the planted positive
  perform security.mapping_qualify_case_set_v1(epv, ever, 'entry', eev,
    jsonb_build_object('rows', jsonb_build_array((select jsonb_object_agg(kv.key, kv.value) from jsonb_each(rows_ok->0) kv where kv.key in ('country_code', 'qualification_name', 'min_grade')))),
    false, 's2110 rolled-back entry positive');
  if (security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, eev)->>'matched')::boolean is not true then raise exception '(4) the unmutated entry positive does not match: %', security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, eev); end if;
  n_ok := 0;
  foreach mu in array array['incomplete', 'grade_not_quoted', 'unproven', 'course_name'] loop
    begin
      update pipeline.reader_job_results x
         set output = case mu
               when 'incomplete' then jsonb_set(x.output, '{result,rows,2,min_grade}', '""'::jsonb)
               when 'grade_not_quoted' then jsonb_set(x.output, '{result,rows,2,quote}', to_jsonb('s2110'::text))
               when 'unproven' then jsonb_set(x.output, '{proven}', 'false'::jsonb)
               else jsonb_set(x.output, '{result,rows,2,course_name}', to_jsonb('s2110 no such course title'::text)) end
        from pipeline.reader_job_items i
       where i.job_id = ejb and i.evidence_id = eev and x.evidence_id = i.evidence_id and x.route = i.route and x.reader_version = i.result_reader_version and x.status = 'ok';
      if (security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, eev)->>'matched')::boolean is not false then raise exception '(4) % still matched', mu; end if;
      n_ok := n_ok + 1;
      raise exception 's2110-undo';
    exception when raise_exception then if sqlerrm <> 's2110-undo' then raise; end if;
    end;
  end loop;
  if n_ok <> 4 then raise exception '(4) % of 4 entry output mutations checked', n_ok; end if;
  perform security.mapping_qualify_case_set_v1(epv, ever, 'entry', eev,
    jsonb_build_object('rows', jsonb_build_array((select jsonb_object_agg(kv.key, kv.value) from jsonb_each(rows_ok->0) kv where kv.key in ('country_code', 'qualification_name', 'min_grade'))),
                       'row_count', jsonb_array_length(rows_ok) + 1), false, 's2110 rolled-back wrong row count');
  -- s2117 (release 97 §3(c)): matched is JSON false and the reason is present, so a missing reason never passes
  if security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, eev)->'matched' is distinct from 'false'::jsonb
     or coalesce(security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, eev)->>'why', '') not like 'row count differs%' then
    raise exception '(4) a different row count was not refused'; end if;
  perform security.mapping_qualify_case_set_v1(epv, ever, 'entry', eev,
    jsonb_build_object('rows', jsonb_build_array((select jsonb_object_agg(kv.key, kv.value) from jsonb_each(rows_ok->0) kv where kv.key in ('country_code', 'qualification_name', 'min_grade'))),
                       'absent', jsonb_build_array(jsonb_build_object('country_code', rows_ok->1->'country_code'))), false, 's2110 rolled-back absent row read');
  if security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, eev)->>'why' is distinct from 'a row was read that the case says must be absent' then raise exception '(4) a read absent row was not refused'; end if;
  perform security.mapping_qualify_case_set_v1(epv, ever, 'entry', eev,
    jsonb_build_object('rows', jsonb_build_array(jsonb_build_object('country_code', rows_ok->0->'country_code', 'min_grade', 's2110-not-read'))), false, 's2110 rolled-back row not read');
  if security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, eev)->>'why' is distinct from 'an expected row is not read' then raise exception '(4) an unread expected row was not refused'; end if;
  perform security.mapping_qualify_case_set_v1(epv, ever, 'entry', eev, null, true, 's2110 rolled-back empty on a read page');
  if security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, eev)->>'why' is distinct from 'entry rows were read where none are expected' then raise exception '(4) rows on a must-be-empty page were not refused'; end if;

  -- (5) scope and input
  if security.case_evidence_in_scope_v1(epv, 'english', enev) then raise exception '(5) a registered entry page with no course is in scope for English'; end if;
  begin
    update pipeline.entry_matrix_sources s3 set status = 'inactive' where s3.evidence_id = enev;
    if security.case_evidence_in_scope_v1(epv, 'entry', enev) then raise exception '(5) an inactive registration is in scope for entry'; end if;
    raise exception 's2110-undo';
  exception when raise_exception then if sqlerrm <> 's2110-undo' then raise; end if;
  end;
  n_ok := 0;
  foreach k in array array['{"overall": 6.5}', '{"overall": 6, "minimum_band": 6.5}', '{"overall": "6.5", "minimum_band": 6}', '{"overall": 6.5, "minimum_band": 6, "test": "x"}'] loop
    begin
      perform security.mapping_qualify_case_set_v1(pv, ver, 'english', ev, k::jsonb, false, 's2110 rolled-back malformed English');
      raise exception '(5) the malformed English expectation % was kept', k;
    exception when invalid_parameter_value then n_ok := n_ok + 1;
    end;
  end loop;
  foreach k in array array['{"rows": []}', '{"rows": [{}]}', '[{"country_code": "x"}]', '{"rows": [{"country_code": "x"}], "row_count": 0}', '{"rows": [{"country_code": "x"}], "other": 1}'] loop
    begin
      perform security.mapping_qualify_case_set_v1(epv, ever, 'entry', eev, k::jsonb, false, 's2110 rolled-back malformed entry');
      raise exception '(5) the malformed entry expectation % was kept', k;
    exception when invalid_parameter_value then n_ok := n_ok + 1;
    end;
  end loop;
  if n_ok <> 9 then raise exception '(5) % of 9 malformed expectations refused', n_ok; end if;
  begin
    perform security.mapping_qualify_case_set_v1(pv, ver, 'english', ev, '{"overall": 6.5, "minimum_band": 6}'::jsonb, false, 's2110 rolled-back route');
    begin
      r := security.uni_adapter_mapping_qualify_cases_v1(pv, ver, ejb, 's2110 rolled-back wrong route');
      raise exception '(5) a job whose route reads none of the case modules was judged: %', r;
    exception when invalid_parameter_value then
      if sqlerrm not like 'INVALID_INPUT: the job''s route entry_tables_v1 reads none of the case modules%' then raise; end if;
    end;
    raise exception 's2110-undo';
  exception when raise_exception then if sqlerrm <> 's2110-undo' then raise; end if;
  end;

  raise exception 'CF-DBTEST-PASSED s2110: English and entry cases qualify and switch on; 44 English flag mutations and the English and entry refusals fail; scope, input and route checks hold';
end $t$;
