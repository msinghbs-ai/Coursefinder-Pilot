-- CF-247 s1690 (S2-Dev-C, 6 Dec 2026; COORD-20261206-227 (d) and -230; C58): the scholarship holds target is read by its id, not as a keyed table.
--   s1669 registered pipeline.scholarship_publication_holds with key_columns {scholarship_id}. A target with key_columns is read only for
--   removals (s1632, security.pilot_write_receipt_target_v1), so S4-SCH's hold-reason corrections 99645 and 99646 came out
--   cannot_validate / key_target_not_removal on the post-deploy read-back (6 Dec 11:45 AEDT), instead of being compared with the hold row.
--   scholarship_id is the table's primary key, so the target is read by id_column scholarship_id with key_columns null.
--   This changes only that target row. No function is changed. The validator md5 changes (targets), so the standing jobs pause (R5) until the
--   post-deploy qualification passes. validator.recovery_writes and validator.unattended_writes stay 0.
-- Replaces: the s1669 target row for pipeline.scholarship_publication_holds (key_columns {scholarship_id}).
-- Retires: key_target_not_removal for scholarship hold receipts.
-- No new table, column, setting, function or job. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if not exists (select 1 from pipeline.pilot_write_validator_targets
                  where table_name = 'pipeline.scholarship_publication_holds' and key_columns = array['scholarship_id'] and id_column = 'scholarship_id') then
    raise exception 'CF247_S1690_PRECHECK: the holds target is not the s1669 row';
  end if;
  if not exists (select 1 from pg_constraint where conrelid = 'pipeline.scholarship_publication_holds'::regclass and contype = 'p'
                   and pg_get_constraintdef(oid) = 'PRIMARY KEY (scholarship_id)') then
    raise exception 'CF247_S1690_PRECHECK: scholarship_id is not the primary key of the holds table';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1690_PRECHECK: a validator write switch is on';
  end if;
end
$pre$;

update pipeline.pilot_write_validator_targets
   set key_columns = null,
       note = 'CF-247 s1669 (COORD-227 d), s1690: scholarship publication holds, read by scholarship_id (the primary key); a hold row carries no consumer of its own'
 where table_name = 'pipeline.scholarship_publication_holds' and key_columns = array['scholarship_id'];

do $post$
begin
  if exists (select 1 from pipeline.pilot_write_validator_targets where table_name = 'pipeline.scholarship_publication_holds' and key_columns is not null) then
    raise exception 'CF247_S1690_POSTCHECK: the holds target is still keyed';
  end if;
end
$post$;
