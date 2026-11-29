// Guards: CF-247 s1391 (PC-20261130-0701-ACCELERATE): GDAM admits a course duration, delivery or international candidate, printed in its quote and proved on the bound page, through the existing Enrich fields writer (only into an empty field, never over a manual lock); held for qualification until released; no new writer, queue or table
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261201230000_cf247_s1391_gdam_course_attributes.sql'), 'utf8')

test('the live definitions are guarded and edited at anchors that occur once; nothing else moves', () => {
  for (const m of ['bee07766edfa2612e6ccac8a61f44ca0', 'fa372543b1ed9933d4d177f407b92b38', '7b983c4bcc70bc462f1426b4fc4b7cf5', 'c98541493682377fcf8e224241bb6cc4', 'fcd405f2accca2dd73346764fcd814ec', 'd70e0f95888e88745f77aff6779cbdd0']) expect(mig).toContain(`'${m}'`)
  expect(mig).toMatch(/does not occur exactly once/)
  expect(mig).toMatch(/post-check: open domains changed/)
  expect(mig).toMatch(/post-check: the Enrich fields writer changed/)
  expect(mig).not.toMatch(/cron\.schedule|drop (table|function|constraint)|create table (?!if not exists s1391)/i)
})

test('a course attribute goes to the Enrich fields writer as one item, after its value is found in its quote', () => {
  expect(mig).toContain("'course_attribute']::text[]")
  expect(mig).toMatch(/insert into pipeline\.field_enrich_items \(job_id, provider_id, course_id, field, state, source, value, quote, evidence_id, reason, attempts\)/)
  expect(mig).toMatch(/v_res := security\.enrich_apply_v1\(v_fe\)/)
  expect(mig).toMatch(/HELD:VALUE_NOT_IN_QUOTE: the ' \|\| \(v_f->>'field'\) \|\| ' is not printed in its quote/)
  expect(mig).toMatch(/\(no overwrite\)/)
  expect(mig).toMatch(/manual lock/)
  expect(mig).toMatch(/field is duration, delivery or international/)
})
