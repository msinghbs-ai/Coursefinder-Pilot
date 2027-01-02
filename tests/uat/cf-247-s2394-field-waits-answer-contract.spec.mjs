// Guards: CF-247 s2394 FieldWaits-ForPass part 2 (Platform Admin, 2 January 2027; DELIVERY-CONTRACT.md section 5, engine test 1): a named reviewer answers PASS or HOLD for exactly the value that was read, by its fingerprint; the asking lane never answers its own; no catalogue value is written here.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2394_field_waits_answer.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2394_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`create (?:or replace )?function public\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const list = bodyOf('svc_admit_now_waiting_v1'), pass = bodyOf('svc_admit_now_pass_v1')

test('stands on part 1; nothing dropped or scheduled', () => {
  expect(sql).toContain('s2393 goes first')
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)/i)
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('an answer covers one value only, by its fingerprint, and a HOLD says why', () => {
  expect(pass).toContain("when a->>'fingerprint' is distinct from w.fingerprint then 'ANOTHER_VALUE'")
  expect(pass).toContain("'HOLD_NEEDS_ITS_REASON'"); expect(pass).toContain("when w.state = 'written' then 'ALREADY_WRITTEN'"); expect(pass).toContain('for update')
})

test('only a named reviewer, and never the lane that asked', () => {
  expect(pass).toContain("security.pipeline_list_v1('admit_now.pass_reviewers'"); expect(pass).toContain("when lower(w.proposed_by) = v_who then 'OWN_PROPOSAL'")
  expect(code).toMatch(/revoke all on function public\.svc_admit_now_waiting_v1[\s\S]*from public, anon, authenticated/)
})

test('writes the line and one receipt, no catalogue value; the list only reads', () => {
  expect([...pass.matchAll(/\b(?:insert\s+into|update)\s+((?:pipeline|catalogue|ref|search|api)\.\w+)/gi)].map((m) => m[1])).toEqual(['pipeline.admit_now_waiting_values', 'pipeline.admin_control_events'])
  expect(list).not.toMatch(/\b(insert|update|delete)\b/i)
})

test('no university or value is written in the engine', () => { expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i) })

test('the database proof covers every part', () => {
  const t = fs.readFileSync('supabase/tests/s2394_field_waits_answer.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', "'AU'", "'NZ'", 'CF-DBTEST-PASSED s2394']) expect(t).toContain(k)
})
