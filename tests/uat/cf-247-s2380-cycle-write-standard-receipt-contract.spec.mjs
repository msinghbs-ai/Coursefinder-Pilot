// Guards: CF-247 s2380 CycleWrite-StandardReceipt (rehearsal 1, fault F2; COORD-S1 release 665): each row an update cycle writes takes the standard write receipt, in the same transaction
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const file = readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2380_cycle_write_standard_receipt.sql'))
const sql = readFileSync(`supabase/migrations/${file}`, 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')

test('one guarded edit of the cycle, right after it records the rows; a fault is not swallowed', () => {
  expect(sql).toContain("is distinct from '613434bb9d411a2b34f537a631da59ec'")
  expect(sql).toContain('perform security.mdg_cycle_receipts_v1(p_cycle, jb::uuid);')
  expect(code).not.toMatch(/exception when/i)
  expect(code).not.toMatch(/\b(drop|truncate|delete from|create table|cron\.schedule)\b/i)
})

test('a receipt names the row, the course, the copy and its hash, and is never filed twice in one write', () => {
  for (const k of ["'contract', 'pilot_write_v1'", "'row_id', w.row_id", "'course_id', w.course_id", "'sha256', a.content_hash"]) expect(code).toContain(k)
  expect(code).toMatch(/not exists \(select 1 from pipeline\.admin_control_events e\s+where e\.created_at >= now\(\)/)
})

test('an older row does not claim it can be undone; callers without the service role are refused', () => {
  expect(code).toContain("jsonb_build_object('write', 'update', 'before_known', false, 'reversible', false)")
  expect(code).toContain('revoke all on function security.mdg_cycle_receipts_v1(uuid, uuid) from public, anon, authenticated;')
})
