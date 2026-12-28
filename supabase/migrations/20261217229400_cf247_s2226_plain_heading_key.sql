-- CF-247 s2226 AdmitNow-Field-AcademicEntry run 2 (COORD-S1 release 354 §1; Pilot #2632, draft): rule key all.section_plain_headings.
--   * The reader container's accordion operation (C1 op 4) also reads a plain heading's block as a section when this key names the heading kinds:
--     h2 to h6, or "bold" (a paragraph whose only content is one <strong> or <b>). The block runs to the next heading of the same or a higher level, or
--     to the end of the element that holds the heading. A course's own entry clause printed under a plain heading is then a section, selected by its
--     heading only (all.section_heading_patterns, aer.heading_sections), as an accordion panel is.
--   * The key is registered with label, help, kind, its allowed values (HTML heading element names and "bold": structural, not catalogue values), unit
--     and used_by, and no value. It is off when absent: every page reads exactly as before until a university's configuration names a kind (RULE 0 §2).
-- No catalogue value (no word, pattern, address or university). G3 untouched. No job, no setting. Nothing dropped or deleted. Spend: none.
-- Replaces: nothing
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2226-course-entry-clause-submit-contract.spec.mjs, tests/uat/cf-247-untether-c1-accordion-contract.spec.mjs.

set local lock_timeout = '5s';  -- fixed: lock wait for the key insert

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
select 'all', 'section_plain_headings', 'Plain headings read as sections',
       'The plain heading kinds whose blocks are read as sections, beside accordion panels: h2 to h6, or bold (a paragraph that is only one bold run). A block runs to the next heading of the same or a higher level. Only the heading selects a section (Section headings, aer heading sections). Empty or not set: no plain heading is read.',
       'enum_list', '["h2", "h3", "h4", "h5", "h6", "bold"]'::jsonb, 0, 'heading kinds', 'reader container op accordion (C1 op 4, s2226)', true, 640,
       'CF-247 s2226 AdmitNow-Field-AcademicEntry run 2 (release 354 §1)'
where not exists (select 1 from pipeline.reader_rule_keys r where r.field = 'all' and r.rule_key = 'section_plain_headings');

do $rb$
begin
  if not exists (select 1 from pipeline.reader_rule_keys where field = 'all' and rule_key = 'section_plain_headings' and value_kind = 'enum_list'
                    and allowed = '["h2", "h3", "h4", "h5", "h6", "bold"]'::jsonb and min_items = 0 and used_by is not null) then
    raise exception 's2226 read-back: all.section_plain_headings is not registered'; end if;
  if exists (select 1 from pipeline.reader_rules where field = 'all' and rule_key = 'section_plain_headings') then
    raise exception 's2226 read-back: a value was set by migration'; end if;
end $rb$;
