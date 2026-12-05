-- CF-247 s1665 (S2-Dev-C, 6 Dec 2026; validator lane; C58, R1): indexes for the validator's receipt lookups.
-- Renumbered from 20261213104500 to 20261213105000 (S2-Build's s1671 took 104500).
--   The validator looks up later pilot write receipts by the row they name (the superseded check since s1620, s1664's superseded_by_newer_write)
--   and by the receipt they cite (s1661 corrections: corrects_event, follow_up_of, original_write_event). pipeline.admin_control_events (about
--   83,000 rows, 161 MB; 17,087 pilot write receipts) has no index for any of them, so each lookup scans the table backwards from the newest id.
--   One validate call on a 4 Dec receipt took 546 ms on 6 Dec 05:45, and a recheck tick (up to 6 runs of 200 invalid receipts) ran past the
--   statement time-out. While a long recheck holds the run lock (R1), the 15-minute batch is refused.
--   (a) Partial btree indexes on the pilot write receipts only: (detail->>'row_id', id) and (detail->>'entity_id', id), with the exact receipt
--       predicate the validator uses, so the planner matches them.
--   (b) Partial btree indexes on the three citing keys, each only where the key is present: corrects_event, follow_up_of, original_write_event.
--   (c) A partial GIN index on detail->'superseded_row_ids' of pilot write receipts: the superseded loop (s1620) also matches a receipt that lists
--       the row there, and without an index for that branch the whole OR falls back to a table scan.
--   New indexes beside the existing ones. No column, trigger, function or row of this table changes. The validator md5 does not change (indexes
--   are not part of it), so the current qualification still counts.
-- Replaces: nothing.
-- Retires: table scans for the validator's receipt lookups.
-- No table, column, job, setting or function. Nothing dropped or deleted. Consumer APIs untouched (G3).

create index if not exists admin_control_events_pilot_row_idx
  on pipeline.admin_control_events ((detail->>'row_id'), id)
  where (detail->>'contract' = 'pilot_write_v1' or action = 'pilot_write_v1');
create index if not exists admin_control_events_pilot_entity_idx
  on pipeline.admin_control_events ((detail->>'entity_id'), id)
  where (detail->>'contract' = 'pilot_write_v1' or action = 'pilot_write_v1');
create index if not exists admin_control_events_pilot_superseded_rows_idx
  on pipeline.admin_control_events using gin ((detail->'superseded_row_ids'))
  where (detail->>'contract' = 'pilot_write_v1' or action = 'pilot_write_v1');
create index if not exists admin_control_events_corrects_event_idx
  on pipeline.admin_control_events ((detail->>'corrects_event'))
  where (detail->>'corrects_event') is not null;
create index if not exists admin_control_events_follow_up_of_idx
  on pipeline.admin_control_events ((detail->>'follow_up_of'))
  where (detail->>'follow_up_of') is not null;
create index if not exists admin_control_events_original_write_event_idx
  on pipeline.admin_control_events ((detail->>'original_write_event'))
  where (detail->>'original_write_event') is not null;

do $post$
begin
  if (select count(*) from pg_indexes where schemaname = 'pipeline' and tablename = 'admin_control_events'
        and indexname in ('admin_control_events_pilot_row_idx', 'admin_control_events_pilot_entity_idx', 'admin_control_events_pilot_superseded_rows_idx',
                          'admin_control_events_corrects_event_idx', 'admin_control_events_follow_up_of_idx', 'admin_control_events_original_write_event_idx')) <> 6 then
    raise exception 'CF247_S1665_POSTCHECK: an index is missing';
  end if;
end
$post$;
