// Guards: CF-247 s2413 Probe-ExactTitle (PA-2027-01-02-2216; DELIVERY-CONTRACT.md section 5, engine test 2; GOLD2): UniScout's probe takes a page as the course's own by its code, else by the engine's one identity question, and only for that very course; every other caller of the vet keeps its answers.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2413_probe_exact_title.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2413_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const bodyOf = (fn) => code.match(new RegExp(`function security\\.${fn}\\([\\s\\S]*?as \\$function\\$([\\s\\S]*?)\\$function\\$`))[1]

test('the code first, then the identity question, and only for the course asked about', () => {
  const b = bodyOf('uniscout_probe_proof_v1')
  expect(b.indexOf('uniscout_own_code_kind_v1')).toBeLessThan(b.indexOf('course_identity_v2')); expect(b).toContain('i.course_id = p_course')
  expect(b).not.toMatch(/title/i)
})

test('the old vet asks the new one with "no"; the stage asks the new ones, counted', () => {
  expect(bodyOf('capture_vet_v1')).toContain('security.capture_vet_v2(p_course, p_text, p_mapping, false)')
  for (const n of ["(1, 5, $a$security.uniscout_probe_vet_v1(", "(2, 3, $a$security.uniscout_own_code_on_page_v1(", "(3, 1, $a$security.uniscout_own_code_kind_v1("]) expect(sql).toContain(n)
})

test('nothing goes, no job, no setting or profile is changed; no university is named', () => {
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger|column)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)|update\s+(pipeline|catalogue)\./i)
  expect(code).not.toMatch(/https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-/i)
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('the database proof covers every part', () => {
  const t = fs.readFileSync('supabase/tests/s2413_probe_exact_title.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', '(D)', "'NZ'", 'CF-DBTEST-PASSED s2413']) expect(t).toContain(k)
})
