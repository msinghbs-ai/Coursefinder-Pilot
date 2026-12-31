-- Guards: CF-247 s2364 Outcome-RecordWithRead (COORD-S1 release 650; S2-BUILD-FINISH-V743 §4b item 4). Run after its own migration, then rolled back.
-- No university, course, field value or year is written here: the job is the most recent finished fields_v1 job with bound copies, picked at run time.
--   (A) the record runs for that job and counts one outcome per bound course and field the job read;
--   (B) every not_on_this_page it writes is for the course's own bound copy, proved, read on its current bytes, the international view, fees or starts only,
--       with the module switched on; English is never a negative;
--   (C) a value read leaves no open row for that course and field, other than a person's or a list's decision;
--   (D) a person's or list's decision on a course is kept;
--   (E) a second run gives the same outcomes;
--   (F) the finish step calls it for fields_v1 only; another route is answered not_a_fields_read; a signed-in user cannot call it.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_job uuid; v_other uuid; o1 jsonb; o2 jsonb; v_n int; v_exp int; v_keep_c uuid; v_keep_f text; v_doms text[];
begin
  select j.id into v_job from pipeline.reader_jobs j
   where j.route = 'fields_v1' and j.state = 'done'
     and exists (select 1 from pipeline.reader_job_items i join pipeline.coverage_course_pages g on g.evidence_id = i.evidence_id and g.status = 'bound' where i.job_id = j.id)
   order by j.finished_at desc nulls last limit 1;
  if v_job is null then raise exception 's2364 setup: no finished fields_v1 job with bound copies'; end if;
  select coalesce(m.domains, array['fees', 'intakes', 'english']) into v_doms from pipeline.reader_job_manifests m where m.job_id = v_job;
  v_doms := coalesce(v_doms, array['fees', 'intakes', 'english']);

  -- (D) set up a kept decision on one course of the job, on a field the job read
  select g.course_id, f into v_keep_c, v_keep_f from pipeline.reader_job_items i join pipeline.coverage_course_pages g on g.evidence_id = i.evidence_id and g.status = 'bound',
         unnest(array['fees', 'intakes', 'english']) f where i.job_id = v_job and f = any (v_doms) order by g.course_id, f limit 1;
  insert into pipeline.course_field_absence (course_id, field, absence_class, reason, classified_at, reeval_trigger)
  values (v_keep_c, v_keep_f, 'not_offered_year', 's2364 test: a decision', now(), 'none')
  on conflict (course_id, field) do update set absence_class = 'not_offered_year', reason = 's2364 test: a decision', resolved_at = null;

  -- (A)
  o1 := security.reader_job_outcomes_record_v1(v_job);
  if (o1 ->> 'recorded')::boolean is not true then raise exception 's2364 (A): not recorded: %', o1; end if;
  select count(*) into v_exp from pipeline.reader_job_items i join pipeline.coverage_course_pages g on g.evidence_id = i.evidence_id and g.status = 'bound',
         unnest(array['fees', 'intakes', 'english']) f where i.job_id = v_job and f = any (v_doms);
  if (o1 ->> 'values')::int + (o1 ->> 'not_on_this_page')::int + (o1 ->> 'evidence_pending')::int + (o1 ->> 'identity_unresolved')::int + (o1 ->> 'kept')::int <> v_exp then
    raise exception 's2364 (A): outcomes do not add up to % course-fields: %', v_exp, o1; end if;
  if (o1 ->> 'kept')::int < 1 then raise exception 's2364 (D): the decision was not kept: %', o1; end if;

  -- (B)
  select count(*) into v_n from pipeline.course_field_absence a
    join pipeline.coverage_course_pages g on g.course_id = a.course_id and g.status = 'bound'
    left join pipeline.reader_job_item_results x on x.job_id = v_job and x.evidence_id = a.evidence_id and x.status = 'ok'
    left join pipeline.mapping_module_state s on s.provider_id = g.provider_id and s.module = a.field and s.active_version is not null
   where a.reason like 'reader job ' || v_job || ':%' and a.absence_class = 'not_on_this_page'
     and (a.evidence_id is distinct from g.evidence_id or g.identity_basis is null or x.evidence_sha256 is distinct from a.content_hash
          or x.output -> 'international_view' is distinct from 'true'::jsonb or a.field not in ('fees', 'intakes') or s.provider_id is null);
  if v_n > 0 then raise exception 's2364 (B): % negatives without the proof', v_n; end if;

  -- (C)
  select count(*) into v_n from pipeline.reader_job_item_results x join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound'
    join pipeline.course_field_absence a on a.course_id = g.course_id and a.resolved_at is null
         and ((a.field = 'fees' and x.output ->> 'fee_status' = 'read') or (a.field = 'intakes' and x.output ->> 'intake_status' = 'read')
              or (a.field = 'english' and jsonb_typeof(x.output -> 'ielts') = 'object'))
   where x.job_id = v_job and x.status = 'ok' and a.field = any (v_doms)
     and a.absence_class not in ('not_offered_year', 'not_offered_pending', 'not_published_for_year', 'explicitly_not_stated', 'not_applicable');
  if v_n > 0 then raise exception 's2364 (C): % open rows where a value was read', v_n; end if;

  -- (D)
  if not exists (select 1 from pipeline.course_field_absence where course_id = v_keep_c and field = v_keep_f and absence_class = 'not_offered_year' and resolved_at is null) then
    raise exception 's2364 (D): the decision was overwritten'; end if;

  -- (E)
  o2 := security.reader_job_outcomes_record_v1(v_job);
  if (o2 - 'job') is distinct from (o1 - 'job') then raise exception 's2364 (E): second run differs: % then %', o1, o2; end if;

  -- (F)
  if strpos(pg_get_functiondef('public.svc_reader_job_finish_v1(uuid,boolean,bigint,boolean)'::regprocedure), 'if j.route = ''fields_v1'' then') = 0 then
    raise exception 's2364 (F): the finish step does not call the record for fields_v1'; end if;
  select id into v_other from pipeline.reader_jobs where route <> 'fields_v1' and state = 'done' limit 1;
  if v_other is not null and security.reader_job_outcomes_record_v1(v_other) ->> 'why' is distinct from 'not_a_fields_read' then
    raise exception 's2364 (F): another route was recorded'; end if;
  if has_function_privilege('authenticated', 'security.reader_job_outcomes_record_v1(uuid)', 'execute') then raise exception 's2364 (F): open to signed-in users'; end if;

  raise exception 'CF-DBTEST-PASSED s2364: job % · first % · second %', v_job, o1, o2;
end $t$;
