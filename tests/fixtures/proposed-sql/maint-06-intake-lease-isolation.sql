-- PROPOSED, not a migration (S2-Build-Tests to S1-Build, release 176; Untether-Equivalence, MAINT-06). S1-Build numbers and writes the migration.
-- Why: MAINT-06 asks that a lease held elsewhere never blocks unrelated work. When another worker holds one course's start date lease,
-- security.mdg_governed_begin_v1 leaves that course out, but security.d74_intake_batch_v1 still inserts its row. The write guard then raises
-- UNFENCED_GOVERNED_WRITE, which the insert's handler does not catch, so the whole batch is lost, healthy courses included. From
-- security.d74_intakes_tick_v1, which has no handler, the error ends the whole tick. The fee and deadline writers already keep it to one row.
-- What: a row of a course the batch could not claim is recorded as NATIVE_FENCE_OR_DUPLICATE, the reason the writer already uses for a fenced row and
-- the retry route already offers again when the lease clears (security.d74_row_retry_due_v1). Its siblings are written.
do $patch$
declare
  v_def text := pg_get_functiondef('security.d74_intake_batch_v1(uuid, uuid, integer, integer)'::regprocedure);
  v_old text := E'    if disposition=''ROW_SUPERSEDES'' then\n      begin';
  v_new text := E'    if disposition in (''ROW_VERIFIED'',''ROW_SUPERSEDES'') and coalesce(fenced->''held'',''[]''::jsonb) @> jsonb_build_array(jsonb_build_object(''course_id'',item.course_id)) then\n'
             || E'      disposition:=''NATIVE_FENCE_OR_DUPLICATE'';  -- the course is claimed by another owner: this row waits, its siblings go on\n    end if;\n' || v_old;
begin
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 'd74_intake_batch_v1 is not the expected text'; end if;
  execute replace(v_def, v_old, v_new);
end $patch$;
