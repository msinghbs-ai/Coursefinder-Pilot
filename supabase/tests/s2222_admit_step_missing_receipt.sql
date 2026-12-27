-- Guards: CF-247 s2222 AdmitNow-AdmitStepOutcomes fix (COORD-S1 release 316 §2; SS-Programme-Control R315 HOLD; QA #2623). Run after the
-- migration, then rolled back.
--   (M) one scoped fee job with a missing sibling: the University of Melbourne cycle 8f8dd5d4's fee job 3e8786b1 (every read ok with no fee,
--       reader status not_international_view). Courses A and B are bound to two of its items; C to a third. In this transaction B's item is
--       made a missing receipt (status failed, receipt 'missing', reader version 'none': no stored result), as live missing items are.
--       Write scope {A, B}: the helper gives exactly two outcomes, A held:not_international_view and B held:read_missing, each counted 1;
--       C (outside the scope) has none. The results view the s2220 helper started from shows only A: the count it missed is 1.
--   (J) the whole job (no scope): one outcome per bound course of every item, the missing one included, and the counts add up to them.
--   (W) a writer that wrote (admit counts present) still returns null; a field outside the write scope (empty array) has no outcome.
--   (C) the validator's qualified set and the D74 build key are unchanged.
-- Ends with CF-DBTEST-PASSED and the figures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects created by this file.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $m$
declare
  v_job uuid := '3e8786b1-6c2c-4f7e-a06b-9146420a2e22';  -- 8f8dd5d4's fee job
  v_a uuid; v_b uuid; v_c uuid; ev_b uuid; e jsonb; ej jsonb; n_view int; n_items int; n_sum int; n_missing int; w jsonb; x jsonb;
begin
  -- three bound courses of three items of the job, each read ok with no fee
  select (array_agg(g.course_id order by g.course_id))[1], (array_agg(g.course_id order by g.course_id))[2], (array_agg(g.course_id order by g.course_id))[3],
         (array_agg(i.evidence_id order by g.course_id))[2]
    into v_a, v_b, v_c, ev_b
    from pipeline.reader_job_items i
    join pipeline.reader_job_results r on r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version
    join pipeline.coverage_course_pages g on g.evidence_id = i.evidence_id and g.status = 'bound'
   where i.job_id = v_job and r.status = 'ok' and jsonb_typeof(r.output->'fee') is distinct from 'object'
     and r.output->>'fee_status' = 'not_international_view'
     and (select count(*) from pipeline.coverage_course_pages g2 where g2.evidence_id = i.evidence_id and g2.status = 'bound') = 1;
  if v_c is null then raise exception 's2222 (M) setup: fewer than three single-course items with no fee in job %', v_job; end if;
  -- B's item becomes a missing receipt: no stored result, as the live missing items are
  update pipeline.reader_job_items i set status = 'failed', receipt = 'missing', result_reader_version = 'none' where i.job_id = v_job and i.evidence_id = ev_b;
  select count(*) into n_missing from pipeline.reader_job_items i join pipeline.coverage_course_pages g on g.evidence_id = i.evidence_id and g.status = 'bound'
   where i.job_id = v_job and i.receipt = 'missing' and g.course_id = any (array[v_a, v_b]);
  select count(distinct g.course_id) into n_view from pipeline.reader_job_item_results x
    join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound'
   where x.job_id = v_job and g.course_id = any (array[v_a, v_b]);
  e := security.mdg_cycle_admit_empty_v1(v_job, 'fees', jsonb_build_object('governed', false, 'note', 'no fee readings in the write scope', 'out_of_scope', 1), array[v_a, v_b]);
  if n_missing <> 1 or n_view <> 1 or e is null or jsonb_array_length(e->'outcomes') <> 2
     or e->'counts' <> jsonb_build_object('held:not_international_view', 1, 'held:read_missing', 1)
     or not exists (select 1 from jsonb_array_elements(e->'outcomes') o where o->>'course_id' = v_a::text and o->>'key' = 'held:not_international_view')
     or not exists (select 1 from jsonb_array_elements(e->'outcomes') o where o->>'course_id' = v_b::text and o->>'key' = 'held:read_missing')
     or exists (select 1 from jsonb_array_elements(e->'outcomes') o where o->>'course_id' = v_c::text) then
    raise exception 's2222 (M): missing %, view % course(s), helper %', n_missing, n_view, left(e::text, 500); end if;
  perform set_config('s2222.m', format('scope {A,B}: %s; the results view saw %s of 2', e->'counts', n_view), true);

  -- (J) the whole job
  ej := security.mdg_cycle_admit_empty_v1(v_job, 'fees', jsonb_build_object('governed', false, 'note', 'no fee readings', 'out_of_scope', 0), null);
  select count(distinct g.course_id) into n_items
    from pipeline.reader_job_items i
    left join pipeline.reader_job_results r on r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version
    join pipeline.coverage_course_pages g on g.evidence_id = i.evidence_id and g.status = 'bound'
   where i.job_id = v_job and not coalesce(r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object', false);
  select coalesce(sum(v::int), 0) into n_sum from jsonb_each_text(ej->'counts') t(k, v);
  if ej is null or jsonb_array_length(ej->'outcomes') <> n_items or n_sum <> n_items or not (ej->'counts' ? 'held:read_missing')
     or exists (select 1 from jsonb_object_keys(ej->'counts') k where k not like 'held:%') then
    raise exception 's2222 (J): % courses, %', n_items, left(ej::text, 400); end if;
  perform set_config('s2222.j', format('whole job %s courses, %s', n_items, ej->'counts'), true);

  -- (W)
  w := security.mdg_cycle_admit_empty_v1(v_job, 'fees', jsonb_build_object('admit', jsonb_build_object('counts', jsonb_build_object('admitted', 1))), null);
  x := security.mdg_cycle_admit_empty_v1(v_job, 'fees', jsonb_build_object('governed', false), '{}'::uuid[]);
  if w is not null or jsonb_array_length(x->'outcomes') <> 0 or x->'counts' <> '{}'::jsonb then
    raise exception 's2222 (W): wrote % / outside the scope %', w, x; end if;
end $m$;

do $c$
begin
  if security.pilot_write_validator_md5_v1() is distinct from '1c92e4add6b3bc266114261881856a20' then raise exception 's2222 (C): the validator md5 moved'; end if;
  if security.d74_build_key_v1() is distinct from '719137ef2ba5062606911eb48a9f99fa' then raise exception 's2222 (C): the D74 build key moved'; end if;
  raise exception 'CF-DBTEST-PASSED s2222: M %. J %. W a writer that wrote: null; outside the scope: none. C validator 1c92e4ad, build key 719137ef',
    current_setting('s2222.m'), current_setting('s2222.j');
end $c$;
