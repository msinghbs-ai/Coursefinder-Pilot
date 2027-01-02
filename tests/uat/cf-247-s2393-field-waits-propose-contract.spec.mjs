// Guards: CF-247 s2393 FieldWaits-ForPass part 1 (Platform Admin, 2 January 2027; DELIVERY-CONTRACT.md section 5, engine test 1): a proved value of a field in admit_now.pass_first_fields is proposed with its fingerprint and written only after a PASS for exactly that value; an empty list changes nothing.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2393_field_waits_propose.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2393_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`create (?:or replace )?function security\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const gate = bodyOf('admit_now_pass_gate_v1'), done = bodyOf('admit_now_pass_done_v1'), step = bodyOf('admit_now_named_step_v1'), proved = bodyOf('admit_now_value_proved_v1')

test('ships with an empty list, on the exact live step; nothing dropped or scheduled', () => {
  expect(code).toMatch(/'admit_now\.pass_first_fields'[\s\S]*?'list', '\[\]'::jsonb/)
  expect(sql).toContain("'7e05b139ca575016a9fd73e10e0dff26'")
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)/i)
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('a field that is not named goes on at once, before anything is read', () => {
  expect(gate.indexOf("security.pipeline_list_v1('admit_now.pass_first_fields', '[]'::jsonb)) then return null")).toBeGreaterThan(0)
  expect(gate.indexOf('then return null')).toBeLessThan(gate.indexOf('admit_now_value_proved_v1('))
  expect(done.indexOf('then return;')).toBeLessThan(done.indexOf('for w in'))
})

test('only a PASS for exactly this value lets the writer go on; a used or replaced line waits again', () => {
  expect(gate).toContain('on conflict (course_id, field, fingerprint)')
  expect(gate).toMatch(/case w\.state when 'passed' then null when 'held' then 'HELD_BY_REVIEWER' else 'WAITS_FOR_PASS' end/)
  expect(gate).toMatch(/when t\.state in \('written', 'replaced'\) then 'waiting'/)
  expect(gate).toContain("'FIELD_CANNOT_WAIT'")
  expect(gate).not.toMatch(/'passed'[^;]*decided_by = /)  // the gate never passes a line by itself
})

test('the gate stands before the writer, and the live value is checked after it, inside the course\'s own step', () => {
  const g = step.indexOf('security.admit_now_pass_gate_v1('), w = step.indexOf('security.admit_now_entry_clause_v1('), d = step.indexOf('security.admit_now_pass_done_v1('), x = step.indexOf('exception when others')
  expect(g).toBeGreaterThan(0); expect(g).toBeLessThan(w); expect(w).toBeLessThan(d); expect(d).toBeLessThan(x)
  expect(done).toContain('WRITTEN_WITHOUT_ITS_PASS')
})

test('the whole value is fingerprinted, the second conditions of an entry text with it', () => {
  expect(proved).toContain('security.entry_second_outcome_v1('); expect(proved).toMatch(/encode\(sha256\(convert_to\(v::text, 'UTF8'\)\), 'hex'\)/)
})

test('the lines are for the service alone, and no university or value is written in the engine', () => {
  expect(code).toContain('enable row level security'); expect(code).toMatch(/revoke all on pipeline\.admit_now_waiting_values from public, anon, authenticated/)
  expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
})

test('the database proof covers every part, at three universities of two countries', () => {
  const t = fs.readFileSync('supabase/tests/s2393_field_waits_propose.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', '(F)', '(G)', "'AU'", "'NZ'", 'CF-DBTEST-PASSED s2393']) expect(t).toContain(k)
})
