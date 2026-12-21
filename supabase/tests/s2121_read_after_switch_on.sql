-- CF-247 s2121 a held course page is read again after its module's switch-on and while a field is partly held (COORD (S2-COORD) release 105
-- §1 B1, with release 104 §2), rolled back. The shapes are taken from the live store, none named:
--   (1) a course whose university has an active intakes module switched on before the page's last good read of the same bytes (2 hours to 25
--       days old, after the yearly refresh), no reader rule changed since, an active dated intake row for the reporting year, and every future
--       dated intake its reading prints held. With the read gate's route listing intake only:
--       (a) control: the page is skipped (already_filled_skip);
--       (b) the module is switched on now: the page is due (reread_due, module_switched_on);
--       (c) the module's switch-on put back before the read: skipped again (a module with no change);
--       (d) one printed date no longer held: due (partly_held) when the partial re-check is 1 hour; skipped when it is 720 hours.
--   (2) English: a course whose reading prints IELTS bands while its active row holds an overall score with no components: due (partly_held);
--       once the row holds components, not due.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c uuid; p uuid; ev uuid; last_ok timestamptz; outp jsonb; sw timestamptz; r jsonb; d date; ok boolean;
        ec uuid; eev uuid;
begin
  select z.course_id, z.provider_id, z.evidence_id, z.recorded_at, z.output into c, p, ev, last_ok, outp from (
    select g.course_id, cc.provider_id, g.evidence_id, rr.recorded_at, rr.output
      from pipeline.mapping_module_state s
      join catalogue.courses cc on cc.provider_id = s.provider_id and cc.lifecycle_status = 'active'
      join pipeline.coverage_course_pages g on g.course_id = cc.id and g.status = 'bound' and g.evidence_id is not null
      join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.entity_id = cc.id
      cross join lateral (select r.recorded_at, r.output from pipeline.reader_job_results r
                           where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
                           order by r.recorded_at desc limit 1) rr
     where s.module = 'intakes' and s.active_version is not null and s.updated_at < rr.recorded_at
       and rr.recorded_at < now() - interval '2 hours' and rr.recorded_at > now() - interval '25 days'  -- fixed: fixture window inside both re-check settings used below
       and rr.recorded_at >= coalesce(security.engine_yearly_refresh_since_v1(), '-infinity'::timestamptz)
       and not exists (select 1 from pipeline.reader_rules x where x.provider_id = cc.provider_id and greatest(x.created_at, coalesce(x.retired_at, x.created_at)) > rr.recorded_at)
       and exists (select 1 from catalogue.course_intakes x where x.course_id = cc.id and x.status = 'active' and x.start_date is not null
                     and x.intake_year = extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int)
       and exists (select 1 from jsonb_array_elements(case when jsonb_typeof(rr.output -> 'intakes') = 'array' then rr.output -> 'intakes' else '[]'::jsonb end) i
                    where i ->> 'kind' = 'dated' and pg_input_is_valid(i ->> 'date', 'date') and (i ->> 'date')::date >= current_date)
       and not exists (select 1 from jsonb_array_elements(case when jsonb_typeof(rr.output -> 'intakes') = 'array' then rr.output -> 'intakes' else '[]'::jsonb end) i
                        where i ->> 'kind' = 'dated' and pg_input_is_valid(i ->> 'date', 'date') and (i ->> 'date')::date >= current_date
                          and not exists (select 1 from catalogue.course_intakes x where x.course_id = cc.id and x.status = 'active' and x.start_date = (i ->> 'date')::date))
     order by rr.recorded_at desc limit 1) z;
  if c is null then raise exception 'test setup: no held course page read after its intakes module''s switch-on'; end if;
  select s.updated_at into sw from pipeline.mapping_module_state s where s.provider_id = p and s.module = 'intakes';
  update pipeline.platform_toolset_settings set value = '["fields_v1=intake"]'::jsonb where toolset_key = 'pipeline' and key = 'read.skip_filled_fields';
  update pipeline.platform_toolset_settings set value = to_jsonb(720) where toolset_key = 'pipeline' and key = 'read.partial_recheck_hours';

  -- (1a) control
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'already_filled_skip' then raise exception '(1a) a fully held page read after its switch-on was not skipped: %', r; end if;
  -- (1b) switched on now
  update pipeline.mapping_module_state set updated_at = clock_timestamp() where provider_id = p and module = 'intakes';
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'module_switched_on' then
    raise exception '(1b) a page read before its module''s switch-on is not due: %', r; end if;
  -- (1c) no change since the read
  update pipeline.mapping_module_state set updated_at = sw where provider_id = p and module = 'intakes';
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'already_filled_skip' then raise exception '(1c) a module with no change since the read made the page due: %', r; end if;
  -- (1d) one printed date no longer held
  select (i ->> 'date')::date into d from jsonb_array_elements(outp -> 'intakes') i
   where i ->> 'kind' = 'dated' and pg_input_is_valid(i ->> 'date', 'date') and (i ->> 'date')::date >= current_date order by 1 limit 1;
  update catalogue.course_intakes set start_date = start_date + 1 where course_id = c and status = 'active' and start_date = d;
  if security.read_due_v1(c, ev, 'fields_v1', 'intake') ->> 'due' is distinct from 'false' then
    raise exception '(1d) a partly held page was due inside the re-check window: %', security.read_due_v1(c, ev, 'fields_v1', 'intake'); end if;
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'read.partial_recheck_hours';
  r := security.read_needed_v1(ev, 'fields_v1');
  if r ->> 'decision' is distinct from 'reread_due' or r ->> 'why' is distinct from 'partly_held' then
    raise exception '(1d) a page that prints a date not held is not due: %', r; end if;

  -- (2) English components
  select x.course_id, x.evidence_id into ec, eev from catalogue.course_english_requirements x
    join pipeline.evidence_artifacts e on e.id = x.evidence_id
   where x.status = 'active' and x.overall_score is not null and (x.component_scores is null or x.component_scores = '{}'::jsonb)
     and exists (select 1 from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok'
                   and r.evidence_sha256 = e.content_hash and r.recorded_at < now() - interval '2 hours'
                   and jsonb_typeof(r.output -> 'ielts' -> 'bands') = 'object' and r.output -> 'ielts' -> 'bands' <> '{}'::jsonb
                   and r.recorded_at = (select max(r2.recorded_at) from pipeline.reader_job_results r2 where r2.evidence_id = e.id and r2.route = 'fields_v1'
                                         and r2.status = 'ok' and r2.evidence_sha256 = e.content_hash))
     and not exists (select 1 from pipeline.reader_rules rr join catalogue.courses cc on cc.provider_id = rr.provider_id where cc.id = x.course_id)
   limit 1;
  if ec is null then raise exception 'test setup: no English row without components on a page that prints bands'; end if;
  r := security.read_due_v1(ec, eev, 'fields_v1', 'english');
  if r ->> 'due' is distinct from 'true' or r ->> 'why' is distinct from 'partly_held' then raise exception '(2) an English row without the printed components is not due: %', r; end if;
  update catalogue.course_english_requirements set component_scores = '{"reading": 1}'::jsonb
   where course_id = ec and status = 'active' and overall_score is not null and (component_scores is null or component_scores = '{}'::jsonb);
  r := security.read_due_v1(ec, eev, 'fields_v1', 'english');
  if r ->> 'due' is distinct from 'false' then raise exception '(2) an English row with components is still due: %', r; end if;

  raise exception 'CF-DBTEST-PASSED s2121 (intakes page %, module switched on %, read %; English page %)', ev, sw, last_ok, eev;
end $t$;
