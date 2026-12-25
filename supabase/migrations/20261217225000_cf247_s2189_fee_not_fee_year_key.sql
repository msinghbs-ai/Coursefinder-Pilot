-- CF-247 s2189 Untether-Core (COORD-S1 release 212 §2 case 4 and §7): a fee schedule heading that prints an issue date beside the fee year
-- ("<fee year> ... Fees | <month> <other year>") proved no window and returned OTHER_YEAR, and no rule key could say that a printed phrase is not a
-- fee year. Untether-Core is a §6 name of V743-UNTETHER-PROGRAMME (UNTETHER-01 §5 to §8), approved by name by the Platform Admin.
--   * New generic reader rule key fees.schedule_not_fee_year_patterns (regular expression list, optional), registered here with no value. The C1
--     operation fee_schedule_block (op-fee-schedule-block.ts) takes each phrase it matches out of a line before reading the line's years, in
--     provenWindows (the heading and the document's audience line), boundary (OTHER_YEAR) and the row check (ROW_CONTRADICTS_HEADING) only.
--     With no value set, every year counts as before, so nothing reads differently when this is applied.
--   * A year after a month name is not skipped in general: a heading such as "commencing <month> <year>" names another cohort and still bounds. Only
--     the phrases a university's own value names are taken out; COORD-S1 sets each value as a provider rule row (Rule 0 §2).
-- No catalogue value: no university, word, month, pattern or year. G3 untouched. Nothing dropped or deleted. No job, no table, no setting.
-- Spend: none.
-- Replaces: nothing (new key beside the existing fee schedule keys)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2189-fee-not-fee-year-key-contract.spec.mjs; rolled-back database test supabase/tests/s2189_fee_not_fee_year_key.sql

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('fees', 'schedule_not_fee_year_patterns', 'Fee schedule: printed phrase that is not a fee year',
        'Patterns for a printed phrase whose year is not a fee year, for example the date a fee list was issued. The phrase is taken out of a heading, a boundary line or a row before its years are read, so it neither proves nor stops a table. Set it only for the exact phrase the university prints; a cohort phrase such as "commencing" a month and year still bounds a table.',
        'regex_list', null, 0, 'patterns', 'reader container op fee_schedule_block (C1), s2189', true, 636, 'CF-247 s2189 Untether-Core (COORD-S1 release 212 §2 case 4)')
on conflict do nothing;
