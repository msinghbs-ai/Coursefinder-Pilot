// Guards: CF-247 PR-B B4 (COORD-20261209-020 and -023; PR-B approved by name 9 Dec 2026 17:45) and Rule 0 item 5: which Layer 4 field code is rerouted to which reader is the reader rule all.layer4_field_map, not a CASE in code; no row reroutes nothing.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const m = fs.readFileSync('supabase/migrations/20261214020300_cf247_prb_b4_layer4_field_map.sql', 'utf8')
const body = m.slice(m.indexOf('create or replace function security.layer4_adapter_field_v1'))

test('the map is read from all.layer4_field_map; no field code is written in code', () => {
  expect(body).toContain("security.reader_rule_v1(null, 'all', 'layer4_field_map', null)")
  expect(body).not.toMatch(/course_intake|course_english|provider_current_tuition_validation|\bcase\s+p_field_code/i)
  expect(body).toContain("in ('intakes', 'english', 'fee')")
  expect(body).toContain('having count(distinct')
  expect(m).toContain("'9b7ce4c5fd6727ee0cecddbdb0de59ac'")
  expect(body).toMatch(/language sql stable/i)
})
