// Guards: CF-247 s2290 Identity-CampusBlockOwnCode (COORD-S1 releases 471 section 1, 478 section 5): a course page shared with a named sister provider proves the page and the link, never a value.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2290_sister_provider_code.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_s2290_'))}`, 'utf8')
const B = (n) => fs.readFileSync(`tests/fixtures/s2290/${n}.before.sql`, 'utf8'), md5 = (t) => crypto.createHash('md5').update(t).digest('hex')
const pairs = [...M.matchAll(/a := \$a\$([\s\S]*?)\$a\$;\n\s+b := \$b\$([\s\S]*?)\$b\$;/g)].map((m) => [m[1], m[2]])
const apply = (t, ps) => ps.reduce((d, [a, b]) => { expect(d.split(a).length).toBe(2); return d.replace(a, () => b) }, t)

test('three functions change in four places and nowhere else; checked by md5 before and after', () => {
  expect(pairs).toHaveLength(4)
  const now = [apply(B('check'), pairs.slice(0, 2)), apply(B('disproof'), pairs.slice(2, 3)), apply(B('copy'), pairs.slice(3))]
  const pre = M.slice(M.indexOf('do $pre$'), M.indexOf('end $pre$;')), post = M.slice(M.indexOf('do $post$'))
  for (const n of ['check', 'disproof', 'copy']) expect(pre).toContain(md5(B(n)))
  for (const t of now) expect(post).toContain(md5(t))
})

test('the proof: only where the identity function held an unmatched code; one own code; every other an active course of a named sister, and of no other provider', () => {
  const f = M.slice(M.indexOf('create or replace function security.course_page_sister_identity_v1'), M.indexOf('comment on function security.course_page_sister_identity_v1'))
  for (const s of ["o.reason is distinct from 'contradiction_unmatched_code'", 'coalesce(cardinality(v_own), 0) <> 1', 'cardinality(s.p) = 1 and s.p[1] = any (v_sis)', 'jsonb_array_length(v_other) <> cardinality(v_codes) - 1', 'r.evidence_sha256 = e.content_hash']) expect(f).toContain(s)
})

test('no value writer asks it: the one identity function is not changed; the page check passes only when no other course here is bound to the page', () => {
  expect(M).not.toMatch(/pg_get_functiondef\('security\.course_identity/); expect(M).toContain('ev.shared and ev.n_other = 0 and security.course_page_sister_identity_v1')
})

test('housekeeping; no catalogue value', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/\bdrop\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|https?:\/\/|\.edu\b|\b\d{5,6}[A-Z]\b/i)
  expect(M).toMatch(/^-- Replaces: security\.course_page_check_v1/m); expect(M).toMatch(/^-- Retires: nothing$/m); expect(M).toMatch(/from public, anon, authenticated;/)
})
