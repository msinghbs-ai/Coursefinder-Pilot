// Guards: CF-247 s2329 Cycle-UpdateAllFields, fee lists: a changed amount of the same year replaces the live one, course by course, only while the update cycle is on.
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'

const sql = readFileSync('supabase/migrations/20261217231055_cf247_s2329_cycle_fee_list_same_year.sql', 'utf8')
const t = readFileSync('supabase/tests/s2329_cycle_fee_list_same_year.sql', 'utf8')
const fn = sql.slice(sql.indexOf('create function security.fee_list_replace_changed_v1'), sql.indexOf('comment on function security.fee_list_replace_changed_v1'))

test('ships off: the apply calls the replace only while the cycle is on, and never for a restricted list', () => {
  expect(sql).toContain("security.pipeline_num_v1('cycle.update_on', 0) >= 1 and v_refresh_problem is null and v_scope is null")
  expect(sql).toContain("s2329 read-back: the update cycle is not off"); expect(sql).not.toMatch(/value\s*=\s*'1'/)
})

test('only a fee that rests on an older copy of the same address is replaced, and a large change is held', () => {
  expect(fn).toContain('o.source_url = p_url and o.id <> a.id and o.captured_at < a.captured_at')
  for (const w of ['CHANGE_TOO_LARGE', 'LISTED_WITH_TWO_AMOUNTS', 'MORE_THAN_ONE_LIVE_FEE', 'ANOTHER_BASIS_OR_CURRENCY', 'MANUAL_LOCK', 'HELD:FENCED']) expect(fn).toContain(w)
  expect(fn).toContain("'cycle.fee_change_max_percent'")
})

test('one course is all or nothing: the old row goes off inside the block that the new one must complete', () => {
  const b = fn.slice(fn.indexOf('    begin\n'), fn.indexOf('exception when others'))
  expect(b.indexOf("set status = 'superseded'")).toBeGreaterThan(0); expect(b.indexOf('public.svc_fee_schedule_apply(')).toBeGreaterThan(b.indexOf("set status = 'superseded'"))
  expect(b).toContain('NEW_FEE_NOT_WRITTEN'); expect(b).toContain("'fee_slot_replace'"); expect(fn).not.toMatch(/delete\s+from/i)
})

test('closed to everyone but the service; the live definition is checked first; the proof rolls back', () => {
  expect(sql).toContain('from public, anon, authenticated'); expect(sql).toContain("is distinct from '1e9cc9502f4ff55d31af1f55106133c2'"); expect(sql).toContain('is not found exactly once')
  expect(t).toContain("raise exception 'CF-DBTEST-PASSED s2329: ")
})

test('every row of a course is counted before the course is compared with its live fee', () => {
  const g = fn.slice(fn.indexOf('for r in'), fn.indexOf('loop\n    if r.amounts > 1'))
  expect(g).toMatch(/jsonb_array_elements\(coalesce\(p_bound, '\[\]'::jsonb\)\) b\(x\) group by 1\) g\s+where exists/)
  expect(g).toContain('(g.amounts > 1 or z.amount is distinct from g.amount)')
  expect(t).toContain("when 1 then v_rows || jsonb_build_array(v_f) else jsonb_build_array(v_f) || v_rows end"); expect(t).toContain("is distinct from 'LISTED_WITH_TWO_AMOUNTS'")
})
