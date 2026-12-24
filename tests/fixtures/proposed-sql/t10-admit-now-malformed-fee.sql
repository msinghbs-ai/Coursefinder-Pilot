-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, release 176; Untether-Equivalence, T10). S1-Build numbers and writes the migration.
-- Why: Admit now turns each fee's amount and year into numbers inside the query that reads the whole job. One that is no number raises, and every healthy
-- course of the job is lost with it. D74 leaves such a reading out and writes the others.
-- What: a fee whose amount or year does not have the form D74 accepts is left out and listed (malformed_readings), never corrected. The others go on.
do $patch$
declare
  v_def text := pg_get_functiondef('security.reader_job_admit_fees_v1(uuid, jsonb)'::regprocedure);
  a text[] := array[
    E'and (r.output->''fee''->>''year'') is not null\n', E'and (r.output->''fee''->>''year'') ~ ''^[0-9]{4}$'' and coalesce(r.output->''fee''->>''amount'', '''') ~ ''^([0-9]{1,9}([.][0-9]{1,2})?)?$''\n',
    E'jsonb_build_object(''page_fee_year_held'', v_held,', E'jsonb_build_object(''page_fee_year_held'', v_held,\n    ''malformed_readings'', coalesce((select jsonb_agg(r.evidence_id order by r.evidence_id) from pipeline.reader_job_item_results r\n'
      || E'       where r.job_id = p_job and r.status = ''ok'' and jsonb_typeof(r.output->''fee'') = ''object''\n'
      || E'         and (r.output->''fee''->>''year'' !~ ''^[0-9]{4}$'' or r.output->''fee''->>''amount'' !~ ''^([0-9]{1,9}([.][0-9]{1,2})?)?$'')), ''[]''::jsonb),'];
begin
  for i in 1 .. 2 loop
    if (length(v_def) - length(replace(v_def, a[2 * i - 1], ''))) / length(a[2 * i - 1]) <> 1 then raise exception 'reader_job_admit_fees_v1 is not the expected text (%)', i; end if;
    v_def := replace(v_def, a[2 * i - 1], a[2 * i]);
  end loop;
  execute v_def;
end $patch$;
