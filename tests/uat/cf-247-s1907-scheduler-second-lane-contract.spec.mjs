// Guards: a second scheduler lane (Platform Admin approval by name 11 Dec 2026 23:06/23:07, COORD-S1 brief item 2, parallel proof and judgement): lane B runs the targets of rollup group B beside lane A, made from the live tick (md5-checked), its own lock, a switch setting, catalogued, lane A limited to its own group
// CF-247 s1907. supabase/migrations/20261215170000_cf247_s1907_scheduler_second_lane.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261215170000_cf247_s1907_scheduler_second_lane.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')

test('approval quoted, housekeeping lines, nothing dropped, no address, no consumer object', () => {
  const s = sql()
  expect(s).toContain('APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 23:06 and 23:07 AEDT')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|procedure)|truncate)\b/i)
  expect(s).not.toMatch(/https?:\/\//)
  expect(s).not.toMatch(/website_v2_|website_edge_|zoho_edge_|website_api_v2_/)
})

test('lane B is the live tick for one group with its own lock; lane A keeps group A; the live body is md5-checked and each edit found once', () => {
  const s = sql()
  expect(s).toContain("'security.rollup_tick_v1()'::regprocedure) <> '4e0dbf60b192f5ab9b346fbdcdbae4cb'")
  expect(s).toContain("'PROCEDURE security.rollup_tick_group_v1(p_group text)'")
  expect(s).toContain("hashtext(''cf247:rollup_tick:'' || p_group)")
  expect(s).toContain("coalesce(t.rollup_group, ''A'') = p_group")
  expect(s).toContain("coalesce(t.rollup_group, ''A'') = ''A''")
  expect(s).toContain("'rollup.lane_b_on'")
  expect(s).toContain("is found % time(s)")
})

test('the lane B job is catalogued before it is scheduled and its command has no number', () => {
  const s = sql()
  const cat = s.indexOf("values ('rollup-scheduler-b'")
  const job = s.indexOf("cron.schedule('rollup-scheduler-b'")
  expect(cat).toBeGreaterThan(0)
  expect(job).toBeGreaterThan(cat)
  expect(s).toContain("$cmd$call security.rollup_tick_group_v1('B')$cmd$")
  expect("call security.rollup_tick_group_v1('B')").not.toMatch(/[(,]\s*\d/)                     // G2: no number passed in the command
})
