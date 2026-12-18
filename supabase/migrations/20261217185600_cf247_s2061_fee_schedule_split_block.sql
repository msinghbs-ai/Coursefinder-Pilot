-- CF-247 s2061 Engine-FeeScheduleSplitBlock (Platform Admin approval by name, relayed by COORD-S1 release 37, admin #3762).
-- The fee-list reader (edge function fee-schedule-etl v0.9.30, split-block.ts) reads a list whose year and international audience are printed once for
-- the whole document and whose courses are blocks opened by a printed CRICOS code, each with one configured fee line. The wording is configuration:
-- these four reader rule keys (per university, set with security.reader_rule_set_v1) plus the existing fees.schedule_document_audience_patterns.
-- Their values are part of the fee-schedule Acceptance Rules digest (fees.schedule_*, s2042) carried on every receipt. No value is set here.
-- Replaces: nothing
-- Retires: nothing
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values
  ('fees', 'schedule_block_year_patterns', 'Fee list by course blocks: the document''s year line',
   'Per university: regular expressions (case ignored) naming {year} for the document''s own title line that states the fee year once for the whole list (before the first course block). A line matching with another year holds the list.',
   'regex_list', null, 0, 'patterns', 'fee-schedule-etl split-block.ts (s2061)', true, 44, 'CF-247 s2061'),
  ('fees', 'schedule_block_fee_patterns', 'Fee list by course blocks: the fee line label',
   'Per university: regular expressions (case ignored) naming {year} for the label printed directly before each course block''s one fee amount (for example an annual tuition fee label). Setting it turns on the block reading for that university''s lists. A block with none, more than one, or another year is held; totals are never read.',
   'regex_list', null, 0, 'patterns', 'fee-schedule-etl split-block.ts (s2061)', true, 45, 'CF-247 s2061'),
  ('fees', 'schedule_block_heading_patterns', 'Fee list by course blocks: course heading lines',
   'Per university: regular expressions (case ignored) for a course heading line. One printed between a block''s code line and its fee line holds that block.',
   'regex_list', null, 0, 'patterns', 'fee-schedule-etl split-block.ts (s2061)', true, 46, 'CF-247 s2061'),
  ('fees', 'schedule_block_end_patterns', 'Fee list by course blocks: block end lines',
   'Per university: regular expressions (case ignored) for a line that closes a course block before the next code (optional).',
   'regex_list', null, 0, 'patterns', 'fee-schedule-etl split-block.ts (s2061)', true, 47, 'CF-247 s2061')
on conflict (field, rule_key) do nothing;
