// Guards: CF-247 s2270 Intakes-PlanAcceptsOwnCopyIdentity (COORD-S1 release 439 section 5): an address the page check cannot prove passes when the row's own stored copy is exactly this course.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2270_intakes_plan_own_copy.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const f = fs.readdirSync('supabase/migrations').find((x) => x.endsWith('_cf247_s2270_intakes_plan_own_copy_identity.sql'))
const sql = fs.readFileSync(`supabase/migrations/${f}`, 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2270_intakes_plan_own_copy.sql', 'utf8')

test('one function, checked before and after; nothing dropped, deleted, scheduled or temporary; no university or address', () => {
  expect(sql).toMatch(/^-- Replaces: security\.intake_dates_plan_v3/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  // edited in place: the live text is not restated (its older wording stays where it is), and the checksums before and after prove the one change
  expect(body).not.toMatch(/create or replace function/i)
  expect(body.match(/pg_get_functiondef\(/g)).toHaveLength(1)
  expect(body).toContain("is not found exactly once")
  expect(body).toMatch(/'ebfbf7bf8e7c6a91aba91f04eab09559'[\s\S]*execute replace\(d, a, b \|\| a\);[\s\S]*'2f05a06f2bbdc5657406e7d7cd467ec4'/)
  expect(body).toMatch(/s2270 pre-flight[\s\S]*s2270 read-back/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|cron\.(schedule|alter)/i)
  expect(body).not.toMatch(/https?:\/\/[a-z]|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-/i)
})

test('only an unproven answer is lifted, by the row\'s own copy proving exactly one course, this one; a refusal is never lifted', () => {
  expect(body).toContain("if v_chk->>'verdict' = 'unproven' and coalesce((select count(*) = 1 and bool_and(ci.course_id = r.course_id) from security.course_identity_v2(r.provider_id, r.evidence_id) ci), false) then")
  expect(body).toContain("if v_chk->>'verdict' is distinct from 'pass' then reason := 'page not proved")
  expect(body).not.toMatch(/= 'refuse'/)
})

test('the database proof reads refusals too, puts each planned fill to the gate and writes through the live step', () => {
  for (const s of ['security.intake_fill_gate_v2', 'security.intake_dates_apply_v1', "r ->> 'v' = 'refuse'", 'filled without proof', 'CF-DBTEST-PASSED s2270']) expect(dbt).toContain(s)
})
