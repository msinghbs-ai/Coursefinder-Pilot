-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, release 176; Untether-Equivalence, T07). S1-Build numbers and writes the migration.
-- Why: Admit now writes a fee D74 refuses as outside its study level's band. A domestic student price on a page the reader marked international is live
-- that way as an international fee.
-- What: security.reader_job_admit_fees_v1 asks the band D74 asks (security.d74_fee_level_reason_v2) and holds a fee outside it, listed with its reason.
-- A period with no band (a whole-course total) is written as today. Nothing already live changes.
do $patch$
declare
  v_def text := pg_get_functiondef('security.reader_job_admit_fees_v1(uuid, jsonb)'::regprocedure);
  a text[] := array[
    E'then (b.output->''fee''->>''amount'')::numeric end) end ck\n', E'then (b.output->''fee''->>''amount'')::numeric end) end ck,\n'
      || E'           security.d74_fee_level_reason_v2(b.course_id, case when b.output->''fee''->>''amount'' ~ ''^[0-9]{1,9}([.][0-9]{1,2})?$'' then (b.output->''fee''->>''amount'')::numeric end,\n'
      || E'                                            coalesce(b.output->>''fee_period'', ''year'')) = ''FEE_OUTSIDE_LEVEL_BAND'' off_level\n',
    E'filter (where not k.sy or coalesce((k.ck->>''ok'')::boolean, false))', E'filter (where not k.off_level and (not k.sy or coalesce((k.ck->>''ok'')::boolean, false)))',
    E'''reason'', k.ck->>''reason''', E'''reason'', case when k.off_level then ''FEE_OUTSIDE_LEVEL_BAND'' else k.ck->>''reason'' end',
    E'filter (where k.sy and not coalesce((k.ck->>''ok'')::boolean, false))', E'filter (where k.off_level or k.sy and not coalesce((k.ck->>''ok'')::boolean, false))'];
begin
  for i in 1 .. 4 loop
    if (length(v_def) - length(replace(v_def, a[2 * i - 1], ''))) / length(a[2 * i - 1]) <> 1 then raise exception 'reader_job_admit_fees_v1 is not the expected text (%)', i; end if;
    v_def := replace(v_def, a[2 * i - 1], a[2 * i]);
  end loop;
  execute v_def;
end $patch$;
