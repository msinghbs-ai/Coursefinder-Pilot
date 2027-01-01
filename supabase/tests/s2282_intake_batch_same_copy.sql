-- Guards: CF-247 s2282 Intakes-BatchSameCopyHold (COORD-S1 releases 438 section 4 and 462 section 5). Run after its migration in one transaction, then rolled back.
-- A recent recorded reading whose settings are still qualified is given to the batch, after its live starts are withdrawn by the governed route. The job is picked at run time; nothing is
-- fetched or read again, and no university, course or date is written here.
--   (A) course A: the start was withdrawn from the very copy the job read, under a key that is not the batch's own (as a start of Admit now): held as WITHDRAWN_FROM_THIS_COPY, nothing live;
--   (B) course B: the same, but withdrawn from another copy: written again, with its receipt; (C) the reason is on the register.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare j record; r jsonb; w jsonb; i int; v_rows jsonb; a jsonb; b jsonb; v_other uuid; v_seen int := 0; v_why text := ''; v_ids uuid[]; x jsonb; v_reason text; v_live int; v_receipt bigint;
begin
  for j in select q.* from (select rj.id job_id, rj.created_at, security.d74_reporting_year_v1() y, (m.mappings->0->>'provider_id')::uuid provider_id
               from pipeline.reader_jobs rj join pipeline.reader_job_manifests m on m.job_id = rj.id
              where rj.route = 'fields_v1' and rj.state = 'done' and rj.items_total between 4 and 40 and rj.created_at > now() - interval '6 days'  -- fixed: recent small jobs, so that one test holds in its time
                and jsonb_typeof(m.mappings) = 'array' and jsonb_array_length(m.mappings) = 1 offset 0) q
             where q.provider_id is not null and security.d74_job_mapping_qualified_v1(q.provider_id, q.job_id, 'intakes') order by q.created_at desc loop
    exit when extract(epoch from clock_timestamp() - now()) > 70;
    v_seen := v_seen + 1;
    for i in 1 .. 6 loop
      exit when security.d74_proof_ready_v1(j.provider_id, j.job_id, 'intakes', j.y);
      perform security.d74_proof_claim_v1(j.provider_id, j.job_id, 'intakes', j.y);
      perform security.d74_proof_prove_v1();
    end loop;
    if not security.d74_proof_ready_v1(j.provider_id, j.job_id, 'intakes', j.y) then v_why := v_why || ' not_proved'; continue; end if;
    -- one start per course that the job proves and that is live today, on no locked or held course
    select coalesce(jsonb_agg(to_jsonb(z)), '[]'::jsonb) into v_rows from (
      select distinct on (p.course_id) p.course_id, p.start_date, p.evidence_id, p.campus_id from security.d74_intake_proofs_pick_v1(j.provider_id, j.job_id, j.y) p
       where p.reason in ('ROW_VERIFIED', 'FIELD_ALREADY_FILLED') and p.start_date is not null and p.course_id is not null
         and exists (select 1 from catalogue.course_intakes l where l.course_id = p.course_id and l.status = 'active' and l.start_date = p.start_date and l.intake_year = j.y)
         and not security.course_held_v1(p.course_id) and not exists (select 1 from pipeline.manual_locks m where m.entity_id = p.course_id)
       order by p.course_id, p.start_date limit 12) z;
    if jsonb_array_length(v_rows) < 2 then v_why := v_why || ' no_two_courses'; continue; end if;
    a := v_rows->0; b := v_rows->1;
    foreach x in array array[a, b] loop
      v_ids := array(select l.id from catalogue.course_intakes l where l.course_id = (x->>'course_id')::uuid and l.status = 'active' and l.start_date = (x->>'start_date')::date and l.intake_year = j.y);
      w := security.value_withdraw_v1('catalogue.course_intakes', v_ids, 's2282 rolled-back proof', 's2282 test');
      if exists (select 1 from catalogue.course_intakes l where l.id = any (v_ids) and l.status = 'active') then raise exception 's2282: the start could not be withdrawn: %', left(w::text, 300); end if;
      select e.id into v_other from pipeline.evidence_artifacts e where e.entity_id = j.provider_id and e.id <> (x->>'evidence_id')::uuid order by e.captured_at desc limit 1;
      update catalogue.course_intakes l set source_intake_key = 's2282-test:' || l.id, evidence_id = case when x = a then (x->>'evidence_id')::uuid else v_other end where l.id = any (v_ids);
    end loop;
    for i in 1 .. 4 loop
      r := security.d74_intake_batch_v1(j.provider_id, j.job_id, j.y, 40);
      exit when not r ? 'batch' or exists (select 1 from pipeline.d74_row_dispositions d where d.batch_id = (r->>'batch')::uuid and d.course_id = (a->>'course_id')::uuid and d.proposed_value->>'start_date' = a->>'start_date');
    end loop;
    if not r ? 'batch' then raise exception 's2282: the batch answered % for job %', r, j.job_id; end if;
    select string_agg(distinct d.reason, ',') into v_reason from pipeline.d74_row_dispositions d join pipeline.d74_field_batches f on f.id = d.batch_id
     where f.job_id = j.job_id and f.created_at = now() and d.course_id = (a->>'course_id')::uuid and d.proposed_value->>'start_date' = a->>'start_date';
    select count(*) into v_live from catalogue.course_intakes l where l.course_id = (a->>'course_id')::uuid and l.status = 'active' and l.start_date = (a->>'start_date')::date;
    if v_reason is distinct from 'WITHDRAWN_FROM_THIS_COPY' or v_live <> 0 then raise exception 's2282 (A): reason %, live % (batch %)', v_reason, v_live, r; end if;
    select string_agg(distinct d.reason, ','), max(d.receipt_id) into v_reason, v_receipt from pipeline.d74_row_dispositions d join pipeline.d74_field_batches f on f.id = d.batch_id
     where f.job_id = j.job_id and f.created_at = now() and d.course_id = (b->>'course_id')::uuid and d.proposed_value->>'start_date' = b->>'start_date';
    select count(*) into v_live from catalogue.course_intakes l where l.course_id = (b->>'course_id')::uuid and l.status = 'active' and l.start_date = (b->>'start_date')::date and l.evidence_id = (b->>'evidence_id')::uuid;
    if v_reason is distinct from 'ADMITTED' or v_live <> 1 or v_receipt is null then raise exception 's2282 (B): reason %, live %, receipt %', v_reason, v_live, v_receipt; end if;
    if not exists (select 1 from pipeline.admission_reason_catalogue c where c.reason = 'WITHDRAWN_FROM_THIS_COPY') then raise exception 's2282 (C): the reason is not on the register'; end if;
    raise exception 'CF-DBTEST-PASSED s2282: job %, the same copy held, another copy written; % jobs looked at', j.job_id, v_seen;
  end loop;
  raise exception 's2282: no recorded job could be used (% looked at):%', v_seen, left(v_why, 400);
end $t$;
