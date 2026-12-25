// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 releases 148 item 2 and 176): v7.4.3 acceptance case T17 (publication unavailable, then restored) runs main's own fee writers, publisher and queue run on a scratch PostgreSQL: while the search document build is busy a fee is recorded once and both consumers agree on the last published answer; when it is back both answer the new value and the waiting revision is closed; a build that fails keeps no unpublished value; s2187 (COORD-S1 releases 209 §1 and 210 §1): a waiting revision is closed only when both consumers read back its course's future intakes and headline fee (condition 1 identity by a code no other course holds, condition 2 the receipt names the rows checked and both payloads' SHA-256, condition 3 a parked hold is read again only after its course or provider changed, condition 4 the batch is the setting publish.revision_close_batch)
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { runCase } from '../fixtures/untether-acceptance/pg.mjs'

const FEE = 'tests/fixtures/untether-acceptance/fee.sql'
const steps = (list) => [...new Set(list.map((s) => Number(/^T17\.(\d+) /.exec(s)[1])))]
const ALL = Array.from({ length: 14 }, (_, i) => i + 1)

test('T17: a fee written while publication is unavailable has one record, reaches both consumers once it is back, and its waiting revision is closed', () => {
  const passed = runCase('t17.sql', { set: 'publish', before: [FEE] })
  expect(steps(passed)).toEqual(ALL)
  expect(passed).toHaveLength(38)
})

test('T17 (b), condition 4: the batch is a registered setting read through pipeline_num_v1, and the job command is unchanged', () => {
  const mig = fs.readFileSync('supabase/migrations/20261217224000_cf247_s2187_t17_revision_readback.sql', 'utf8')
  expect(mig).toMatch(/values \('pipeline', 'publish\.revision_close_batch', 'Waiting revisions read back per queue run',[\s\S]*?'number', '100'::jsonb, 1, 1000, 'revisions',[\s\S]*?'security\.search_refresh_requested_v1'\)/)
  expect(mig).toContain("security.pipeline_num_v1('publish.revision_close_batch', 100)")
  expect(mig).toContain("v_rb->>'class' in ('course_not_served', 'ambiguous_code')")
  expect(mig).toContain("comment on table pipeline.refresh_revision_holds is")
  expect(mig).not.toMatch(/cron\.schedule|cron\.alter_job/)
})
