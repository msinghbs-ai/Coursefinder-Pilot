// Guards: CF-247 s1520 (Platform Admin decision 1 Dec 2026 22:21 AEDT): an E16-skipped course description is offered again only when its course
// page is now proven, in bounded hourly batches through the existing on-demand description path; nothing is admitted and E13/E16 are unchanged.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210200000_cf247_s1520_cdesc_e16_reoffer.sql', 'utf8')
const fn = SQL.slice(SQL.indexOf('create or replace function security.cdesc_e16_reoffer_v1'), SQL.indexOf('comment on function security.cdesc_e16_reoffer_v1'))

test('only proven pages are offered, through the on-demand path, in a bounded batch', () => {
  expect(fn).toContain("security.pipeline_num_v1('batch.cdesc_e16_reoffer', 25)")
  expect(fn).toContain('if security.course_page_proven_v1(r.course_id) then v_ids := v_ids || r.course_id; end if;')
  expect(fn).toContain("security.cdesc_on_demand_v1('start',")
  expect(fn).toContain("'mode', 'fill'")
  expect(fn).not.toMatch(/insert into (catalogue|pipeline\.layer4)|update catalogue\./)
  expect(SQL).toContain("'46 * * * *', 'A', 50, true, 'live'")
  expect(SQL).toMatch(/comment on table pipeline\.cdesc_e16_reoffer_state is/)
  expect(SQL).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy|trigger)\b|\bdelete\s+from\b|\btruncate\b|cron\.(un)?schedule/i)
})
