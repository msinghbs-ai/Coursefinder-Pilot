-- Guards: CF-247 s2316 Intakes-RelookAfterCopyRead. Run after its migration in one transaction, then rolled back.
-- The rows are picked at run time: every active start held for "the copy is not read yet". No university, course or value is written here.
--   (A) the ones whose own copy still has no newer page reading stay asleep; (B) every one whose copy was read after the hold is planned again;
--   (C) the same rows held for any other reason stay asleep, and (D) so do rows looked at after the reading, so a row wakes once for each reading;
--   (E) the governed writer is run for up to three of their courses: each row is filled or held by name by the gate, and none is planned again.
--   Ends with CF-DBTEST-PASSED and the counts. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare c_hold constant text := 'held by the reader path gate: INTAKE_EVIDENCE_NOT_READ';
        v_w uuid[]; v_s uuid[]; v_wc uuid[]; v_sc uuid[]; v_c3 uuid[]; v_r3 uuid[]; n int; v_filled int; v_held jsonb; v_a jsonb;
begin
  select array_agg(q.intake_id) filter (where q.later), array_agg(distinct q.course_id) filter (where q.later),
         array_agg(q.intake_id) filter (where not q.later), array_agg(distinct q.course_id) filter (where not q.later)
    into v_w, v_wc, v_s, v_sc
    from (select d.intake_id, d.course_id, exists (select 1 from pipeline.reader_job_item_results z where z.evidence_id = i.evidence_id and z.route = 'fields_v1' and z.status = 'ok'
                                                      and z.recorded_at > d.applied_at) later
            from pipeline.course_intake_dates d join catalogue.course_intakes i on i.id = d.intake_id and i.status = 'active' and i.start_date is null
            join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active'
           where d.reason = c_hold and exists (select 1 from pipeline.provider_policy_proposals p where p.provider_id = c.provider_id and p.kind = 'intake_calendar' and p.status = 'approved')) q;
  if v_w is null or v_s is null then raise exception 's2316: no held row with, or none without, a later reading (% and %)', cardinality(v_w), cardinality(v_s); end if;
  -- (A) a row can still wake for one of the planner's own inputs; those are not this change's
  select count(*) into n from security.intake_dates_plan_v3(v_sc, 1000) q join pipeline.course_intake_dates d on d.intake_id = q.intake_id
   where q.intake_id = any (v_s) and q.inputs_fp is not distinct from d.inputs_fp;
  if n <> 0 then raise exception 's2316 (A): % rows wake though their copy has no newer reading', n; end if;
  -- (B)
  select count(*) into n from security.intake_dates_plan_v3(v_wc, 1000) q where q.intake_id = any (v_w);
  if n <> cardinality(v_w) then raise exception 's2316 (B): % of % rows wake', n, cardinality(v_w); end if;
  -- (C)
  update pipeline.course_intake_dates d set reason = 'held by the reader path gate: TARGET_YEAR_UNPROVED' where d.intake_id = any (v_w);
  select count(*) into n from security.intake_dates_plan_v3(v_wc, 1000) q where q.intake_id = any (v_w);
  if n <> 0 then raise exception 's2316 (C): % rows wake for another hold', n; end if;
  update pipeline.course_intake_dates d set reason = c_hold where d.intake_id = any (v_w);
  -- (E) three courses, the rest for (D)
  select array_agg(x) into v_c3 from (select x from unnest(v_wc) x order by x limit 3) q;
  select array_agg(d.intake_id) into v_r3 from pipeline.course_intake_dates d where d.intake_id = any (v_w) and d.course_id = any (v_c3);
  v_a := security.intake_dates_apply_governed_v1(v_c3, 's2316-test:e', 1000);
  select count(*) into v_filled from catalogue.course_intakes i where i.id = any (v_r3) and i.start_date is not null;
  select jsonb_object_agg(z.reason, z.k) into v_held from (select d.reason, count(*) k from pipeline.course_intake_dates d join catalogue.course_intakes i on i.id = d.intake_id and i.start_date is null
                                                            where d.intake_id = any (v_r3) group by 1) z;
  if v_filled = 0 then raise exception 's2316 (E): the gate passed none: % %', v_held, left(v_a::text, 600); end if;
  -- (D)
  update pipeline.course_intake_dates d set applied_at = now() where d.intake_id = any (v_w) and not d.intake_id = any (v_r3);
  select count(*) into n from security.intake_dates_plan_v3(v_wc, 1000) q where q.intake_id = any (v_w);
  if n <> 0 then raise exception 's2316 (D): % rows are planned again', n; end if;
  raise exception 'CF-DBTEST-PASSED s2316: % rows read since the hold wake, % without a newer reading sleep; another hold 0; written for % rows: % filled, held %; 0 planned again',
    cardinality(v_w), cardinality(v_s), cardinality(v_r3), v_filled, v_held;
end $t$;
