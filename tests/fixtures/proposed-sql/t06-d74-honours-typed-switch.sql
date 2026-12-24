-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, release 176; Untether-Equivalence, T06). S1-Build numbers and writes the migration.
-- Why: where a university's typed check is live for start dates (pipeline.typed_admission_switches), Admit now writes only the dates the reader proved to
-- be starts. security.d74_intake_batch_v1 never asks: it writes an application closing date or an event date the reader itself held.
-- What: the D74 start date writer records the job's typed outcomes, as Admit now does, and holds a row security.typed_allows_v1 refuses, with its own
-- reason. Where no switch is live nothing changes, which is every university today for start dates.
-- For S1-Build to settle: security.d74_* text is part of the D74 build key; the reason needs a row in the reason catalogue.
do $patch$
declare
  v_def text := pg_get_functiondef('security.d74_intake_batch_v1(uuid, uuid, integer, integer)'::regprocedure);
  a text[] := array[
    E'  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)', E'  perform security.typed_job_record_v1(p_job);  -- the typed outcomes of the job, recorded once\n'
      || E'  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)',
    E'    if disposition=''ROW_SUPERSEDES'' then\n      begin', E'    if disposition in (''ROW_VERIFIED'',''ROW_SUPERSEDES'') and not security.typed_allows_v1(p_job,item.evidence_id,item.course_id,p_provider,''intakes'',item.row_number::integer,item.start_date::text) then\n'
      || E'      disposition:=''TYPED_RECORD_HELD'';  -- the reader did not prove this date to be a start\n    end if;\n    if disposition=''ROW_SUPERSEDES'' then\n      begin'];
begin
  for i in 1 .. 2 loop
    if (length(v_def) - length(replace(v_def, a[2 * i - 1], ''))) / length(a[2 * i - 1]) <> 1 then raise exception 'd74_intake_batch_v1 is not the expected text (%)', i; end if;
    v_def := replace(v_def, a[2 * i - 1], a[2 * i]);
  end loop;
  execute v_def;
end $patch$;
