// Guards: CF-247 s2254 EntryClause-FirstFillByAudience (COORD-S1 release 440 §3): a course whose live entry rows are all for another audience can take its first row for the audience the clause writer writes; the other rows are never written; a row for the same audience or for all still holds; both the proofs and the submit route follow the one rule.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2254_entry_clause_first_fill_audience.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const dir = 'supabase/migrations/', file = (n) => fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes(n)), 'utf8')
const sql = file('_s2254_'), code = sql.replace(/^--.*$/gm, '')
const md5 = (s) => crypto.createHash('md5').update(s).digest('hex')
const places = [...sql.matchAll(/\((\d), '(security\.\w+)\([^']*\)',\s*\$a\$([\s\S]*?)\$a\$,\s*\$b\$([\s\S]*?)\$b\$\)/g)].map((m) => ({ o: Number(m[1]), fn: m[2], a: m[3], b: m[4] }))
const submit = file('_s2226_course_entry_clause_submit').match(/create or replace function security\.course_entry_clause_submit_v1\([\s\S]*?as (\$\w+\$)([\s\S]*?)\1/i)[2]

test('the submit route: the live definition with each place found exactly once becomes the definition the read-back names', () => {
  expect(places.map((p) => p.o)).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9])
  expect(code.slice(code.indexOf('$pre$'), code.lastIndexOf('$pre$'))).toContain(md5(submit))
  let s = submit
  for (const p of places.filter((x) => x.fn.endsWith('submit_v1'))) { expect(s.split(p.a).length, `place ${p.o}`).toBe(2); s = s.replace(p.a, () => p.b) }
  expect(code.slice(code.indexOf('$post$'))).toContain(md5(s))
  // no live-row check of the route is left that looks at every audience
  for (const m of s.matchAll(/from catalogue\.course_entry_requirements q[\s\S]{0,260}?q\.status = 'active'[\s\S]{0,160}/g)) expect(m[0]).toContain('security.entry_audience_meets_v1(q.audience, v_aud)')
  expect(s.match(/'international'(?!,)/g)).toHaveLength(1)  // the audience is named once, in v_aud
})

test('the proofs: only the live-row check changes, and it asks the same rule for the audience the route writes', () => {
  const p = places.filter((x) => x.fn.endsWith('proofs_v1'))
  expect(p).toHaveLength(2)
  expect(p[0].b.startsWith(p[0].a)).toBe(true)
  expect(p[0].b).toContain("v_aud constant text := 'international'")
  expect(places[2].b).toContain("v_aud constant text := 'international'")
  expect(p[1].b.replace(/\n\s+and security\.entry_audience_meets_v1\(q\.audience, v_aud\)\) then 'ENTRY_ALREADY_LIVE' {2}-- CF-247 s2254$/, ") then 'ENTRY_ALREADY_LIVE'")).toBe(p[1].a)
  expect(sql).toContain('is not found exactly once')
})

test('the rule: same audience, or either for all; an unknown audience always holds; closed to the browser roles', () => {
  expect(code).toContain("select coalesce(p_live = p_new or 'all' in (p_live, p_new), true)")
  expect(code).toContain('revoke all on function security.entry_audience_meets_v1(text, text) from public, anon, authenticated;')
})

test('nothing dropped, switched or admitted; no consumer function, setting, temporary object or catalogue value', () => {
  expect(code).not.toMatch(/\bdrop\s+|\btruncate\b|\bdelete\s+from\b|create\s+temp|alter\s+table|create\s+table/i)
  expect(code).not.toMatch(/website_v\d_|website_edge_|zoho_|\bapi\.|cron\.|platform_toolset_settings|reader_rule_set_v1|\bupdate\s+\w+\./i)
  expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-|\b\d{6}[A-Z]\b|https?:\/\//i)
})

test('the rolled-back test covers every live domestic-only course it can reach, the feeds, the untouched rows, the holds and the reverse', () => {
  const t = fs.readFileSync('supabase/tests/s2254_entry_clause_first_fill_audience.sql', 'utf8')
  for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', '(F)', 'a domestic row changed', 'OTHER_LIVE_ENTRY_ROWS', 'LAYER4_PENDING', 'MANUAL_LOCK', 'course_entry_row_withdraw_v1', 'entry_course_payload_v1', 'CF-DBTEST-PASSED s2254']) expect(t).toContain(k)
  expect(t).not.toMatch(/create\s+temp|\b\d{6}[A-Z]\b/i)
})
