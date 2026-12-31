-- Guards: CF-247 s2364 Outcome-RecordWithRead (COORD-S1 release 650; S2-BUILD-FINISH-V743 §4b item 4; S1-Acceptance HOLD 19:13 (a) to (d)).
-- Run after its own migration, then rolled back. No university, course or field value is written here: one real signed reading is picked at run time,
-- and its stored output, the module's version and its page text are set case by case inside the rolled-back transaction (placeholder text only).
--   (a) "no pattern" (no_fee_pattern) on a page that prints an amount: evidence_pending, setting_needed; never a negative;
--   (b) no_match read with another version than the module's switched-on one: evidence_pending;
--   (c) no_match with the switched-on version, but the page text carries an amount marker: evidence_pending, amount_printed;
--   (N) no_match, switched-on version, no target year, whole page text with no amount marker: not_on_this_page, on that copy and its bytes;
--   (Y) the same reading made for another year than the reporting year: evidence_pending;
--   (S) starts are never a negative (no start-word rule yet): setting_needed:start_markers;
--   (E) English is never a negative; (D) a person's decision stands and a value does not resolve it; (V) a value read resolves the open row;
--   (F) the finish step calls the record for fields_v1 only; another route is answered not_a_fields_read; a signed-in user cannot call it.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_job uuid; v_ev uuid; v_course uuid; v_prov uuid; v_sha text; v_ver text; v_mod int; v_other uuid; o jsonb; a pipeline.course_field_absence;
        v_marker text; v_out jsonb;
begin
  -- one signed fields_v1 reading of a bound, proved copy that also has a whole signed page-text reading on the same bytes
  with j as materialized (select j.id, j.finished_at from pipeline.reader_jobs j
                           where j.route = 'fields_v1' and j.state = 'done' and j.finished_at > now() - interval '7 days'  -- fixed: test search window
                           order by j.finished_at desc limit 200)
  select x.job_id, x.evidence_id, g.course_id, g.provider_id, x.evidence_sha256, x.reader_version into v_job, v_ev, v_course, v_prov, v_sha, v_ver
    from j
    join pipeline.reader_job_items i on i.job_id = j.id and i.status = 'ok'
    join pipeline.reader_job_item_results x on x.job_id = i.job_id and x.evidence_id = i.evidence_id and x.status = 'ok'
    join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound' and g.identity_basis is not null
    join pipeline.evidence_artifacts e on e.id = x.evidence_id and e.content_hash = x.evidence_sha256
    join pipeline.reader_job_manifests m on m.job_id = x.job_id and 'fees' = any (m.domains) and 'english' = any (m.domains)
   where exists (select 1 from pipeline.reader_job_results t where t.evidence_id = x.evidence_id and t.route = 'page_text_v1' and t.status = 'ok'
                    and t.evidence_sha256 = x.evidence_sha256 and coalesce((t.output ->> 'text_truncated')::boolean, true) = false)
   order by j.finished_at desc limit 1;
  if v_job is null then raise exception 's2364 setup: no signed reading with a whole page text'; end if;
  select (e ->> 'mapping_version')::int into v_mod from pipeline.reader_job_manifests m, jsonb_array_elements(m.mappings) e
   where m.job_id = v_job and e ->> 'provider_id' = v_prov::text;
  if v_mod is null then raise exception 's2364 setup: the manifest names no version for the university'; end if;
  select rr.value ->> 0 into v_marker from pipeline.reader_rules rr
   where rr.field = 'fees' and rr.rule_key = 'schedule_amount_marker_patterns' and rr.state = 'active' and rr.retired_at is null and rr.provider_id is null limit 1;
  if v_marker is null then raise exception 's2364 setup: no global amount marker is set'; end if;
  -- the job holds only this copy; the fee module is switched on at the version the job read; the course has no open rows
  delete from pipeline.reader_job_items where job_id = v_job and evidence_id <> v_ev;
  delete from pipeline.course_field_absence where course_id = v_course;
  update pipeline.reader_job_manifests set fee_year = security.d74_reporting_year_v1() where job_id = v_job;
  insert into pipeline.mapping_module_state (provider_id, module, active_version, updated_at) values (v_prov, 'fees', v_mod, now())
  on conflict (provider_id, module) do update set active_version = v_mod;
  select output into v_out from pipeline.reader_job_results where evidence_id = v_ev and route = 'fields_v1' and reader_version = v_ver;
  v_out := jsonb_set(jsonb_set(v_out, '{international_view}', 'true'), '{year_presence,fees_absent}', 'true', true) - 'ielts';
  update pipeline.reader_job_results set output = jsonb_set(output, '{text}', to_jsonb('Tuition fee $12,345 per year'::text))
   where evidence_id = v_ev and route = 'page_text_v1' and evidence_sha256 = v_sha;
  if not ('Tuition fee $12,345 per year' ~ v_marker) then raise exception 's2364 setup: the placeholder amount does not match the marker'; end if;

  -- (a)
  update pipeline.reader_job_results set output = jsonb_set(v_out, '{fee_status}', '"no_fee_pattern"') where evidence_id = v_ev and route = 'fields_v1' and reader_version = v_ver;
  o := security.reader_job_outcomes_record_v1(v_job);
  select * into a from pipeline.course_field_absence where course_id = v_course and field = 'fees';
  if a.absence_class is distinct from 'evidence_pending' or a.reason not like '%setting_needed:no_fee_pattern%' then
    raise exception 's2364 (a): no pattern gave % (%)', a.absence_class, a.reason; end if;

  -- (b)
  update pipeline.reader_job_results set output = jsonb_set(v_out, '{fee_status}', '"no_match"') where evidence_id = v_ev and route = 'fields_v1' and reader_version = v_ver;
  update pipeline.mapping_module_state set active_version = v_mod + 1 where provider_id = v_prov and module = 'fees';
  o := security.reader_job_outcomes_record_v1(v_job);
  select * into a from pipeline.course_field_absence where course_id = v_course and field = 'fees';
  if a.absence_class is distinct from 'evidence_pending' or a.reason not like '%read_with_version_%' then
    raise exception 's2364 (b): another version gave % (%)', a.absence_class, a.reason; end if;
  update pipeline.mapping_module_state set active_version = v_mod where provider_id = v_prov and module = 'fees';

  -- (c)
  o := security.reader_job_outcomes_record_v1(v_job);
  select * into a from pipeline.course_field_absence where course_id = v_course and field = 'fees';
  if a.absence_class is distinct from 'evidence_pending' or a.reason not like '%amount_printed%' then
    raise exception 's2364 (c): a printed amount gave % (%)', a.absence_class, a.reason; end if;

  -- (N)
  update pipeline.reader_job_results set output = jsonb_set(output, '{text}', to_jsonb('Course overview. Study with us.'::text))
   where evidence_id = v_ev and route = 'page_text_v1' and evidence_sha256 = v_sha;
  if 'Course overview. Study with us.' ~ v_marker then raise exception 's2364 setup: the plain text matches the marker'; end if;
  o := security.reader_job_outcomes_record_v1(v_job);
  select * into a from pipeline.course_field_absence where course_id = v_course and field = 'fees';
  if a.absence_class is distinct from 'not_on_this_page' or a.evidence_id is distinct from v_ev or a.content_hash is distinct from v_sha then
    raise exception 's2364 (N): nothing printed gave % (%)', a.absence_class, a.reason; end if;

  -- (Y)
  update pipeline.reader_job_manifests set fee_year = security.d74_reporting_year_v1() + 1 where job_id = v_job;
  o := security.reader_job_outcomes_record_v1(v_job);
  select * into a from pipeline.course_field_absence where course_id = v_course and field = 'fees';
  if a.absence_class is distinct from 'evidence_pending' or a.reason not like '%read_for_year_%' then
    raise exception 's2364 (Y): another year gave % (%)', a.absence_class, a.reason; end if;
  update pipeline.reader_job_manifests set fee_year = security.d74_reporting_year_v1() where job_id = v_job;

  -- (S)
  update pipeline.reader_job_results set output = jsonb_set(jsonb_set(v_out, '{fee_status}', '"no_match"'), '{intake_status}', '"no_match"')
         || jsonb_build_object('year_presence', (v_out -> 'year_presence') || '{"intakes_absent": true}'::jsonb)
   where evidence_id = v_ev and route = 'fields_v1' and reader_version = v_ver;
  insert into pipeline.mapping_module_state (provider_id, module, active_version, updated_at) values (v_prov, 'intakes', v_mod, now())
  on conflict (provider_id, module) do update set active_version = v_mod;
  o := security.reader_job_outcomes_record_v1(v_job);
  select * into a from pipeline.course_field_absence where course_id = v_course and field = 'intakes';
  if a.absence_class is distinct from 'evidence_pending' or a.reason not like '%setting_needed:start_markers%' then
    raise exception 's2364 (S): a start gave % (%)', a.absence_class, a.reason; end if;

  -- (E)
  if exists (select 1 from pipeline.course_field_absence where course_id = v_course and field = 'english' and absence_class = 'not_on_this_page') then
    raise exception 's2364 (E): English became a negative'; end if;

  -- (D)
  update pipeline.course_field_absence set absence_class = 'not_offered_year', reason = 's2364 test: a decision' where course_id = v_course and field = 'fees';
  update pipeline.reader_job_results set output = jsonb_set(v_out, '{fee_status}', '"read"') where evidence_id = v_ev and route = 'fields_v1' and reader_version = v_ver;
  o := security.reader_job_outcomes_record_v1(v_job);
  if (o ->> 'kept')::int < 1 or not exists (select 1 from pipeline.course_field_absence where course_id = v_course and field = 'fees'
                                               and absence_class = 'not_offered_year' and resolved_at is null) then
    raise exception 's2364 (D): the decision did not stand: %', o; end if;

  -- (V)
  update pipeline.course_field_absence set absence_class = 'evidence_pending', reason = 'reader job x: test' where course_id = v_course and field = 'fees';
  o := security.reader_job_outcomes_record_v1(v_job);
  if exists (select 1 from pipeline.course_field_absence where course_id = v_course and field = 'fees' and resolved_at is null) then
    raise exception 's2364 (V): a value left the row open: %', o; end if;

  -- (F)
  if strpos(pg_get_functiondef('public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)'::regprocedure), 'if j.route = ''fields_v1'' then') = 0 then
    raise exception 's2364 (F): the finish step does not call the record for fields_v1'; end if;
  select id into v_other from pipeline.reader_jobs where route <> 'fields_v1' and state = 'done' limit 1;
  if v_other is not null and security.reader_job_outcomes_record_v1(v_other) ->> 'why' is distinct from 'not_a_fields_read' then
    raise exception 's2364 (F): another route was recorded'; end if;
  if has_function_privilege('authenticated', 'security.reader_job_outcomes_record_v1(uuid)', 'execute') then raise exception 's2364 (F): open to signed-in users'; end if;

  raise exception 'CF-DBTEST-PASSED s2364: job %', v_job;
end $t$;
