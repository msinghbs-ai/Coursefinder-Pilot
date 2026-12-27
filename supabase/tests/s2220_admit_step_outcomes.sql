-- Guards: CF-247 s2220 AdmitNow-AdmitStepOutcomes (COORD-S1 release 277 §3, with release 290 §2 and release 297 §4). Run after the migration,
-- then rolled back.
--   (A) release 277 §3 on live cycles: for the University of Melbourne cycle 8f8dd5d4 (every fee result has no fee) the empty-step outcomes
--       give one held outcome per bound course the job read, keyed by the reader's own fee status; their counts add up to the outcomes;
--       for Curtin's cycle 41e344ef (write scope of one course) only that course can appear and out_of_scope is never a held key; a writer
--       that wrote returns null; a field outside the write scope has no outcome. Then the whole admit step is run again on 8f8dd5d4 (state
--       set back to reading in this transaction): its fee entry records counts (never null), the note and the held outcomes.
--   (E) release 290 §2 on 080522M's bound copy (a qualification read, job submitted before intakes v46 was switched on): read_due_v1 for
--       intakes answers due once ('switched_on_after_read'); with that read's job moved after the switch-on (in this transaction), it is no
--       longer due by this rule; the fees answer is decided by the fees switch-on alone.
--   (W) release 297 §4 on request 64ae2bd8's unit and run (states set back in this transaction): RUN_IN_PROGRESS naming the run's latest
--       step, then RUNS_ENDED_SETTLE_DUE, then READ_SETTLED_CHECK_DUE; admit_now_status_v1 carries waiting_on only in the read phase.
--   (C) the validator's qualified set is unchanged and its qualification still counts; the D74 build key is unchanged.
-- Ends with CF-DBTEST-PASSED and the figures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects created by this file.
set local statement_timeout = '110s';  -- fixed: (A) runs one admit step

do $a$
declare
  v_job uuid := '3e8786b1-6c2c-4f7e-a06b-9146420a2e22';      -- 8f8dd5d4's fee job
  v_cjob uuid := '99acc022-9296-4f70-8161-3900a56fbe67';     -- 41e344ef's fee job
  v_scope uuid := 'ac1588ca-3b9a-4312-897a-2c9eb6e558dd';    -- 41e344ef's write scope
  e jsonb; n_courses int; n_sum int; r jsonb; f jsonb;
begin
  e := security.mdg_cycle_admit_empty_v1(v_job, 'fees', jsonb_build_object('governed', false, 'note', 'no fee readings', 'out_of_scope', 0), null);
  select count(distinct g.course_id) into n_courses
    from pipeline.reader_job_item_results x join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound'
   where x.job_id = v_job and not (x.status = 'ok' and jsonb_typeof(x.output->'fee') = 'object');
  select coalesce(sum(v::int), 0) into n_sum from jsonb_each_text(e->'counts') t(k, v);
  if e is null or jsonb_array_length(e->'outcomes') <> n_courses or n_sum <> n_courses or n_courses = 0
     or not (e->'counts' ? 'held:not_international_view')
     or exists (select 1 from jsonb_object_keys(e->'counts') k where k not like 'held:%') then
    raise exception 's2220 (A) Melbourne: % courses, %', n_courses, left(e::text, 400); end if;
  perform set_config('s2220.a1', format('Melbourne %s courses, %s', n_courses, e->'counts'), true);

  e := security.mdg_cycle_admit_empty_v1(v_cjob, 'fees', jsonb_build_object('governed', false, 'note', 'no fee readings in the write scope', 'out_of_scope', 15), array[v_scope]);
  if e is null or jsonb_array_length(e->'outcomes') > 1 or (e->'counts' ? 'held:out_of_scope')
     or exists (select 1 from jsonb_array_elements(e->'outcomes') o where o->>'course_id' <> v_scope::text) then
    raise exception 's2220 (A) Curtin scope: %', left(e::text, 400); end if;
  perform set_config('s2220.a2', format('Curtin scope %s outcome(s) %s', jsonb_array_length(e->'outcomes'), e->'counts'), true);

  if security.mdg_cycle_admit_empty_v1(v_job, 'fees', jsonb_build_object('governed', true, 'admit', jsonb_build_object('counts', jsonb_build_object('unchanged', 1))), null) is not null then
    raise exception 's2220 (A): a writer that wrote got held outcomes'; end if;
  e := security.mdg_cycle_admit_empty_v1(v_job, 'fees', jsonb_build_object('governed', false, 'note', 'field not in the write scope', 'out_of_scope', 0), '{}'::uuid[]);
  if e->'counts' <> '{}'::jsonb or e->'outcomes' <> '[]'::jsonb then raise exception 's2220 (A): a field outside the scope has outcomes: %', e; end if;

  -- the whole admit step again on 8f8dd5d4, in this transaction
  update pipeline.mdg_cycles set state = 'reading', admitted_at = null, report = report - 'fees' - 'intakes' - 'c23' - 'stop'
   where id = '8f8dd5d4-b7a7-4c60-ac1e-bc5a2dbe487f';
  r := security.mdg_cycle_admit_v1('8f8dd5d4-b7a7-4c60-ac1e-bc5a2dbe487f');
  select x into f from jsonb_array_elements(r->'fees') x where x->>'job' = v_job::text;
  if f is null or jsonb_typeof(f->'counts') <> 'object' or f->'counts' = '{}'::jsonb or f->>'note' is distinct from 'no fee readings'
     or jsonb_array_length(f->'outcomes') <> n_courses or f->'held' <> '0'::jsonb then
    raise exception 's2220 (A) admit step: stop %, fee entry %', r->>'stop', left(coalesce(f, r)::text, 600); end if;
  if exists (select 1 from jsonb_array_elements(coalesce(r->'intakes', '[]'::jsonb)) x where jsonb_typeof(x->'counts') <> 'object') then
    raise exception 's2220 (A) admit step: an intake entry has null counts: %', left((r->'intakes')::text, 400); end if;
  perform set_config('s2220.a3', format('admit step: fee counts %s, %s outcomes, note "%s"; stop %s', f->'counts', jsonb_array_length(f->'outcomes'),
                                         f->>'note', coalesce(r->>'stop', 'none')), true);
end $a$;

set local statement_timeout = '30s';  -- fixed: (E) and (W)
do $e$
declare
  v_course uuid := 'fa58de6f-b0b4-4244-ab92-4e2eae7d0c70'; v_ev uuid := '5bc6c96e-ab30-4169-8fd1-cc3a04494285';
  v_job uuid := '74da72c7-11de-49ec-8177-e26be48650a5'; v_prov uuid := '0a42da16-8df1-4439-a929-4dfdd04b6d83';
  v_on timestamptz; v_fon timestamptz; v_fjob timestamptz; d jsonb; d2 jsonb; df jsonb;
begin
  select max(h.at) into v_on from pipeline.mapping_module_activations h join pipeline.mapping_module_state s
      on s.provider_id = h.provider_id and s.module = h.module and s.active_version = h.version
   where h.provider_id = v_prov and h.module = 'intakes';
  d := security.read_due_v1(v_course, v_ev, 'fields_v1', 'intakes');
  if (d->>'due')::boolean is not true or d->>'why' <> 'switched_on_after_read' or (d->>'read_job_submitted')::timestamptz >= v_on then
    raise exception 's2220 (E) before: % (switched on %)', d, v_on; end if;
  -- the fees answer is decided by the fees switch-on alone
  select max(h.at) into v_fon from pipeline.mapping_module_activations h join pipeline.mapping_module_state s
      on s.provider_id = h.provider_id and s.module = h.module and s.active_version = h.version
   where h.provider_id = v_prov and h.module = 'fees';
  df := security.read_due_v1(v_course, v_ev, 'fields_v1', 'fees');
  if (df->>'why' = 'switched_on_after_read') is distinct from (v_fon is not null and (select j.created_at from pipeline.reader_jobs j where j.id = v_job) < v_fon) then
    raise exception 's2220 (E) fees: % (fees switched on %)', df, v_fon; end if;
  -- once: a read whose job is submitted after the switch-on ends it
  update pipeline.reader_jobs set created_at = v_on + interval '1 second' where id = v_job;
  d2 := security.read_due_v1(v_course, v_ev, 'fields_v1', 'intakes');
  if d2->>'why' = 'switched_on_after_read' then raise exception 's2220 (E) after: still due by the switch-on: %', d2; end if;
  perform set_config('s2220.e', format('080522M intakes before: %s (job %s, switched on %s); after a read past the switch-on: %s; fees: %s',
                                        d->>'why', d->>'read_job_submitted', v_on, d2->>'why', df->>'why'), true);
end $e$;

do $w$
declare
  v_unit uuid := '6cbedc7c-2b50-4c54-a85e-bddaaa0008f7'; v_req uuid := 'a59181a2-36cb-4bdd-bb5f-7b9907ec589a';
  v_run uuid := '2f12faa6-4789-43f7-80a5-96bd2221e937'; w1 jsonb; w2 jsonb; w3 jsonb; st jsonb; st_done jsonb;
begin
  st_done := public.admit_now_status_v1('64ae2bd8-c970-482c-ae21-78000b078e4b');
  if exists (select 1 from jsonb_array_elements(st_done->'universities') x where x->'waiting_on' is not null and x->'waiting_on' <> 'null'::jsonb) then
    raise exception 's2220 (W): a settled unit shows waiting_on: %', st_done; end if;
  update pipeline.admit_now_units set state = 'running', phase = 'read', finished_at = null where id = v_unit;
  update pipeline.ondemand_requests set state = 'running', closed_at = null where id = v_req;
  update pipeline.university_runs set state = 'admitting', ended_at = null where id = v_run;  -- the run back in its admit stage
  w1 := security.admit_now_read_wait_v1(v_unit);
  if w1->>'why' <> 'RUN_IN_PROGRESS' or w1->'runs'->0->>'run_id' <> v_run::text or w1->'runs'->0->'step'->>'step' is null then
    raise exception 's2220 (W) in progress: %', w1; end if;
  st := public.admit_now_status_v1('64ae2bd8-c970-482c-ae21-78000b078e4b');
  if st->'universities'->0->'waiting_on'->>'why' is distinct from 'RUN_IN_PROGRESS' then raise exception 's2220 (W) status: %', st; end if;
  update pipeline.university_runs set state = 'done', ended_at = now() where id = v_run;
  w2 := security.admit_now_read_wait_v1(v_unit);
  if w2->>'why' not in ('RUNS_ENDED_SETTLE_DUE', 'RUN_START_PENDING') then raise exception 's2220 (W) ended: %', w2; end if;
  update pipeline.ondemand_requests set state = 'closed', closed_at = now() where id = v_req;
  w3 := security.admit_now_read_wait_v1(v_unit);
  if w3->>'why' <> 'READ_SETTLED_CHECK_DUE' then raise exception 's2220 (W) closed: %', w3; end if;
  perform set_config('s2220.w', format('%s (step %s %s) -> %s -> %s; settled unit: no waiting_on', w1->>'why', w1->'runs'->0->'step'->>'step',
                                        w1->'runs'->0->'step'->>'status', w2->>'why', w3->>'why'), true);
end $w$;

do $c$
begin
  if not exists (select 1 from pipeline.pilot_write_validator_qualifications q where q.validator_md5 = security.pilot_write_validator_md5_v1() and q.verdict = 'pass') then
    raise exception 's2220 (C): the current qualification no longer counts'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from '1c92e4add6b3bc266114261881856a20' then
    raise exception 's2220 (C): the validator md5 is not 1c92e4ad'; end if;
  if security.d74_build_key_v1() is distinct from '719137ef2ba5062606911eb48a9f99fa' then
    raise exception 's2220 (C): the D74 build key moved: %', security.d74_build_key_v1(); end if;
  raise exception 'CF-DBTEST-PASSED s2220: A %; %; %. E %. W %. C md5 1c92e4ad, qualification counts, build key 719137ef',
    current_setting('s2220.a1'), current_setting('s2220.a2'), current_setting('s2220.a3'), current_setting('s2220.e'), current_setting('s2220.w');
end $c$;
