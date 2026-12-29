// Guards: CF-247 s2287 Binding-LinkHoldSeesDisproof (COORD-S1 release 473 section 5): the link writers' hold passes over an automatic refusal that the course's own code disproves now.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2287_link_hold_sees_disproof.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_s2287_'))}`, 'utf8')
const BEFORE = fs.readFileSync('tests/fixtures/s2287/hold.before.sql', 'utf8')
const md5 = (t) => crypto.createHash('md5').update(t.match(/AS \$function\$([\s\S]*)\$function\$/)[1]).digest('hex')
const pairs = [...M.matchAll(/a := \$a\$([\s\S]*?)\$a\$;\n\s+b := \$b\$([\s\S]*?)\$b\$;/g)]
const now = BEFORE.replace(pairs[0][1], () => pairs[0][2])

test('one condition changes and nothing else; checked by md5 before and after', () => {
  expect(pairs).toHaveLength(1); expect(BEFORE.split(pairs[0][1]).length).toBe(2)
  expect(M.slice(M.indexOf('do $pre$'), M.indexOf('end $pre$;'))).toContain(md5(BEFORE))
  expect(M.slice(M.indexOf('do $post$'))).toContain(md5(now))
})

test('only the automatic source is asked for its proof, live and not by its stored mark; every other hold stays where it was', () => {
  expect(now).toContain("case when r.source = 'binding_check' then security.page_refusal_disproof_v1(r.course_id, r.url) is null else true end limit 1;")
  expect(pairs[0][2]).not.toContain('signals')
  for (const s of ['pipeline.course_page_blocks', "'layer4_item'", 'security.course_held_v1', "'superseded'", "'retired'"]) expect(now.split(s).length).toBe(BEFORE.split(s).length)
})

test('housekeeping; no catalogue value', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/\bdrop\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|insert\s+into|\bupdate\s+(pipeline|catalogue)\./i)
  expect(code).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/|\.edu\b/)
  expect(M).toMatch(/^-- Replaces: security\.course_link_hold_basis_v1/m); expect(M).toMatch(/^-- Retires: nothing$/m)
})
