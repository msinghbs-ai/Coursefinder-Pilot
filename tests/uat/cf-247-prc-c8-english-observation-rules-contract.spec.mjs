// Guards: CF-247 PR-C C8 (COORD-20261209-026; PR-C approved by name 9 Dec 2026 17:45; expansion finding B2): the English module observation reads a quoted table row by its own header line and takes its overall and minimum-band wording from reader rules; no such words remain in code.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const m = fs.readFileSync('supabase/migrations/20261214030400_cf247_prc_c8_english_observation_rules.sql', 'utf8')
const f = m.slice(m.indexOf('create or replace function security.engine_english_policy_observation_v1'))

test('three keys are registered without values, and the live body is checked first', () => {
  for (const k of ['observation_overall_patterns', 'observation_minimum_patterns', 'observation_table_headers']) expect(m).toContain(`('english', '${k}'`)
  expect(m).not.toMatch(/insert into pipeline\.reader_rules\b/i)
  expect(m).toContain("'e31c6a72f5580eefa8e85820a0c74d4e'")
})

test('overall and minimum wording come from the rules; the written-in phrases are gone', () => {
  expect(f).toContain("security.reader_rule_v1(null,'english','observation_overall_patterns',null)")
  expect(f).toContain("security.reader_rule_v1(null,'english','observation_minimum_patterns',null)")
  expect(f).not.toMatch(/total score|no \(\?:individual \)\?|minimum\(\?: score\)\? in each/)
})

test('a table row takes its roles from the header line above it with the same cell count; values must be numbers; the test must still be named', () => {
  expect(f).toContain("security.reader_rule_v1(null,'english','observation_table_headers',null)")
  expect(f).toContain('continue when cardinality(hdr)<>cardinality(cells);')
  expect(f).toContain("split_part(r,'=',1) in ('overall','listening','reading','writing','speaking','min_each')")
  expect(f).toContain("if cells[k] !~ '^[0-9]+(?:[.][0-9]+)?$' then return null; end if;")
  expect(f).toContain('if names is distinct from array[test_code]')
})
