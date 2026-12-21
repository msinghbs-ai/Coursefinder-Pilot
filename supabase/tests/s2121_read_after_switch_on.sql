-- CF-247 s2121 a held course page is read again when no read of its bytes used the switched-on configuration, and while a field is partly held
-- (COORD (S2-COORD) release 105 §1 B1, with release 104 §2; S3-Build QA HOLDs 21 Dec 14:47), rolled back. Shapes come from the live store, none
-- named:
--   (1) configuration by the job's own manifest, never by a timestamp: a fully held intakes page whose newest good read's job sent the switched-
--       on version (and its digest), no reader rule changed since:
--       (a) control: skipped (already_filled_skip);
--       (b) another version of the university is switched on: due (module_switched_on);
--       (c) a late result of the old version (its timestamp moved past the switch-on, bytes unchanged): still due;
--       (d) a fresh dispatch: a job whose manifest names the switched-on version with another digest: still due (digest change);
--       (e) the same with the switched-on version's own digest: skipped (the unchanged control);
--   (2) printed terms with no date, matched by term and year against held rows (no date inferred): both terms held: skipped; one term
--       missing: due (partly_held); inside the re-check window: not due;
--   (3) English component completeness: four printed IELTS bands with only reading held: due; all four held: skipped.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare r0 timestamptz; c uuid; p uuid; ev uuid; jb uuid; act int; oth int; oth_sha text; r jsonb; yr int; t1 text; t2 text; nj uuid;
        ec uuid; eev uuid; ejb uuid; erec timestamptz;
begin
  update pipeline.platform_toolset_settings set value = '["fields_v1=intake"]'::jsonb where toolset_key = 'pipeline' and key = 'read.skip_filled_fields';
  update pipeline.platform_toolset_settings set value = to_jsonb(720) where toolset_key = 'pipeline' and key = 'read.partial_recheck_hours';
  yr := extract(year from (now() at time zone 'Australia/Melbourne'))::int;

  -- (1) a fully held intakes page whose newest good read used the switched-on version, at a university with another stored version
  select z.course_id, z.provider_id, z.evidence_id, z.job_id, z.active_version, z.recorded_at into c, p, ev, jb, act, r0 from (
    select g.course_id, cc.provider_id, g.evidence_id, rr.job_id, s.active_version, rr.recorded_at
      from pipeline.mapping_module_state s
      join catalogue.courses cc on cc.provider_id = s.provider_id and cc.lifecycle_status = 'active'
      join pipeline.coverage_course_pages g on g.course_id = cc.id and g.status = 'bound' and g.evidence_id is not null
      join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.entity_id = cc.id
      cross join lateral (select r.recorded_at, r.output, r.job_id from pipeline.reader_job_results r
                           where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
                           order by r.recorded_at desc limit 1) rr
      join pipeline.reader_job_manifests m on m.job_id = rr.job_id
     where s.module = 'intakes' and s.active_version is not null
       and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) a
                    where a ->> 'provider_id' = cc.provider_id::text and a ->> 'mapping_version' = s.active_version::text)
       and exists (select 1 from pipeline.uni_adapter_mapping_versions v where v.provider_id = cc.provider_id and v.version <> s.active_version)
       and rr.recorded_at < now() - interval '2 hours'
       and rr.recorded_at >= coalesce(security.engine_yearly_refresh_since_v1(), '-infinity'::timestamptz)
       and not exists (select 1 from pipeline.reader_rules x where x.provider_id = cc.provider_id and greatest(x.created_at, coalesce(x.retired_at, x.created_at)) > rr.recorded_at)
       and (select count(*) from catalogue.course_intakes x where x.course_id = cc.id and x.status = 'active' and nullif(btrim(x.intake_label), '') is not null
              and x.intake_year >= extract(year from (now() at time zone 'Australia/Melbourne'))::int) >= 2
       and security.read_needed_v1(e.id, 'fields_v1') ->> 'decision' = 'already_filled_skip'
     order by rr.recorded_at desc limit 1) z;
  if c is null then raise exception 'test setup: no fully held intakes page read under its switched-on version'; end if;

  -- (1a) control
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'already_filled_skip' then raise exception '(1a) a fully held page read under its switched-on version was not skipped: %', r; end if;
  -- (1b) another version switched on
  select v.version, encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') into oth, oth_sha
    from pipeline.uni_adapter_mapping_versions v where v.provider_id = p and v.version <> act order by v.version desc limit 1;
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
  insert into pipeline.reader_job_results select * from jsonb_populate_record(null::pipeline.reader_job_results,
    (select to_jsonb(x) || jsonb_build_object('job_id', nj, 'recorded_at', clock_timestamp() + interval '2 minutes')
       from pipeline.reader_job_results x where x.job_id = jb and x.evidence_id = ev and x.route = 'fields_v1' and x.status = 'ok' limit 1));
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'module_switched_on' then
    raise exception '(1d) a read under another digest of the version counted as current: %', r; end if;
  -- (1e) the same dispatch with the switched-on version's own digest: the unchanged control is skipped
  update pipeline.reader_job_manifests
     set mappings = jsonb_build_array(jsonb_build_object('provider_id', p, 'mapping_version', oth, 'mapping_state', 'active', 'mapping_sha256', oth_sha))
   where job_id = nj;
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'already_filled_skip' then raise exception '(1e) a page read under the switched-on version and digest was not skipped: %', r; end if;

  -- (2) printed terms with no date, against held rows (no date inferred); the newest read is made older than the 1-hour window
  update pipeline.reader_job_results set recorded_at = r0 where job_id = nj and evidence_id = ev;
  update pipeline.reader_job_results set recorded_at = r0 - interval '1 minute' where job_id = jb and evidence_id = ev and route = 'fields_v1' and status = 'ok';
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
    cross join lateral (select r.job_id, r.recorded_at from pipeline.reader_job_results r
                         where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
                         order by r.recorded_at desc limit 1) rr
   where x.status = 'active' and x.overall_score is not null and rr.recorded_at < now() - interval '2 hours'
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

  raise exception 'CF-DBTEST-PASSED s2121 (intakes page %, versions % then %; English page %)', ev, act, oth, eev;
end $t$;
