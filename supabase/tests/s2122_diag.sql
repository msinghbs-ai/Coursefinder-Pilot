-- CF-247 s2122 diagnostic (probe branch, rolled back): do updates of a signed reading's output and of a course's code take effect in-transaction?
set local statement_timeout = '60s';  -- fixed: probe
do $t$
declare a text; b text; t text;
begin
  update pipeline.reader_job_results set output = jsonb_set(output, '{cricos_codes}', '["000000Z"]'::jsonb)
   where evidence_id = 'f3279f2e-0ce1-4214-86fe-9c27fd9c008a' and route = 'fields_v1' and status = 'ok';
  select string_agg(output->>'cricos_codes', ',') into a from pipeline.reader_job_results where evidence_id = 'f3279f2e-0ce1-4214-86fe-9c27fd9c008a' and route = 'fields_v1';
  update catalogue.courses set course_code = '099347M' where id = 'bffa8840-bb54-42ff-b259-0c69405317ac';
  select course_code into b from catalogue.courses where id = 'bffa8840-bb54-42ff-b259-0c69405317ac';
  select string_agg(tgname || ':' || pg_get_triggerdef(oid), ' | ') into t from pg_trigger where tgrelid = 'catalogue.courses'::regclass and not tgisinternal and tgtype & 16 = 16;
  if true then raise exception 'S2122DIAG: outputs % ; code % ; before-update triggers %', a, b, left(t, 1500); end if;
  raise exception 'CF-DBTEST-PASSED s2122 diag';
end $t$;
