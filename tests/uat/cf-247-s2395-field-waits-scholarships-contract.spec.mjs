// Guards: CF-247 s2395 FieldWaits-ForPass part 3 (Platform Admin, 2 January 2027; DELIVERY-CONTRACT.md section 5, engine test 1): scholarships are a field of the one call, through the existing call; when they wait for a PASS an award is published only with one for exactly its present facts; nothing live is taken off.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2395_field_waits_scholarships.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2395_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`create (?:or replace )?function security\\.${fn}\\([\\s\\S]*?as\\s+(\\$\\w*\\$)([\\s\\S]*?)\\1`, 'i'))[2]
const go = bodyOf('admit_now_awards_go_v1'), done = bodyOf('admit_now_awards_done_v1'), step = bodyOf('admit_now_scholarships_v1')

test('stands on part 2; exact replacements; no table, function or row goes, no job', () => {
  expect(sql).toContain('s2394 goes first'); expect(sql).toContain('is not found exactly once')
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger|column)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)/i)
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('without the field in the list every award goes on at once', () => {
  expect(go.indexOf("then return p_awards")).toBeGreaterThan(0); expect(go.indexOf('then return p_awards')).toBeLessThan(go.indexOf('for s in'))
  expect(go).toContain("if w.state = 'passed' then v_go := v_go || s.id")
})

test('both routes that publish by themselves ask the gate before they publish', () => {
  expect(sql).toContain("v_all := v_ok; v_ok := security.admit_now_awards_go_v1(v_all, v_lane, not p_preview and p_step = 'publish');")
  expect(sql).toContain("v_ids := security.admit_now_awards_go_v1(v_ids, 'auto-publish', true);")
})

test('the facts a student reads are in the fingerprint', () => {
  for (const k of ["'name'", "'amount'", "'percentage'", "'maximum'", "'closes'", "'nationalities'", "'tiers'", "'courses'", "'courses_print'", "'audience'", "'description'", "'year'", "'study_start'", "'application'", "'fee_basis'", "'opens_precision'", "'closes_precision'", "'basis', t.basis", "'maximum', t.maximum_amount", "'notes', t.notes"]) expect(go).toContain(k)
})

test('the step only uses the existing call, and nothing here writes an award', () => {
  expect(step.match(/public\.svc_scholarships_admit_now_v1\(/g)).toHaveLength(3)
  for (const b of [go, done, step]) expect(b).not.toMatch(/(update|insert\s+into)\s+(scholarship|catalogue)\./i)
  expect(sql).toContain("'scholarships' = any (v_fields) and (v_scope <> 'universities' or jsonb_typeof(v_list) = 'string')")
})

test('no university or award is written in the engine', () => { expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i) })

test('the database proof covers every part', () => {
  const t = fs.readFileSync('supabase/tests/s2395_field_waits_scholarships.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', '(F)', "'AU'", 'CF-DBTEST-PASSED s2395']) expect(t).toContain(k)
})

test('the swap of a live entry text asks the same gate before the old text goes out, and keeps only the passed one', () => {
  const ask = bodyOf('admit_now_pass_ask_v1'), part1 = fs.readFileSync(dir + fs.readdirSync(dir).find((n) => n.includes('_s2393_')), 'utf8')
  const half = ask.slice(ask.indexOf('  insert into pipeline.admit_now_waiting_values as t'))
  expect(half.trim().length).toBeGreaterThan(400); expect(part1.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')).toContain(half.trim())
  expect(sql).toContain("v_why := security.admit_now_pass_ask_v1('entry_wording', v_course, 'admit now replace', v_proved)")
  expect(sql).toContain("perform security.admit_now_pass_done_v1('entry_wording', v_course")
  const t = fs.readFileSync('supabase/tests/s2395_field_waits_entry_swap.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', 'a live text was touched without a PASS', 'CF-DBTEST-PASSED s2395 swap']) expect(t).toContain(k)
})
