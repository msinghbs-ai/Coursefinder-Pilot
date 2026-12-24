-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, release 176; Untether-Equivalence, GATE-04). S1-Build numbers and writes the migration.
-- Why: GATE-04 asks that a malformed child leaves its healthy siblings eligible. security.gap_read_settle_v1 keeps a bad receipt to itself, and a
-- refused submission is kept to its university. The decision loop of security.gap_controller_tick_v2 has no such guard: one course and field whose
-- decision raises an error undoes the whole run, for every university, and the next run meets the same pair again.
-- What: each pair is decided inside its own block. A pair that raises keeps nothing, is counted (actions.error) and sampled (progress.pair_errors,
-- at most 10), and the run goes on. A time-out still ends the run.
-- For S1-Build to settle: this adds one savepoint for each pair (up to gap.pairs_per_run); measure the run time before and after.
do $patch$
declare
  v_def text := pg_get_functiondef('security.gap_controller_tick_v2(integer, numeric, integer)'::regprocedure);
  a text[] := array[
    E'  v_part text; v_rk text;', E'  v_errs jsonb := ''[]''::jsonb;\n  v_part text; v_rk text;',
    E'    v_considered := v_considered + 1;\n', E'    v_considered := v_considered + 1;\n    begin  -- one pair''s error stays with that pair\n',
    E'      end loop;\n    end if;\n  end loop;\n\n  -- one stored-copy read submission', E'      end loop;\n    end if;\n'
      || E'    exception when others then\n      v_counts := jsonb_set(v_counts, ''{error}'', to_jsonb(coalesce((v_counts->>''error'')::integer, 0) + 1));\n'
      || E'      if jsonb_array_length(v_errs) < 10 then  -- fixed: a sample for the run record\n'
      || E'        v_errs := v_errs || jsonb_build_array(jsonb_build_object(''course_id'', p.course_id, ''attribute'', p.attribute, ''error'', left(sqlerrm, 200)));\n'
      || E'      end if;\n    end;\n  end loop;\n\n  -- one stored-copy read submission',
    E'''seeds'', v_seeds, ''reads_left'', v_reads_left, ''intended_build''', E'''seeds'', v_seeds, ''pair_errors'', v_errs, ''reads_left'', v_reads_left, ''intended_build'''];
begin
  for i in 1 .. 4 loop
    if (length(v_def) - length(replace(v_def, a[2 * i - 1], ''))) / length(a[2 * i - 1]) <> 1 then raise exception 'gap_controller_tick_v2 is not the expected text (%)', i; end if;
    v_def := replace(v_def, a[2 * i - 1], a[2 * i]);
  end loop;
  execute v_def;
end $patch$;
