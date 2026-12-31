// Guards: CF-247 s2316 Intakes-RelookAfterCopyRead: a start held because its own copy was not read yet is looked at once more when that copy has a newer page reading.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2316_intakes_relook_after_copy_read.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_s2316_'))}`, 'utf8')
const LIVE = fs.readFileSync('tests/fixtures/s2316/intake_dates_plan_v3.live.sql', 'utf8')
const body = (t) => t.match(/AS \$function\$([\s\S]*)\$function\$/)[1], md5 = (t) => crypto.createHash('md5').update(body(t)).digest('hex')
const pairs = [...M.matchAll(/a := \$a\$([\s\S]*?)\$a\$;\n\s+b := \$b\$([\s\S]*?)\$b\$;/g)]
let now = LIVE
for (const [, a, b] of pairs) { expect(now.split(a).length).toBe(2); now = now.replace(a, () => b) }

test('one place of the live planner changes and nothing else; checked by md5 before and after', () => {
  expect(pairs).toHaveLength(1)
  expect(M.slice(M.indexOf('do $pre$'), M.indexOf('end $pre$;'))).toContain(md5(LIVE))
  expect(M.slice(M.indexOf('do $post$'))).toContain(md5(now))
})

test('only the "not read yet" hold wakes, and only for a good reading of its own copy newer than the hold', () => {
  const b = pairs[0][2].replace(/^\s*--.*$/gm, '').replace(/\s+/g, ' ')
  expect(b).toContain("and not (d.reason = 'held by the reader path gate: INTAKE_EVIDENCE_NOT_READ' and exists (select 1 from pipeline.reader_job_item_results z")
  expect(b).toContain("where z.evidence_id = i.evidence_id and z.route = 'fields_v1' and z.status = 'ok' and z.recorded_at > d.applied_at)))")
  // the hold's words are the ones the writer stores, and the relation is the one the gate reads
  expect(b.match(/held by the reader path gate/g)).toHaveLength(1)
  expect(b).toContain('and (d.next_revisit_at is null or d.next_revisit_at > now())')
})

test('gate and writer are not touched; housekeeping; no catalogue value', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/function security\.(intake_fill_gate|intake_dates_apply)/i)
  expect(code).not.toMatch(/\bdrop\b|\bdelete\s+from\b|\btruncate\b|\bgrant\b|create\s+temp|insert\s+into|update\s+(pipeline|catalogue)/i)
  expect(code).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/|\.edu\b|semester|trimester/i)
  expect(M).toMatch(/^-- Replaces: security\.intake_dates_plan_v3/m); expect(M).toMatch(/^-- Retires: nothing$/m)
})
