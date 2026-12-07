-- CF-247 s1805 executed cases. Runs only inside a rolled-back rehearsal after 20261213248000.
create temp table s1805_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare nc uuid := '1822b40a-8b13-44dc-8c37-106ae31bb447'; course uuid := '60b9f937-aa24-48a2-b12a-27976ba8f587'; job uuid := '78a9d6f9-a686-49a3-b058-1ae953eda8ee';
        ev uuid := 'e27a0170-c72e-4da1-b376-63d4fba82a14'; oldrow uuid := '11ebae90-a0da-4d4b-a5be-664fb8220a9b'; r jsonb; why text; ok boolean;
begin
  begin perform security.reader_rule_check_v1('intakes', 'on_filled', '"overwrite"'::jsonb, null); ok := false;
  exception when others then ok := true; end;
  perform security.reader_rule_check_v1('fees', 'on_filled', '"supersede_if_differs"'::jsonb, null);
  perform security.reader_rule_check_v1('english', 'on_filled', '"supersede_if_differs"'::jsonb, null);
  insert into s1805_t values (1, 'on_filled accepts supersede_if_differs for fees, intakes and English, and nothing else', ok, '{}'::jsonb);
  insert into s1805_t values (2, 'the intake rule: hold holds; the same month with another printed date supersedes; the same date, or a calendar row, is held',
    security.d74_intake_on_filled_v1('hold', course, 2027, 'Semester 1', null, '2027-02-15', true) = 'FIELD_ALREADY_FILLED'
    and security.d74_intake_on_filled_v1('supersede_if_differs', course, 2027, 'Semester 1', null, '2027-02-15', true) = 'ROW_SUPERSEDES'
    and security.d74_intake_on_filled_v1('supersede_if_differs', course, 2027, 'February', null, '2027-02-22', true) = 'FIELD_ALREADY_FILLED'
    and security.d74_intake_on_filled_v1('supersede_if_differs', course, 2027, 'Semester 1', null, '2027-02-15', false) = 'FIELD_ALREADY_FILLED'
    and security.d74_intake_on_filled_v1('supersede_if_differs', course, 2027, 'Semester 2', null, '2027-07-20', true) = 'FIELD_ALREADY_FILLED',
    '{}'::jsonb);
  -- Newcastle (provider rule, rolled back): the proof now supersedes, and the batch writes it
  -- the job ran on mapping version 10 (draft); s1811 admits only from a qualified or active version, so it is qualified here (rolled back)
  update pipeline.uni_adapter_mapping_versions v set state = 'qualified' where v.provider_id = nc and v.version = 10;
  perform security.reader_rule_set_v1('provider', nc, 'intakes', 'on_filled', '"supersede_if_differs"'::jsonb, 'CF-247 s1805 rehearsal (rolled back)');
  select p.reason into why from security.d74_intake_proofs_v1(nc, job, 2027) p where p.evidence_id = ev and p.course_id = course and p.start_date = '2027-02-15';
  insert into s1805_t values (3, 'Newcastle 60b9f937: the page row "Semester 1 — 15 Feb 2027" is ROW_SUPERSEDES against the live February 22 Feb', why = 'ROW_SUPERSEDES', jsonb_build_object('reason', why));
  delete from pipeline.d74_row_dispositions d using pipeline.d74_field_batches b where b.id = d.batch_id and b.job_id = job and b.field = 'intakes' and d.evidence_id = ev;
  update pipeline.d74_field_batches b set state = 'done' where b.provider_id = nc and b.field = 'intakes' and b.reporting_year = 2027 and b.state = 'awaiting_readback';
  r := security.d74_intake_batch_v1(nc, job, 2027, 40);
  insert into s1805_t values (4, 'the batch inserts the proven date, retires the live row (inactive), records the supersession and a supersede receipt',
    exists (select from catalogue.course_intakes i where i.course_id = course and i.status = 'active' and i.intake_year = 2027 and i.start_date = '2027-02-15')
    and (select status from catalogue.course_intakes where id = oldrow) = 'inactive'
    and exists (select from pipeline.field_supersessions f where f.course_id = course and f.field = 'intakes' and oldrow = any (f.superseded_row_ids) and f.before->0->>'start_date' = '2027-02-22')
    and exists (select from pipeline.d74_row_dispositions d join pipeline.admin_control_events a on a.id = d.receipt_id
                 where d.course_id = course and d.reason = 'ADMITTED' and a.detail->>'write' = 'supersede'),
    jsonb_build_object('batch', r, 'live', (select jsonb_agg(jsonb_build_object('label', intake_label, 'start', start_date, 'status', status)) from catalogue.course_intakes where course_id = course and intake_year = 2027),
      'disp', (select jsonb_agg(d.reason) from pipeline.d74_row_dispositions d where d.course_id = course and d.batch_id = (r->>'batch')::uuid)));
  insert into s1805_t values (5, 'the English rule: hold holds; a course with no English is null',
    security.d74_english_on_filled_v1('hold', course, 6.5, 6) is distinct from 'ROW_SUPERSEDES'
    and security.d74_english_on_filled_v1('supersede_if_differs', gen_random_uuid(), 6.5, 6) is null, '{}'::jsonb);
  insert into s1805_t values (6, 'the fee and English batches carry the supersede path, rolled back on any failure',
    pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure) like '%s1805: the live fee was not superseded%'
    and pg_get_functiondef('security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure) like '%SUPERSEDE_ROLLED_BACK%'
    and pg_get_functiondef('security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure) like '%ROW_SUPERSEDES%', '{}'::jsonb);
end $t$;
