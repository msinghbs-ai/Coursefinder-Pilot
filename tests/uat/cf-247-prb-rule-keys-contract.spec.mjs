// Guards: CF-247 PR-B (COORD-20261209-020 and -023; PR-B approved by name 9 Dec 2026 17:45) and Rule 0 item 5: the PR registers its reader rule keys without values (COORD sets the global rows), and a global value first set creates its Settings screen row.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const m = fs.readFileSync('supabase/migrations/20261214020000_cf247_prb_rule_keys.sql', 'utf8')

test('eight keys are registered with their kind and reader, and no rule value is written', () => {
  for (const k of ["('fees', 'amount_forms'", "('fees', 'schedule_amount_cell_patterns'", "('fees', 'schedule_exclude_title_patterns'", "('fees', 'schedule_amount_range'",
    "('english', 'band_list_connectors'", "('english', 'ielts_band_group_patterns'", "('english', 'test_band_group_patterns'", "('all', 'layer4_field_map'"]) expect(m).toContain(k)
  expect(m).toContain('on conflict (field, rule_key) do nothing')
  expect(m).not.toMatch(/insert into pipeline\.reader_rules\b/i)
  expect(m).not.toMatch(/reader_rule_set_v1\s*\(\s*'global'/)
})

test('reader_rule_set_v1 creates the screen row of a key on its first global value, from the key registration', () => {
  expect(m).toContain("'6c58be6562910cb8349589cad307d835'")
  expect(m).toContain("from pipeline.reader_rule_keys k where k.field = p_field and k.rule_key = p_key")
  expect(m).toContain('on conflict (toolset_key, key) do update set value = excluded.value')
  expect(m).not.toMatch(/\bdrop\s+(function|table)\b/i)
})
