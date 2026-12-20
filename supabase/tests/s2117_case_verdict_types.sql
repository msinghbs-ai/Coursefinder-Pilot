-- CF-247 s2117 the case verdict refuses a wrong type before any default (COORD-S1 release 97 §3(b)-(c), release 99 §4; QA 08:15 on #2448), rolled back.
-- Uses the s2110 fixtures: the English job by its id prefix (381fba94, a finished fields_v1 job on the intended build) and the entry job by its
-- prefix (0a20a828, a finished entry_tables_v1 job on the intended build that read a registered entry source). Everything planted is rolled back.
--   (1) controls: an English positive and an English must-be-empty page (ielts JSON null, no proof row) match; an entry positive matches; an
--       entry must-be-empty page matches in the reader's valid empty form (proven false, result.rows []) and in its no-match answer (proven
--       false with a reason, no result);
--   (2) English wrong types: on the must-be-empty page the IELTS answer as an empty array, an array with a score, a string, or missing; on the
--       positive page d74_proof.rows as an object (refused, never an error);
--   (3) entry wrong types: on the must-be-empty page rows as an object (QA's {"min_grade":"75"}), qualification_rows as an object, result
--       removed ({"ok":true}), result removed with proven true, result removed with no reason, result as an array, proven removed, proven
--       true with no rows; on the positive page rows and qualification_rows as objects;
--   (4) every refusal asserts matched JSON false and a non-empty reason; the assertion itself is proved to fail on a verdict with no reason
--       and on one whose matched is not JSON false; the wrong row count is refused that way (release 97 §3(c));
--   (5) re-check: a qualified english and a qualified entry version whose must-be-empty page later carries a wrong type are refused by the
--       switch-on (CASE_RECHECK_FAILED) and the active version is unchanged.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit

create or replace function pg_temp.s2117_set(p_job uuid, p_ev uuid, p_out jsonb) returns integer language plpgsql as $f$
declare n int;
begin
  update pipeline.reader_job_results x set output = p_out
    from pipeline.reader_job_items i
   where i.job_id = p_job and i.evidence_id = p_ev and x.evidence_id = i.evidence_id and x.route = i.route and x.reader_version = i.result_reader_version and x.status = 'ok';
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'test setup: % result rows changed for one evidence (expected 1)', n; end if;
  return n;
end $f$;

-- a refusal is matched JSON false with a non-empty reason that starts as expected (release 97 §3(c): a missing reason never passes)
create or replace function pg_temp.s2117_refused(v jsonb, p_prefix text) returns boolean language sql immutable as $f$
  select coalesce(v -> 'matched' = 'false'::jsonb, false) and coalesce(v ->> 'why', '') <> '' and coalesce(v ->> 'why', '') like p_prefix || '%'
$f$;

do $t$
declare jb uuid; pv uuid; ver int; bld text; conf timestamptz; r jsonb; s jsonb; ev uuid; evn uuid; pr jsonb; k text; n_ok int := 0; got jsonb;
        ejb uuid; epv uuid; ever int; eev uuid; enev uuid; rows_ok jsonb; o jsonb; o_en jsonb; o_ev jsonb; o_eev jsonb; ej pipeline.reader_jobs%rowtype;
        vsha text; prev int; eprev int; tgt int; host text; muts jsonb;
begin
  -- (4, first) the assertion fails on a verdict with no reason, an empty reason, or matched that is not JSON false
  if pg_temp.s2117_refused('{"matched": false}', 'row count differs') or pg_temp.s2117_refused('{"matched": false, "why": ""}', '')
     or pg_temp.s2117_refused('{"why": "row count differs (read 1, expected 2)"}', 'row count differs')
     or pg_temp.s2117_refused('{"matched": "false", "why": "row count differs (read 1, expected 2)"}', 'row count differs')
     or not pg_temp.s2117_refused('{"matched": false, "why": "row count differs (read 1, expected 2)"}', 'row count differs') then
    raise exception '(4) the refusal assertion does not reject a missing reason or a non-boolean matched'; end if;

  bld := security.reader_build_intended_v1()->>'build';
  select c.confirmed_at into conf from pipeline.reader_build_confirmations c where c.build = bld and c.superseded_at is null order by c.confirmed_at desc limit 1;

  -- the English job, the version it read, one passing in-scope page and one in-scope page with no English read (ielts JSON null)
  select j.id into jb from pipeline.reader_jobs j where j.id::text like '381fba94%' and j.route = 'fields_v1' and j.state = 'done';
  if jb is null then raise exception 'test setup: the English job was not found'; end if;
  if (select j.reader_build from pipeline.reader_jobs j where j.id = jb) is distinct from bld then raise exception 'test setup: the English job is not on the intended build'; end if;
  select (mm->>'provider_id')::uuid, (mm->>'mapping_version')::int into pv, ver from pipeline.reader_job_manifests mf
   cross join lateral jsonb_array_elements(mf.mappings) mm where mf.job_id = jb and mm->>'mapping_version' ~ '^[0-9]+$' limit 1;
  if ver is null then raise exception 'test setup: the English job read no saved mapping version'; end if;
  select r2.evidence_id into ev from pipeline.reader_job_item_results r2
   cross join lateral (select e from jsonb_array_elements(r2.output->'d74_proof'->'rows') e where e->>'field' = 'english' limit 1) p
   where r2.job_id = jb and r2.status = 'ok' and p.e->'portable' = 'true'::jsonb and jsonb_typeof(p.e->'overall') = 'number' and jsonb_typeof(p.e->'minimum_band') = 'number'
     and p.e->'checks'->'international_view' = 'true' and p.e->'checks'->'source_allowed' = 'true' and p.e->'checks'->'quote_len' = 'true'
     and p.e->'checks'->'quote_on_page' = 'true' and p.e->'checks'->'band_range' = 'true' and p.e->'checks'->'overall_proved' = 'true'
     and p.e->'checks'->'minimum_proved' = 'true' and p.e->'checks'->'domestic_view' = 'false' and p.e->'checks'->'block_incomplete' = 'false'
     and p.e->'checks'->'excluded' = 'false' and p.e->'checks'->'bands_differ' = 'false'
     and (p.e->'checks'->'reporting_year' = 'true' or p.e->'checks'->'year_not_required' = 'true')
     and jsonb_typeof(r2.output->'ielts') = 'object'
     and security.case_evidence_in_scope_v1(pv, 'english', r2.evidence_id)
   order by r2.evidence_id limit 1;
  if ev is null then raise exception 'test setup: no passing in-scope English page'; end if;
  select r2.evidence_id into evn from pipeline.reader_job_item_results r2
   where r2.job_id = jb and r2.status = 'ok' and r2.output ? 'ielts' and jsonb_typeof(r2.output->'ielts') = 'null'
     and jsonb_typeof(r2.output->'d74_proof'->'rows') = 'array'
     and not exists (select 1 from jsonb_array_elements(r2.output->'d74_proof'->'rows') e where e->>'field' = 'english')
     and security.case_evidence_in_scope_v1(pv, 'english', r2.evidence_id)
   order by r2.evidence_id limit 1;
  if evn is null then raise exception 'test setup: no in-scope page whose IELTS answer is the reader''s empty null'; end if;
  select r2.output into o_ev from pipeline.reader_job_item_results r2 where r2.job_id = jb and r2.evidence_id = ev and r2.status = 'ok';
  select r2.output into o_en from pipeline.reader_job_item_results r2 where r2.job_id = jb and r2.evidence_id = evn and r2.status = 'ok';
  select e into pr from jsonb_array_elements(o_ev->'d74_proof'->'rows') e where e->>'field' = 'english' limit 1;
  select m.active_version into prev from pipeline.mapping_module_state m where m.provider_id = pv and m.module = 'english';

  -- the entry job, its registered source (planted to the job's own complete quoted rows, proven) and a planted registered page with no rows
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
  select jsonb_agg(x) into rows_ok from jsonb_array_elements(case when jsonb_typeof(o#>'{result,rows}') = 'array' then o#>'{result,rows}' else '[]'::jsonb end) x
   where nullif(btrim(x->>'country_code'), '') is not null and nullif(btrim(x->>'qualification_name'), '') is not null and nullif(btrim(x->>'min_grade'), '') is not null
     and security.gdam_printed_v1(x->>'quote', x->>'min_grade') and security.gdam_printed_v1(x->>'quote', x->>'qualification_name') and nullif(btrim(x->>'course_name'), '') is null;
  if jsonb_array_length(coalesce(rows_ok, '[]'::jsonb)) < 2 then raise exception 'test setup: fewer than two complete quoted entry rows'; end if;
  o_eev := jsonb_set(jsonb_set(jsonb_set(o, '{result,rows}', rows_ok), '{proven}', 'true'::jsonb), '{ok}', 'true'::jsonb) #- '{result,qualification_rows}';
  perform pg_temp.s2117_set(ejb, eev, o_eev);
  select lower(split_part(x.source_url, '/', 1) || '//' || split_part(x.source_url, '/', 3) || '/') into host from pipeline.evidence_artifacts x where x.id = eev;
  execute format('select e.id from pipeline.evidence_artifacts e where lower(e.source_url) like %L and e.id <> %L
                    and not exists (select 1 from pipeline.coverage_course_pages g where g.evidence_id = e.id)
                    and not exists (select 1 from pipeline.entry_matrix_sources s3 where s3.evidence_id = e.id)
                    and security.provider_page_host_v1(%L, e.source_url) = ''own'' order by lower(e.source_url), e.id limit 1', host || '%', eev, epv) into enev;
  if enev is null then raise exception 'test setup: no other own page of the entry university'; end if;
  insert into pipeline.entry_matrix_sources (id, provider_id, url, status, evidence_id, found_via, created_at, updated_at)
  select gen_random_uuid(), epv, e.source_url || '#s2117-fixture', 'read', e.id, 'manual', now(), now() from pipeline.evidence_artifacts e where e.id = enev;
  -- the reader's valid empty form (route entry_tables_v1: proven is rows > 0)
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256, reader_build, settings_sha256)
  select enev, 'entry_tables_v1', i.result_reader_version, ejb, 'ok', '{"ok": true, "proven": false, "result": {"rows": [], "dropped": []}}'::jsonb,
         (select e.content_hash from pipeline.evidence_artifacts e where e.id = enev), ej.reader_build, ej.settings_sha256
    from pipeline.reader_job_items i where i.job_id = ejb and i.evidence_id = eev;
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status)
  select ejb, enev, i.route, i.result_reader_version, i.outcome, i.status from pipeline.reader_job_items i where i.job_id = ejb and i.evidence_id = eev;
  select encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') into vsha from pipeline.uni_adapter_mapping_versions v where v.provider_id = epv and v.version = ever;
  insert into pipeline.reader_job_manifests (job_id, route, domains, reader_version, mappings, items, items_count, settings_json_sha256)
  values (ejb, 'entry_tables_v1', array['entry'], ej.reader_version,
          jsonb_build_array(jsonb_build_object('provider_id', epv, 'mapping_version', ever, 'mapping_sha256', vsha)), '[]'::jsonb, 0, coalesce(ej.settings_sha256, 'none'));
  if not security.case_evidence_in_scope_v1(epv, 'entry', eev) or not security.case_evidence_in_scope_v1(epv, 'entry', enev) then
    raise exception 'test setup: a registered entry source is out of scope'; end if;
  select m.active_version into eprev from pipeline.mapping_module_state m where m.provider_id = epv and m.module = 'entry';

  -- the cases: English positive, English must-be-empty, entry positive, entry must-be-empty
  perform security.mapping_qualify_case_set_v1(pv, ver, 'english', ev, jsonb_build_object('overall', pr->'overall', 'minimum_band', pr->'minimum_band'), false, 's2117 rolled-back English positive');
  perform security.mapping_qualify_case_set_v1(pv, ver, 'english', evn, null, true, 's2117 rolled-back English must-be-empty');
  perform security.mapping_qualify_case_set_v1(epv, ever, 'entry', eev,
    jsonb_build_object('rows', jsonb_build_array((select jsonb_object_agg(kv.key, kv.value) from jsonb_each(rows_ok->0) kv where kv.key in ('country_code', 'qualification_name', 'min_grade')))),
    false, 's2117 rolled-back entry positive');
  perform security.mapping_qualify_case_set_v1(epv, ever, 'entry', enev, null, true, 's2117 rolled-back entry must-be-empty');

  -- (1) controls
  if security.mapping_case_verdict_v1(pv, ver, 'english', jb, ev)->'matched' is distinct from 'true'::jsonb then
    raise exception '(1) the English positive does not match: %', security.mapping_case_verdict_v1(pv, ver, 'english', jb, ev); end if;
  if security.mapping_case_verdict_v1(pv, ver, 'english', jb, evn)->'matched' is distinct from 'true'::jsonb then
    raise exception '(1) the English must-be-empty page with ielts null does not match: %', security.mapping_case_verdict_v1(pv, ver, 'english', jb, evn); end if;
  if security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, eev)->'matched' is distinct from 'true'::jsonb then
    raise exception '(1) the entry positive does not match: %', security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, eev); end if;
  if security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, enev)->'matched' is distinct from 'true'::jsonb then
    raise exception '(1) the entry valid empty form does not match: %', security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, enev); end if;
  begin
    perform pg_temp.s2117_set(ejb, enev, '{"ok": true, "proven": false, "reason": "s2117 no table matched the mapping"}');
    if security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, enev)->'matched' is distinct from 'true'::jsonb then
      raise exception '(1) the entry no-match answer does not match: %', security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, enev); end if;
    raise exception 's2117-undo';
  exception when raise_exception then if sqlerrm <> 's2117-undo' then raise; end if;
  end;

  -- (2) English wrong types
  n_ok := 0;
  foreach k in array array['[]', '[{"overall": 6.5}]', '"6.5"', 'missing'] loop
    begin
      perform pg_temp.s2117_set(jb, evn, case when k = 'missing' then o_en - 'ielts' else jsonb_set(o_en, '{ielts}', k::jsonb) end);
      got := security.mapping_case_verdict_v1(pv, ver, 'english', jb, evn);
      if not pg_temp.s2117_refused(got, 'malformed reader output: the IELTS answer is ') then raise exception '(2) the IELTS answer % on a must-be-empty page was not refused: %', k, got; end if;
      n_ok := n_ok + 1;
      raise exception 's2117-undo';
    exception when raise_exception then if sqlerrm <> 's2117-undo' then raise; end if;
    end;
  end loop;
  begin
    perform pg_temp.s2117_set(jb, ev, jsonb_set(o_ev, '{d74_proof,rows}', jsonb_build_object('english', pr)));
    got := security.mapping_case_verdict_v1(pv, ver, 'english', jb, ev);
    if not pg_temp.s2117_refused(got, 'malformed reader output: d74_proof is not an object with a rows array') then raise exception '(2) d74_proof.rows as an object was not refused: %', got; end if;
    n_ok := n_ok + 1;
    raise exception 's2117-undo';
  exception when raise_exception then if sqlerrm <> 's2117-undo' then raise; end if;
  end;
  if n_ok <> 5 then raise exception '(2) % of 5 English wrong types refused', n_ok; end if;

  -- (3) entry wrong types on the must-be-empty page, each from the reader's valid empty form
  n_ok := 0;
  muts := jsonb_build_array(
    jsonb_build_array('{"ok": true, "proven": false, "result": {"rows": {"min_grade": "75"}}}', 'malformed entry read: result.rows is not an array'),
    jsonb_build_array('{"ok": true, "proven": false, "result": {"rows": [], "qualification_rows": {"min_grade": "75"}}}', 'malformed entry read: result.qualification_rows is not an array'),
    jsonb_build_array('{"ok": true}', 'malformed entry read: proven is not a JSON boolean'),
    jsonb_build_array('{"ok": true, "proven": false}', 'malformed entry read: no result, and not the reader''s no-match answer'),
    jsonb_build_array('{"ok": true, "proven": false, "reason": " "}', 'malformed entry read: no result, and not the reader''s no-match answer'),
    jsonb_build_array('{"ok": true, "proven": true, "reason": "s2117"}', 'malformed entry read: no result, and not the reader''s no-match answer'),
    jsonb_build_array('{"ok": true, "proven": false, "result": []}', 'malformed entry read: result is not an object'),
    jsonb_build_array('{"ok": true, "proven": "false", "result": {"rows": []}}', 'malformed entry read: proven is not a JSON boolean'),
    jsonb_build_array('{"ok": true, "result": {"rows": []}}', 'malformed entry read: proven is not a JSON boolean'),
    jsonb_build_array('{"ok": true, "proven": true, "result": {"rows": []}}', 'malformed entry read: proven with no rows'));
  for s in select x from jsonb_array_elements(muts) x loop
    begin
      perform pg_temp.s2117_set(ejb, enev, (s->>0)::jsonb);
      got := security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, enev);
      if not pg_temp.s2117_refused(got, s->>1) then raise exception '(3) the entry output % on a must-be-empty page was not refused as expected: %', s->>0, got; end if;
      n_ok := n_ok + 1;
      raise exception 's2117-undo';
    exception when raise_exception then if sqlerrm <> 's2117-undo' then raise; end if;
    end;
  end loop;
  -- on the positive page
  foreach k in array array['rows', 'qualification_rows'] loop
    begin
      perform pg_temp.s2117_set(ejb, eev, jsonb_set(o_eev, array['result', k], jsonb_build_object('min_grade', '75')));
      got := security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, eev);
      if not pg_temp.s2117_refused(got, 'malformed entry read: result.' || k || ' is not an array') then raise exception '(3) % as an object on the positive page was not refused: %', k, got; end if;
      n_ok := n_ok + 1;
      raise exception 's2117-undo';
    exception when raise_exception then if sqlerrm <> 's2117-undo' then raise; end if;
    end;
  end loop;
  if n_ok <> 12 then raise exception '(3) % of 12 entry wrong types refused', n_ok; end if;

  -- (4) release 97 §3(c): the wrong row count is refused with matched JSON false and a reason
  begin
    perform security.mapping_qualify_case_set_v1(epv, ever, 'entry', eev,
      jsonb_build_object('rows', jsonb_build_array((select jsonb_object_agg(kv.key, kv.value) from jsonb_each(rows_ok->0) kv where kv.key in ('country_code', 'qualification_name', 'min_grade'))),
                         'row_count', jsonb_array_length(rows_ok) + 1), false, 's2117 rolled-back wrong row count');
    got := security.mapping_case_verdict_v1(epv, ever, 'entry', ejb, eev);
    if not pg_temp.s2117_refused(got, 'row count differs') then raise exception '(4) a different row count was not refused with a reason: %', got; end if;
    raise exception 's2117-undo';
  exception when raise_exception then if sqlerrm <> 's2117-undo' then raise; end if;
  end;

  -- (5) re-check: a wrong type after the qualification makes the switch-on refuse, and the active version is unchanged
  begin
    r := security.uni_adapter_mapping_qualify_cases_v1(pv, ver, jb, 's2117 rolled-back English qualification');
    if not coalesce(r->'modules_passed' ? 'english', false) then raise exception '(5) setup: English did not pass: %', r; end if;
    tgt := coalesce((r#>>'{saved,successor_version}')::int, ver);
    perform pg_temp.s2117_set(jb, evn, jsonb_set(o_en, '{ielts}', '[]'::jsonb));
    r := security.mapping_module_activate_service_v1(pv, 'english', tgt, 's2117 rolled-back recheck', 'coordination');
    if r->'activated' is distinct from 'false'::jsonb or coalesce(r->>'refused', '') not like 'CASE_RECHECK_FAILED: %' then raise exception '(5) the English wrong type was not refused on re-check: %', r; end if;
    if (select m.active_version from pipeline.mapping_module_state m where m.provider_id = pv and m.module = 'english') is distinct from prev then
      raise exception '(5) the refused English switch-on changed the active version'; end if;
    raise exception 's2117-undo';
  exception when raise_exception then if sqlerrm <> 's2117-undo' then raise; end if;
  end;
  begin
    r := security.uni_adapter_mapping_qualify_cases_v1(epv, ever, ejb, 's2117 rolled-back entry qualification');
    if not coalesce(r->'modules_passed' ? 'entry', false) or (r#>>'{modules,entry,matched}')::int <> 2 then raise exception '(5) setup: entry did not pass: %', r; end if;
    tgt := coalesce((r#>>'{saved,successor_version}')::int, ever);
    perform pg_temp.s2117_set(ejb, enev, '{"ok": true, "proven": false, "result": {"rows": {"min_grade": "75"}}}');
    r := security.mapping_module_activate_service_v1(epv, 'entry', tgt, 's2117 rolled-back recheck', 'coordination');
    if r->'activated' is distinct from 'false'::jsonb or coalesce(r->>'refused', '') not like 'CASE_RECHECK_FAILED: %' then raise exception '(5) the entry wrong type was not refused on re-check: %', r; end if;
    if (select m.active_version from pipeline.mapping_module_state m where m.provider_id = epv and m.module = 'entry') is distinct from eprev then
      raise exception '(5) the refused entry switch-on changed the active version'; end if;
    raise exception 's2117-undo';
  exception when raise_exception then if sqlerrm <> 's2117-undo' then raise; end if;
  end;

  raise exception 'CF-DBTEST-PASSED s2117: controls match; 5 English and 12 entry wrong types refused with matched false and a reason; the row-count refusal carries its reason; both re-checks refuse with the active version unchanged';
end $t$;
