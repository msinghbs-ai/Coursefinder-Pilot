-- CF-247 s1633 (S2-Dev-B, 5 Dec 2026, Chat B; COORD-20261205-106 (3)(c); ruling C58): a validator route for locked_field_update_close.
--   The 37 locked_field_update_close receipts (S2-FI, FI-20261205-038; write labels d46_locked_update_closed and d46_locked_update_rejected) close
--   a row of pipeline.locked_field_updates (status, decision, applied_id). The validator had no route for them (cannot_validate / no_route).
--   (a) pipeline.locked_field_updates is registered as a value target keyed by id: it compares course_id, field, status, decision and applied_id,
--       its course is course_id, and it has no consumer read-back of its own (the value an applied update wrote has its own receipt).
--   (b) routes for the stable action code locked_field_update_close (C36) in areas fees and fees_intakes.
--   Every C58 check applies as for any value write: a receipt that cites no evidence or source is cannot_validate naming those parts.
--   Only configuration rows of this lane's own tables; the validator md5 changes with them, so any earlier qualification would not count (there
--   are none). validator.recovery_writes and validator.unattended_writes stay 0.
-- Replaces: nothing.
-- Retires: nothing.
-- No new table, job, setting or function. pipeline.locked_field_updates is only read. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if exists (select 1 from pipeline.pilot_write_validator_targets where table_name = 'pipeline.locked_field_updates') then
    raise exception 'CF247_S1633_PRECHECK: pipeline.locked_field_updates is already a validator target';
  end if;
  if (select count(*) from pg_attribute a where a.attrelid = 'pipeline.locked_field_updates'::regclass and a.attnum > 0 and not a.attisdropped
        and a.attname in ('id', 'course_id', 'field', 'status', 'decision', 'applied_id')) <> 6 then
    raise exception 'CF247_S1633_PRECHECK: pipeline.locked_field_updates lacks a compared column';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1633_PRECHECK: a validator write switch is on';
  end if;
end
$pre$;

insert into pipeline.pilot_write_validator_targets (table_name, id_column, kind, compare_keys, ignore_keys, course_column, consumer_scope, note)
values ('pipeline.locked_field_updates', 'id', 'value', '{course_id,field,status,decision,applied_id}', '{}', 'course_id', 'none',
        'CF-247 s1633: locked field updates (D46); a close receipt sets status, decision and applied_id; the value an applied update wrote has its own receipt');

insert into pipeline.pilot_write_validator_routes (area, write_like, entity_kind, table_name) values
  ('fees', 'locked_field_update_close', '', 'pipeline.locked_field_updates'),
  ('fees_intakes', 'locked_field_update_close', '', 'pipeline.locked_field_updates');
