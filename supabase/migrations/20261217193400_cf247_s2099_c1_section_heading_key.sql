-- CF-247 s2099 Untether-Core C1 rule key: all.section_heading_patterns (UNTETHER-01 phase 3, approved 19 Dec 2026 20:15; S2-Build's C1 accordion
-- operation, Pilot #2419, names it as NEW; S2-Build outbox 21 Dec 01:10 restart line "registration of all.section_heading_patterns").
--   * The key is registered with label, help, kind, unit and used_by, and no value. Every value is configuration (Rule 0 §2): set as a draft
--     through Untether-Core C6 (s2098) and activated after review, so nothing reads differently when this is applied.
--   * Every other key the C1 operations name is registered already, except all.table_column_roles: its value kind (map) waits on the Platform
--     Admin's paste file PASTE-S2075-MAP-VALUE-KIND.sql (a constraint replace the deploy refuses).
-- No catalogue value (no word, pattern or university). G3 untouched. Nothing dropped. Spend: none.
-- Replaces: nothing
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2099-c1-section-heading-key-contract.spec.mjs.

set local lock_timeout = '5s';  -- fixed: lock wait for the key insert

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
select 'all', 'section_heading_patterns', 'Section headings',
       'Patterns for the headings that select a section of a page (an accordion panel, a heading and the blocks under it). Only a heading selects a section; the words of a body never do.',
       'pattern_list', null, 0, 'patterns', 'reader container ops accordion and list (C1)', true, 639, 'CF-247 s2099 Untether-Core C1 (accordion, Pilot #2419)'
where not exists (select 1 from pipeline.reader_rule_keys r where r.field = 'all' and r.rule_key = 'section_heading_patterns');

do $rb$
begin
  if not exists (select 1 from pipeline.reader_rule_keys where field = 'all' and rule_key = 'section_heading_patterns' and value_kind = 'pattern_list' and used_by is not null) then
    raise exception 's2099 read-back: the key is not registered'; end if;
  if exists (select 1 from pipeline.reader_rules where field = 'all' and rule_key = 'section_heading_patterns') then
    raise exception 's2099 read-back: a value was set by migration'; end if;
end $rb$;
