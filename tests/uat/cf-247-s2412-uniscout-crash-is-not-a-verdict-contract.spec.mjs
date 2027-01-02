// Guards: CF-247 s2412 UniScout-CrashIsNotAVerdict (PA-2027-01-02-2216; DELIVERY-CONTRACT.md section 5, engine test 2): a view of a university's pages has failed only where its probe was judged; a run of ours that ended is no answer; a verdict names its view.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2412_uniscout_crash_is_not_a_verdict.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2412_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')

test('only a judged probe counts as a failed view', () => {
  expect(code).toMatch(/u\.state = 'failed' and u\.profile #> '\{probe,candidate\}' = c\.v\s+and jsonb_typeof\(u\.profile #> '\{probe,passed\}'\) = 'boolean'/)
})

test('a verdict keeps the view it was given on', () => {
  expect(code).toContain("jsonb_build_object('candidate', v_cand, 'pages', v_results, 'passed', v_all,"); expect(sql).toContain('is not found exactly once')
})

test('nothing goes, no job, no setting or profile is changed; no university is named', () => {
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger|column)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.|(update|insert\s+into)\s+(pipeline|catalogue)\./i)
  expect(code).not.toMatch(/https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-/i)
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
})

test('the database proof covers every part', () => {
  const t = fs.readFileSync('supabase/tests/s2412_uniscout_crash_is_not_a_verdict.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', '(D)', "'NZ'", 'CF-DBTEST-PASSED s2412']) expect(t).toContain(k)
})
