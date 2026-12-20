// Guards: COORD-S1 release 84 (P0, 20 Dec 2026; on-demand engine item, follow-up to s2086): a burst started by a cycle that is no longer
// running (held or ended) is stepped by its own rules, so it ends when drained or past max_until and no longer holds the university's read.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217192000_cf247_s2087_held_cycle_bursts_end.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2087_held_cycle_bursts.sql', 'utf8')

test('the close function steps the draining bursts of held or ended cycles with the unchanged burst step', () => {
  expect(code).toContain("'931b7428d599152411adcf9e61ad52bd'")  // the s2086 definition it was written against
  expect(code).toContain("where b.state = 'draining' and b.requested_by like 'mdg_cycle:%'")
  expect(code).toContain("and exists (select 1 from pipeline.mdg_cycles y where b.requested_by = 'mdg_cycle:' || y.id::text and y.state in ('held', 'ended'))")
  expect(code).toContain("security.mdg_burst_step_v1(r.id, null)")
  expect(code).not.toMatch(/create or replace function security\.mdg_burst_step_v1/i)
})

test('the rolled-back database test: ended and held cycles release their bursts; a running cycle keeps its own', () => {
  for (const k of ['s2087 test A', 's2087 test B', 's2087 test C', 'CF-DBTEST-PASSED s2087']) expect(DBT).toContain(k)
  expect(DBT).toContain("if (select state from pipeline.mdg_bursts where id = bc) <> 'draining' then raise exception 'C (running cycle) burst was stepped'; end if;")
})

test('no university value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
