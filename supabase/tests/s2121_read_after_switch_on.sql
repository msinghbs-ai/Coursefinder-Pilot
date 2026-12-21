-- CF-247 s2121 a held course page is read again when no read of its bytes used the switched-on configuration, and while a field is partly held
-- (COORD (S2-COORD) release 105 §1 B1, with release 104 §2; S3-Build QA HOLDs 21 Dec 14:47), rolled back. Shapes come from the live store, none
-- named:
--   (1) configuration by the job's own manifest, never by a timestamp: a fully held intakes page whose newest good read's job sent the switched-
--       on version (and its digest), no reader rule changed since:
--       (a) control: skipped (already_filled_skip);
--       (b) another version of the university is switched on: due (module_switched_on);
--       (c) a late result of the old version (its timestamp moved past the switch-on, bytes unchanged): still due;
--       (d) a fresh dispatch: a job whose manifest names the switched-on version with another digest: still due (digest change); with the
--           digest omitted: still due; with a malformed version and a wrong digest: still due (QA 15:31: positive proof only);
--       (e) the same with the switched-on version's own digest: skipped (the unchanged control);
--       (f) a composite: the manifest names another stored version with its own digest whose intakes block equals the switched-on one: skipped;
--           whose intakes block differs: due;
--       (g) rules: the read's field rule fingerprint no longer current: due; a rule retired after the read's job was submitted but before its
--           result arrived: due; the replacement read (its job submitted after the rule): skipped;
--       (h) the newest read from a superseded reader build: due; from the confirmed intended build: skipped;
--       (i) two reader versions of the same bytes, the matching read first, then a late success whose job sent another intakes block: due;
--           a later matching read: skipped (only the newest read is judged);
--   (2) printed terms with no date, matched by term and year against held dated rows (no date inferred): both terms held: skipped; a held row
--       with the printed label and year but no start date: due; one term missing: due (partly_held); inside the re-check window: not due;
--   (3) English component completeness: four printed IELTS bands with only reading held: due; all four held: skipped; the same course with
--       only another test active (no IELTS row): due.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare r0 timestamptz; c uuid; p uuid; ev uuid; jb uuid; act int; oth int; oth_sha text; r jsonb; yr int; t1 text; t2 text; nj uuid;
        ec uuid; eev uuid; ejb uuid; erec timestamptz; act_sha text; cv int; cv_sha text; fs text; jat timestamptz; t2id uuid; pte uuid; ielts uuid; z record;
begin
  update pipeline.platform_toolset_settings set value = '["fields_v1=intake"]'::jsonb where toolset_key = 'pipeline' and key = 'read.skip_filled_fields';
  update pipeline.platform_toolset_settings set value = to_jsonb(720) where toolset_key = 'pipeline' and key = 'read.partial_recheck_hours';
  yr := extract(year from (now() at time zone 'Australia/Melbourne'))::int;

  -- (1) a fully held intakes page whose newest good read used the switched-on version, at a university with another stored version
  for z in
    select g.course_id, cc.provider_id, g.evidence_id, rr.job_id, s.active_version, rr.recorded_at, (rr.output -> 'd74_proof' ->> 'year')::int pyear,
           rr.output -> 'd74_proof' -> 'field_shas' ->> 'intakes' fsha
      from pipeline.mapping_module_state s
      join catalogue.courses cc on cc.provider_id = s.provider_id and cc.lifecycle_status = 'active'
      join pipeline.coverage_course_pages g on g.course_id = cc.id and g.status = 'bound' and g.evidence_id is not null
      join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.entity_id = cc.id
      cross join lateral (select r.recorded_at, r.output, r.job_id, r.reader_build from pipeline.reader_job_results r
                           where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
                           order by r.recorded_at desc limit 1) rr
      join pipeline.reader_job_manifests m on m.job_id = rr.job_id
     where s.module = 'intakes' and s.active_version is not null
       and rr.reader_build = security.reader_build_intended_v1() ->> 'build'
       and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) a
                    where a ->> 'provider_id' = cc.provider_id::text and a ->> 'mapping_version' = s.active_version::text
                      and a ->> 'mapping_sha256' = (select encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') from pipeline.uni_adapter_mapping_versions v
                                                     where v.provider_id = cc.provider_id and v.version = s.active_version))
       and pg_input_is_valid(rr.output -> 'd74_proof' ->> 'year', 'integer') and rr.output -> 'd74_proof' -> 'field_shas' ->> 'intakes' is not null
       and rr.recorded_at < now() - interval '2 hours'
       and rr.recorded_at >= coalesce(security.engine_yearly_refresh_since_v1(), '-infinity'::timestamptz)
       and not exists (select 1 from pipeline.reader_rules x where x.provider_id = cc.provider_id
                         and greatest(x.created_at, coalesce(x.retired_at, x.created_at)) > (select j.created_at from pipeline.reader_jobs j where j.id = rr.job_id))
       and (select count(*) from catalogue.course_intakes x where x.course_id = cc.id and x.status = 'active' and nullif(btrim(x.intake_label), '') is not null
              and x.intake_year >= extract(year from (now() at time zone 'Australia/Melbourne'))::int) >= 2
     order by rr.recorded_at desc limit 40
  loop
    -- the read's own field rule fingerprint is current (QA 15:31), checked here, not in the scan
    if security.d74_current_shas_v1(z.provider_id, z.pyear) -> 'intakes' ? z.fsha and security.read_needed_v1(z.evidence_id, 'fields_v1') ->> 'decision' = 'already_filled_skip' then
      c := z.course_id; p := z.provider_id; ev := z.evidence_id; jb := z.job_id; act := z.active_version; r0 := z.recorded_at; exit;
    end if;
  end loop;
  if c is null then raise exception 'test setup: no fully held intakes page read under its switched-on version'; end if;

  -- (1a) control
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'already_filled_skip' then raise exception '(1a) a fully held page read under its switched-on version was not skipped: %', r; end if;
  -- (1b) another version switched on
  -- a fresh stored version whose intakes block differs (no read of these bytes ever used it)
  select coalesce(max(v.version), 0) + 1 into oth from pipeline.uni_adapter_mapping_versions v where v.provider_id = p;
  insert into pipeline.uni_adapter_mapping_versions select * from jsonb_populate_record(null::pipeline.uni_adapter_mapping_versions,
    (select to_jsonb(v) || jsonb_build_object('version', oth, 'state', 'qualified', 'mapping', v.mapping || jsonb_build_object('intake_block_re', 's2121 switched-on block'))
       from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version = act));
  select encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') into oth_sha from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version = oth;
  update pipeline.mapping_module_state set active_version = oth, updated_at = clock_timestamp() where provider_id = p and module = 'intakes';
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'module_switched_on' then
    raise exception '(1b) a page read under another version is not due: %', r; end if;
  -- (1c) a late result of the old version: its timestamp moves past the switch-on, the bytes are unchanged
  update pipeline.reader_job_results set recorded_at = clock_timestamp() + interval '1 minute'
   where job_id = jb and evidence_id = ev and route = 'fields_v1' and status = 'ok';
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'module_switched_on' then
    raise exception '(1c) a late result of the old version hid the read: %', r; end if;
  -- (1d) a fresh dispatch whose manifest names the switched-on version with another digest
  nj := gen_random_uuid();
  insert into pipeline.reader_jobs select * from jsonb_populate_record(null::pipeline.reader_jobs,
    (select to_jsonb(j) || jsonb_build_object('id', nj, 'created_at', clock_timestamp()) from pipeline.reader_jobs j where j.id = jb));
  insert into pipeline.reader_job_manifests select * from jsonb_populate_record(null::pipeline.reader_job_manifests,
    (select to_jsonb(m) || jsonb_build_object('job_id', nj, 'created_at', clock_timestamp(),
       'mappings', jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', oth, 'mapping_state', 'active', 'mapping_sha256', 's2121-other-digest')))
       from pipeline.reader_job_manifests m where m.job_id = jb));
  -- a result is kept once per evidence, route and reader version (the re-read replaces it): the fresh dispatch's result is the same row, now its
  update pipeline.reader_job_results set job_id = nj, recorded_at = clock_timestamp() + interval '2 minutes'
   where job_id = jb and evidence_id = ev and route = 'fields_v1' and status = 'ok';
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'module_switched_on' then
    raise exception '(1d) a read under another digest of the version counted as current: %', r; end if;
  update pipeline.reader_job_manifests set mappings = jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', oth, 'mapping_state', 'active')) where job_id = nj;
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'module_switched_on' then
    raise exception '(1d) a manifest with no digest counted as proof: %', r; end if;
  update pipeline.reader_job_manifests set mappings = jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', 'x' || oth, 'mapping_state', 'active', 'mapping_sha256', 's2121-wrong'))
   where job_id = nj;
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'module_switched_on' then
    raise exception '(1d) a malformed version with a wrong digest counted as proof: %', r; end if;
  -- (1e) the same dispatch with the switched-on version's own digest: the unchanged control is skipped
  update pipeline.reader_job_manifests
     set mappings = jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', oth, 'mapping_state', 'active', 'mapping_sha256', oth_sha))
   where job_id = nj;
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'already_filled_skip' then raise exception '(1e) a page read under the switched-on version and digest was not skipped: %', r; end if;

  -- (f) a composite: another stored version carrying the same intakes block (only its fee block differs), named with its own digest
  select coalesce(max(v.version), 0) + 1 into cv from pipeline.uni_adapter_mapping_versions v where v.provider_id = p;
  insert into pipeline.uni_adapter_mapping_versions select * from jsonb_populate_record(null::pipeline.uni_adapter_mapping_versions,
    (select to_jsonb(v) || jsonb_build_object('version', cv, 'state', 'draft', 'mapping', v.mapping || jsonb_build_object('fee', jsonb_build_object('s2121', 'composite')))
       from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version = oth));
  select encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') into cv_sha from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version = cv;
  update pipeline.reader_job_manifests set mappings = jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', cv, 'mapping_state', 'draft', 'mapping_sha256', cv_sha))
   where job_id = nj;
  if security.workflow_requalify_block_v1((select v.mapping from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version = oth), 'intakes') is not null then
    r := security.read_needed_v1(ev, 'fields_v1');
    if r ->> 'decision' is distinct from 'already_filled_skip' then raise exception '(1f) a composite carrying the same intakes block was not skipped: %', r; end if;
  end if;
  update pipeline.uni_adapter_mapping_versions set mapping = mapping || jsonb_build_object('intake_block_re', 's2121 other block') where provider_id = p and version = cv;
  select encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') into cv_sha from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version = cv;
  update pipeline.reader_job_manifests set mappings = jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', cv, 'mapping_state', 'draft', 'mapping_sha256', cv_sha))
   where job_id = nj;
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'module_switched_on' then
    raise exception '(1f) a composite with another intakes block counted as current: %', r; end if;
  update pipeline.reader_job_manifests
     set mappings = jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', oth, 'mapping_state', 'active', 'mapping_sha256', oth_sha))
   where job_id = nj;

  -- (g) rules: the read's own field fingerprint, then the job's submission time
  select output -> 'd74_proof' -> 'field_shas' ->> 'intakes' into fs from pipeline.reader_job_results where job_id = nj and evidence_id = ev and route = 'fields_v1';
  update pipeline.reader_job_results set output = jsonb_set(output, '{d74_proof,field_shas,intakes}', to_jsonb('s2121-stale-fingerprint'::text))
   where job_id = nj and evidence_id = ev and route = 'fields_v1';
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'rules_changed' then raise exception '(1g) a read under a stale field fingerprint is not due: %', r; end if;
  update pipeline.reader_job_results set output = jsonb_set(output, '{d74_proof,field_shas,intakes}', to_jsonb(fs))
   where job_id = nj and evidence_id = ev and route = 'fields_v1';
  -- submitted 10:00, a rule retired 10:01, the result recorded 10:02 (times relative to now)
  update pipeline.reader_jobs set created_at = clock_timestamp() - interval '3 minutes' where id = nj;
  select created_at into jat from pipeline.reader_jobs where id = nj;
  insert into pipeline.reader_rules overriding system value select * from jsonb_populate_record(null::pipeline.reader_rules,
    (select to_jsonb(x) || jsonb_build_object('id', (select max(y.id) + 1000000 from pipeline.reader_rules y), 'provider_id', p, 'scope', 'provider', 'state', 'retired',
                                                'created_at', jat + interval '1 minute', 'retired_at', jat + interval '1 minute')
       from pipeline.reader_rules x limit 1));
  update pipeline.reader_job_results set recorded_at = jat + interval '2 minutes' where job_id = nj and evidence_id = ev and route = 'fields_v1';
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'rules_changed' then
    raise exception '(1g) a rule retired after the job was submitted, before its result arrived, did not make the page due: %', r; end if;
  update pipeline.reader_jobs set created_at = jat + interval '90 seconds' where id = nj;
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'already_filled_skip' then raise exception '(1g) the replacement read after the rule change was not skipped: %', r; end if;

  -- (1h) the newest read from a superseded build: due; from the intended build: skipped (QA 16:22)
  update pipeline.reader_job_results set reader_build = 's2121-superseded-build' where job_id = nj and evidence_id = ev and route = 'fields_v1';
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'build_superseded' then raise exception '(1h) a read from a superseded build was not due: %', r; end if;
  update pipeline.reader_job_results set reader_build = security.reader_build_intended_v1() ->> 'build' where job_id = nj and evidence_id = ev and route = 'fields_v1';
  -- QA HOLD 21 Dec 16:50: while no build is confirmed (none_confirmed, setting_differs_from_confirmation), the fully held read is due, with and
  -- without a switched-on module; a confirmed match skips again
  declare st text; withmod boolean; cf bigint := (security.reader_build_intended_v1() ->> 'confirmation')::bigint; ib text := security.reader_build_intended_v1() ->> 'build';
  begin
    for withmod in select unnest(array[true, false]) loop
      for st in select unnest(array['none_confirmed', 'setting_differs_from_confirmation']) loop
        begin
          if not withmod then update pipeline.mapping_module_state set active_version = null where provider_id = p and module = 'intakes'; end if;
          if st = 'none_confirmed' then
            update pipeline.reader_build_confirmations set superseded_at = now() where superseded_at is null;
            update pipeline.platform_toolset_settings set value = to_jsonb(''::text) where toolset_key = 'pipeline' and key = 'cycle.intended_reader_build';
          else
            update pipeline.platform_toolset_settings set value = to_jsonb('s2121-other-build'::text) where toolset_key = 'pipeline' and key = 'cycle.intended_reader_build';
          end if;
          if security.reader_build_intended_v1() ->> 'state' is distinct from st then
            raise exception '(1h) test setup: the build state is not %: %', st, security.reader_build_intended_v1(); end if;
          r := security.read_needed_v1(ev, 'fields_v1');
          if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'build_unconfirmed' then
            raise exception '(1h) a read while the build is % (module switched on: %) was not due: %', st, withmod, r; end if;
          -- the confirmed match again: skipped
          update pipeline.reader_build_confirmations set superseded_at = null where id = cf;
          update pipeline.platform_toolset_settings set value = to_jsonb(ib) where toolset_key = 'pipeline' and key = 'cycle.intended_reader_build';
          r := security.read_needed_v1(ev, 'fields_v1');
          if r ->> 'decision' is distinct from 'already_filled_skip' then
            raise exception '(1h) the confirmed matching build (module switched on: %) was not skipped after %: %', withmod, st, r; end if;
          raise exception 's2121-undo';
        exception when raise_exception then if sqlerrm <> 's2121-undo' then raise; end if;
        end;
      end loop;
    end loop;
  end;

  -- (1i) two reader versions of the same bytes: the matching read first, then a late success whose job sent another intakes block: due; a later
  -- matching read: skipped (only the newest read is judged)
  declare j2 uuid := gen_random_uuid(); j3 uuid := gen_random_uuid();
  begin
    insert into pipeline.reader_jobs select * from jsonb_populate_record(null::pipeline.reader_jobs,
      (select to_jsonb(j) || jsonb_build_object('id', j2, 'created_at', clock_timestamp()) from pipeline.reader_jobs j where j.id = nj));
    insert into pipeline.reader_job_manifests select * from jsonb_populate_record(null::pipeline.reader_job_manifests,
      (select to_jsonb(m) || jsonb_build_object('job_id', j2, 'created_at', clock_timestamp(),
         'mappings', jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', cv, 'mapping_state', 'draft', 'mapping_sha256', cv_sha)))
         from pipeline.reader_job_manifests m where m.job_id = nj));
    insert into pipeline.reader_job_results select * from jsonb_populate_record(null::pipeline.reader_job_results,
      (select to_jsonb(x) || jsonb_build_object('job_id', j2, 'reader_version', x.reader_version || '-s2121-late', 'recorded_at', clock_timestamp() + interval '5 minutes')
         from pipeline.reader_job_results x where x.job_id = nj and x.evidence_id = ev and x.route = 'fields_v1'));
    r := security.read_needed_v1(ev, 'fields_v1');
    if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'module_switched_on' then
      raise exception '(1i) a late read with another field block did not make the page due: %', r; end if;
    insert into pipeline.reader_jobs select * from jsonb_populate_record(null::pipeline.reader_jobs,
      (select to_jsonb(j) || jsonb_build_object('id', j3, 'created_at', clock_timestamp() + interval '6 minutes') from pipeline.reader_jobs j where j.id = nj));
    insert into pipeline.reader_job_manifests select * from jsonb_populate_record(null::pipeline.reader_job_manifests,
      (select to_jsonb(m) || jsonb_build_object('job_id', j3, 'created_at', clock_timestamp()) from pipeline.reader_job_manifests m where m.job_id = nj));
    insert into pipeline.reader_job_results select * from jsonb_populate_record(null::pipeline.reader_job_results,
      (select to_jsonb(x) || jsonb_build_object('job_id', j3, 'reader_version', x.reader_version || '-s2121-later', 'recorded_at', clock_timestamp() + interval '6 minutes')
         from pipeline.reader_job_results x where x.job_id = nj and x.evidence_id = ev and x.route = 'fields_v1'));
    r := security.read_needed_v1(ev, 'fields_v1');
    if r ->> 'decision' is distinct from 'already_filled_skip' then raise exception '(1i) a later matching read was not skipped: %', r; end if;
    delete from pipeline.reader_job_results where job_id in (j2, j3);
  end;

  -- (2) printed terms with no date, against held rows (no date inferred); the newest read is made older than the 1-hour window
  update pipeline.reader_job_results set recorded_at = r0 where job_id = nj and evidence_id = ev;
  select min(x.intake_label), max(x.intake_label) into t1, t2 from catalogue.course_intakes x
   where x.course_id = c and x.status = 'active' and x.intake_year >= yr and nullif(btrim(x.intake_label), '') is not null;
  update pipeline.reader_job_results
     set output = jsonb_set(output, '{intakes}', jsonb_build_array(
           (select jsonb_build_object('kind', 'session', 'date', null, 'year', x.intake_year, 'period', ' ' || upper(x.intake_label) || ' ', 'quote', x.intake_label)
              from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.intake_year >= yr and x.intake_label = t1 limit 1),
           (select jsonb_build_object('kind', 'session', 'date', null, 'year', x.intake_year, 'period', x.intake_label, 'quote', x.intake_label)
              from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.intake_year >= yr and x.intake_label = t2 limit 1)))
   where job_id = nj and evidence_id = ev;
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'read.partial_recheck_hours';
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'already_filled_skip' then raise exception '(2) both printed undated terms are held but the page was due: %', r; end if;
  select x.id into t2id from catalogue.course_intakes x where x.course_id = c and x.status = 'active' and x.intake_year >= yr and x.intake_label = t2 limit 1;
  update catalogue.course_intakes set start_date = null where id = t2id;
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'partly_held' then
    raise exception '(2) a held row with the printed label and year but no start date counted as held: %', r; end if;
  if (select start_date from catalogue.course_intakes where id = t2id) is not null then raise exception '(2) a date was inferred for the undated row'; end if;
  update pipeline.reader_job_results
     set output = jsonb_set(output, '{intakes}', (output -> 'intakes') || jsonb_build_array(jsonb_build_object('kind', 'session', 'date', null, 'year', yr + 1,
                    'period', 's2121 term not held', 'quote', 's2121 term not held')))
   where job_id = nj and evidence_id = ev;
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'partly_held' then
    raise exception '(2) a printed undated term that is not held is not due: %', r; end if;
  if exists (select 1 from catalogue.course_intakes x where x.course_id = c and x.intake_label = 's2121 term not held') then
    raise exception '(2) a date was inferred for an undated term'; end if;
  update pipeline.platform_toolset_settings set value = to_jsonb(720) where toolset_key = 'pipeline' and key = 'read.partial_recheck_hours';
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'already_filled_skip' then raise exception '(2) a partly held page was due inside the re-check window: %', r; end if;

  -- (3) English: four printed IELTS bands, only reading held, at a university with no switched-on English module and no reader rules
  select x.course_id, x.evidence_id, rr.job_id, rr.recorded_at into ec, eev, ejb, erec
    from catalogue.course_english_requirements x
    join ref.english_tests t on t.id = x.english_test_id and t.code = 'IELTS'
    join catalogue.courses cc on cc.id = x.course_id
    join pipeline.evidence_artifacts e on e.id = x.evidence_id
    cross join lateral (select r.job_id, r.recorded_at, r.output, r.reader_build from pipeline.reader_job_results r
                         where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
                         order by r.recorded_at desc limit 1) rr
   where x.status = 'active' and x.overall_score is not null and rr.recorded_at < now() - interval '2 hours'
     and rr.reader_build = security.reader_build_intended_v1() ->> 'build'
     and rr.output -> 'd74_proof' -> 'field_shas' ->> 'english' is null
     and not exists (select 1 from pipeline.mapping_module_state s where s.provider_id = cc.provider_id and s.module = 'english' and s.active_version is not null)
     and not exists (select 1 from pipeline.reader_rules q where q.provider_id = cc.provider_id)
     and (select count(*) from catalogue.course_english_requirements y join ref.english_tests t2 on t2.id = y.english_test_id and t2.code = 'IELTS'
           where y.course_id = x.course_id and y.status = 'active') = 1
   limit 1;
  if ec is null then raise exception 'test setup: no held IELTS row on a page read before'; end if;
  update pipeline.reader_job_results
     set output = jsonb_set(coalesce(output, '{}'::jsonb), '{ielts}', jsonb_build_object('overall', 6.5, 'bands', jsonb_build_object('reading', 6, 'writing', 6, 'speaking', 6, 'listening', 6), 'quote', 's2121'))
   where job_id = ejb and evidence_id = eev and route = 'fields_v1' and status = 'ok' and recorded_at = erec;
  update catalogue.course_english_requirements y set component_scores = '{"reading": 6}'::jsonb
    from ref.english_tests t where t.id = y.english_test_id and t.code = 'IELTS' and y.course_id = ec and y.status = 'active';
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'read.partial_recheck_hours';
  r := security.read_due_v1(ec, eev, 'fields_v1', 'english');
  if r ->> 'due' is distinct from 'true' or r ->> 'why' is distinct from 'partly_held' then raise exception '(3) four printed bands with only reading held is not due: %', r; end if;
  update catalogue.course_english_requirements y set component_scores = '{"reading": 6, "writing": 6, "speaking": 6, "listening": 6}'::jsonb
    from ref.english_tests t where t.id = y.english_test_id and t.code = 'IELTS' and y.course_id = ec and y.status = 'active';
  r := security.read_due_v1(ec, eev, 'fields_v1', 'english');
  if r ->> 'due' is distinct from 'false' then raise exception '(3) all printed bands held is still due: %', r; end if;
  -- the same course with another test alone: the printed IELTS bands are not held
  select t.id into ielts from ref.english_tests t where t.code = 'IELTS';
  select t.id into pte from ref.english_tests t where t.code <> 'IELTS' order by (t.code = 'PTE') desc, t.code limit 1;
  update catalogue.course_english_requirements y set english_test_id = pte where y.course_id = ec and y.status = 'active' and y.english_test_id = ielts;
  r := security.read_due_v1(ec, eev, 'fields_v1', 'english');
  if r ->> 'due' is distinct from 'true' or r ->> 'why' is distinct from 'partly_held' then raise exception '(3) printed IELTS bands with only another test held is not due: %', r; end if;

  raise exception 'CF-DBTEST-PASSED s2121 (intakes page %, versions % then %; English page %)', ev, act, oth, eev;
end $t$;
