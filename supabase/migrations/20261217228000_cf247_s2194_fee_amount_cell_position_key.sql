-- CF-247 s2194 FeeSchedule-AmountCellPosition (COORD-S1 releases 223 §3, 224 §3, 231 §3 and 233 §1 (c); approved by name by the Platform Admin,
-- V743-DECISION-AUTHORITY.md "Platform Admin's answers to the pending list (26 Dec 2026)" item 1). One generic optional key, no university value:
--   * fees.schedule_amount_cell_position (number_pair [position, count], optional), registered here with no value at any scope. The C1 operation
--     fee_schedule_block (op-fee-schedule-block.ts, bindRows) reads it only for a row bound to its own proven heading:
--       - a row whose segment prints another number of amount cells than count is held, AMOUNT_CELL_COUNT_DIFFERS (a one-amount row in a two-amount
--         schedule is never read as the other amount: release 224 §3, draft 41's rows);
--       - where the registration's amount header cannot name the column, the position-th amount cell is the amount, read, range-checked and
--         unit-checked as the first cell is today (cases 15, 19 and 20); a cell that does not read is held, AMOUNT_CELL_UNREADABLE;
--       - where the amount header names a column, that rule stands as today (a header naming another column is held, never switched).
--     With no value set, every row reads as before, so nothing reads differently when this is applied. COORD-S1 sets each value as a provider rule
--     row through security.reader_rule_set_v1 (Rule 0 §2); the existing number_pair check (two numbers, lowest first) applies, and the operation reads
--     anything but two whole numbers 1 <= position <= count as no value.
--   * The operation change takes effect with the next reader image (HOLD c32e03af1086 kept). Merged only after Untether-Cutover (release 233 §1 (c)).
-- No catalogue value: no university, word, pattern, amount or position. G3 untouched. Nothing dropped or deleted. No job, no table, no setting.
-- No temporary objects. Spend: none.
-- Replaces: nothing (new key beside the existing fee schedule keys)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2194-fee-amount-cell-position-contract.spec.mjs; rolled-back database test supabase/tests/s2194_fee_amount_cell_position_key.sql

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('fees', 'schedule_amount_cell_position', 'Fee schedule: which amount cell of a row',
        'Two whole numbers: which amount cell of a fee row is the registration''s amount, counted from the course code, and how many amount cells such a row prints. Read only where the registration''s amount header cannot name the column. A row that prints a different number of amount cells is held, never read. Leave it empty where the header names the column or a row prints one amount.',
        'number_pair', null, 0, 'position, count', 'reader container op fee_schedule_block (C1), s2194', true, 637, 'CF-247 s2194 FeeSchedule-AmountCellPosition (COORD-S1 release 223 §3)')
on conflict do nothing;

do $post$
begin
  if not exists (select 1 from pipeline.reader_rule_keys where field = 'fees' and rule_key = 'schedule_amount_cell_position' and value_kind = 'number_pair') then
    raise exception 's2194 post-check: key'; end if;
end $post$;
