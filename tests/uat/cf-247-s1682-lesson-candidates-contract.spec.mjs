// Guards: CF-247 s1682 (D62 E3) a retry or unchanged follow-up cannot count as another independently resolved hold.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

test('the detector retains each qualifying hold once and counts distinct evidenced fixes', () => {
  const sql = fs.readFileSync('supabase/migrations/20261213114000_cf247_s1682_lesson_candidates.sql', 'utf8')
  expect(sql).toContain('on conflict (hold_event_id) do nothing')
  expect(sql).toContain("e.detail->>'follow_up_of' = c.hold_event_id::text")
  expect(sql).toContain("e.detail->'before' <> e.detail->'after'")
  expect(sql).toContain("having count(distinct hold_event_id) >= ceil(security.pipeline_num_v1('rules.promote_after', 3))")
  expect(sql).toContain('group by provider_id, area, hold_action, reason_code, fix_action, field, method, mapping_version')
})
