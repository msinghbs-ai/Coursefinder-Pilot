-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, release 176; Untether-Equivalence, T07). S1-Build numbers and writes the migration.
-- Why: since s2093 the shared fee writer (security.native_fee_admit_v1) replaces the old value of a slot itself. security.d74_fee_batch_v1 then runs its
-- own older replacement (s1805), finds no active row left, and undoes both: a changed fee is proved and never written (SUPERSEDE_ROLLED_BACK).
-- What: D74 still replaces what the shared writer left (another basis of the annual family), and rolls back only when an old value is still live.
-- For S1-Build to settle: security.d74_* text is part of the D74 build key; the replacement then has two receipts (fee_slot_replace and pilot_write_v1).
do $patch$
declare
  v_def text := pg_get_functiondef('security.d74_fee_batch_v1(uuid, uuid, integer, integer)'::regprocedure);
  a text[] := array[
    E'          get diagnostics sup_n=row_count;\n          if sup_n=0 or sup_n<>jsonb_array_length(sup_before) then raise',
    E'          select count(*) into sup_n from catalogue.course_fees f  -- s2093 may already have replaced them\n'
      || E'            where f.status=''active'' and f.id in (select (x->>''id'')::uuid from jsonb_array_elements(sup_before) x);\n'
      || E'          if sup_n>0 or jsonb_array_length(sup_before)=0 then raise'];
begin
  if (length(v_def) - length(replace(v_def, a[1], ''))) / length(a[1]) <> 1 then raise exception 'd74_fee_batch_v1 is not the expected text'; end if;
  execute replace(v_def, a[1], a[2]);
end $patch$;
