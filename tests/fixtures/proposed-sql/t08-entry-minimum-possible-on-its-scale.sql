-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, release 176; Untether-Equivalence, T08). S1-Build numbers and writes the migration.
-- Why: the machine check proves that a minimum is printed in its quote, not that it can be a value of its scale. Where a table prints a rank beside a grade
-- point average, the rank can be admitted as the average. Three such rows are live today; no active course uses their level, so no student is told them.
-- What: security.aer_matrix_machine_exclusions_v1 leaves out a row whose number is above the highest value its scale can have (scale_out_of_range), so a
-- person decides it. The highest values are a setting, entry.scale_max, a list of <grade_scale>=<number>. It is registered empty (COORD-S1 release 200 §3), so
-- nothing changes until COORD-S1 sets the values on Settings with a reason.
-- For S1-Build to settle: the setting's range, unit and used_by; whether a person's own Approve should be warned as well.
insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value)
values ('pipeline', 'entry.scale_max', 'Highest possible value of each grade scale', 'list', '[]') on conflict do nothing;
do $patch$
declare
  v_def text := pg_get_functiondef('security.aer_matrix_machine_exclusions_v1(uuid)'::regprocedure);
  v_old text; v_new text;
begin
  foreach v_old in array array['m', 'q'] loop
    v_new := format('when not %1$s.cmp and not security.aer_quote_has_value_v1(%1$s.quote, %1$s.min_grade, %1$s.min_value) then ''minimum_not_in_quote''', v_old);
    if (length(v_def) - length(replace(v_def, v_new, ''))) / length(v_new) <> 1 then raise exception 'aer_matrix_machine_exclusions_v1 is not the expected text (%)', v_old; end if;
    v_def := replace(v_def, v_new, v_new || format(E'\n                      when exists (select 1 from jsonb_array_elements_text(coalesce(security.toolset_setting(''pipeline'', ''entry.scale_max''), ''[]''::jsonb)) x\n'
      || E'                                    where split_part(x, ''='', 1) = %1$s.grade_scale and %1$s.min_value > split_part(x, ''='', 2)::numeric) then ''scale_out_of_range''', v_old));
  end loop;
  execute v_def;
end $patch$;
