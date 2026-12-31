// Guards: CF-247 s2354 English-OverallWithStatedParts (COORD-S1 release 634): the reader answers the same invented statements as the database, only where the rule is set, and the migration
// holds no value, no name and no list of its own.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { ieltsNamedBlock, printedOn, englishChecks } from '../../supabase/functions/coverage-sweep/d74-proof.ts'

const SQL = fs.readFileSync('supabase/tests/s2354_english_stated_parts.sql', 'utf8')
const CASES = JSON.parse(SQL.slice(SQL.indexOf('$cases$') + 7, SQL.lastIndexOf('$cases$')))
const BASE = JSON.parse(SQL.match(/v_base constant jsonb := '([^']+)'/)[1])
const STOP = SQL.match(/v_stop constant text := '([^']+)'/)[1]
const MIG = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2354_english_stated_parts.sql')), 'utf8')
const SKILLS = ['listening', 'reading', 'speaking', 'writing']

for (const c of CASES) test('the reader answers as the database: ' + c.n, () => {
  const r = ieltsNamedBlock(c.t, { ielts_block: { ...BASE, stated_stop: STOP } }), before = ieltsNamedBlock(c.t, { ielts_block: BASE })
  const got = r?.complete !== true ? null : !r.stated_only ? 'four' : r.overall + '/' + SKILLS.filter((k) => r[k] != null).map((k) => k + ' ' + r[k]).join(' ')
  expect(got).toBe(c.want)
  if (c.q) expect(r.quote).toBe(c.q)
  if (r) expect(printedOn(c.t, r.quote)).toBe(true)
  expect(before?.stated_only).toBeUndefined()
  expect(before?.complete === true).toBe(c.want === 'four')
})

test('a skill the page does not state is no key of the proof', () => {
  const x = englishChecks({ international_view: true }, 'IELTS overall 6.5, writing 6.0', 'https://x.example/a', 2027, { ielts_block: { ...BASE, stated_stop: STOP }, english: { overall_range: [4, 9] } })
  expect(x.components).toEqual({ writing: 6 }); expect(x.minimum_band).toBe(6); expect(x.overall).toBe(6.5); expect(x.checks.block_incomplete).toBe(false)
  const y = englishChecks({ international_view: true }, 'IELTS overall 6.5, writing 6.0', 'https://x.example/a', 2027, { ielts_block: BASE, english: { overall_range: [4, 9] } })
  expect(y.components).toBe(null); expect(y.checks.block_incomplete).toBe(true)
})

test('the migration checks each function before and after, and holds no value and no name', () => {
  const sigs = (a) => [...MIG.slice(MIG.indexOf(`do $${a}$`), MIG.indexOf(`end $${a}$`)).matchAll(/\('(security\.[a-z0-9_]+\([^']*\))', '([0-9a-f]{32})'\)/g)].map((m) => [m[1], m[2]])
  expect(sigs('pre').length).toBe(7)
  expect(sigs('post').map((x) => x[0]).slice(0, 7)).toEqual(sigs('pre').map((x) => x[0]))
  expect(sigs('post').length).toBe(11)
  for (const [i, x] of sigs('pre').entries()) expect(sigs('post')[i][1]).not.toBe(x[1])
  const edit = MIG.slice(MIG.indexOf('do $edit$'), MIG.indexOf('end $edit$'))
  for (const [sig] of sigs('pre')) expect(edit).toContain(`('${sig}'`)
  expect(edit).toContain('is not found exactly once')
  expect(MIG).toContain('the new key holds a value')
  expect(MIG).not.toMatch(/insert into pipeline\.reader_rules\b/)
  expect(MIG.replace(/--.*$/gm, '')).not.toMatch(/https?:|\.edu|universit(y|ies) of/i)
})

test('fewer than four skills pass the proofs and the write gate only through the stored copy', () => {
  expect((MIG.match(/security\.english_stated_parts_proved_v1\((r\.id, r\.ev, t\.code, t\.ov, t\.comps|new\.course_id, new\.evidence_id, v_code, new\.overall_score, v_cs)\)/g) || []).length).toBe(2)
  expect(MIG).toContain("if v_provider is null or security.english_block_forms_v1(v_provider)->>'stated_stop' is null then return false; end if;")
  expect(MIG).toContain('r.evidence_sha256 = e.content_hash')
})
