// Guards: UNTETHER-01 phase 3 C1 (approved 19 Dec 2026 20:15): the rule key all.section_heading_patterns, named by the C1 accordion and list
// operations, is registered with no value; its value is configuration entered through C6.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217193400_cf247_s2099_c1_section_heading_key.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')

test('the key is registered once, as a pattern list, with no value', () => {
  expect(code).toContain("select 'all', 'section_heading_patterns', 'Section headings',")
  expect(code).toContain("'pattern_list', null, 0, 'patterns', 'reader container ops accordion and list (C1)'")
  expect(code).toContain("where not exists (select 1 from pipeline.reader_rule_keys r where r.field = 'all' and r.rule_key = 'section_heading_patterns');")
  expect(code).not.toMatch(/insert into pipeline\.reader_rules\b|reader_rule_set_v/)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
