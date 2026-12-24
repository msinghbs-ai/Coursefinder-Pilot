-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, release 176; Untether-Equivalence, T10). S1-Build numbers and writes the migration.
-- Why: Admit now turns each start's date and year into values inside the query that reads the whole job. One that is no date or no number raises, and every
-- healthy course of the job is lost with it. D74 leaves such a reading out and writes the others.
-- What: a start whose date or year is malformed is held (malformed_reading), never corrected or guessed. The other readings of the job go on.
do $patch$
declare
  v_def text := pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid, jsonb)'::regprocedure);
  a text[] := array[
    '(x.v->>''date'')::date d, (x.v->>''year'')::int y,', E'case when pg_input_is_valid(x.v->>''date'', ''date'') then (x.v->>''date'')::date end d,\n'
      || E'           case when pg_input_is_valid(x.v->>''year'', ''integer'') then (x.v->>''year'')::int end y,\n'
      || E'           not (pg_input_is_valid(coalesce(x.v->>''date'', ''2000-01-01''), ''date'') and pg_input_is_valid(coalesce(x.v->>''year'', ''2000''), ''integer'')) malformed,',
    'if not r.active then v_res := jsonb_build_object(''outcome'', ''held'', ''reason'', ''module_not_active'');',
    'if not r.active then v_res := jsonb_build_object(''outcome'', ''held'', ''reason'', ''module_not_active'');' || E'\n    elsif r.malformed then v_res := jsonb_build_object(''outcome'', ''held'', ''reason'', ''malformed_reading'');'];
begin
  for i in 1 .. 2 loop
    if (length(v_def) - length(replace(v_def, a[2 * i - 1], ''))) / length(a[2 * i - 1]) <> 1 then raise exception 'reader_job_admit_intakes_v1 is not the expected text (%)', i; end if;
    v_def := replace(v_def, a[2 * i - 1], a[2 * i]);
  end loop;
  execute v_def;
end $patch$;
