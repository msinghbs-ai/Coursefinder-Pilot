// Guards: CF-247 s1966 Engine-TypedCandidateAdmission (Programme Control #2983; COORD-S1 #2995, #3085; S3-Release-QA #3036, #3079, #3107, #3145, #3218; S3-Build-DataOps #3078, #3106, #3141): only direct proof may be admitted, every field asked for has an outcome, each field stands alone, and a rule list never switches a provider on.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { T } from '../fixtures/s1966/qa-cases.mjs'
import { CASES, buildSql } from '../fixtures/s1966/outcome-cases.mjs'

const FILE = 'supabase/migrations/20261217171600_cf247_s1966_typed_candidate_admission_part1.sql', MIG = () => fs.readFileSync(FILE, 'utf8')

test('reader: no page S3-Release-QA used against it gives direct proof, and the plain good pages still do', () => {
  expect(T.length).toBeGreaterThan(170)
  for (const [name, records, right] of T) {
    const direct = records.filter((c) => c.proof.direct && !(name.startsWith('D12') && c.field === 'fees')).map((c) => c.field)
    expect([name, direct]).toEqual([name, right ? ['fees', 'intakes'] : []])
  }
})
test('a record always says whether it is direct proof and which words are left over, so a missing answer is never read as yes', () => {
  for (const [name, records] of T) for (const c of records) expect([name, typeof c.proof.direct, Array.isArray(c.proof.words)]).toEqual([name, 'boolean', true])
})
test('every field asked for has an outcome: the database test is the one these cases write', () => {
  expect(fs.readFileSync('tests/fixtures/s1966/typed-outcomes-test.sql', 'utf8')).toBe(buildSql())
  expect(new Set(CASES.flatMap((c) => [c[2], c[3]]))).toEqual(new Set(['admit', 'held', 'no_candidate', 'not_read']))
})
test('the outcome of a job starts from what was asked for, never from what came back', () => {
  const m = MIG(), f = m.slice(m.indexOf('function security.typed_job_outcomes_v1('), m.indexOf('revoke all on function security.typed_job_outcomes_v1'))
  expect(f).toContain('from want w\n')
  // each target is found by its evidence, page state, provider, course and year, and its result by its own job (S3-Build-DataOps #3106, #3141)
  for (const k of ["'provider_id' = w.p", "'course_id' = w.c", "'target_year' = w.y", "'job_id' = w.j", "'variant' is not distinct from w.v", "'fields_not_named'"]) expect(f).toContain(k)
  for (const w of ["'live_absent'", "'live_ambiguous'", "'target_not_named'", "'no_callback'", "'several_results'", "'callback_'", "'without_status'"]) expect(f).toContain(w)
  expect(m).toContain('add column if not exists requested_fields jsonb')
})
test('the decision functions read no table, write nothing, and nobody but the platform may call them', () => {
  const m = MIG()
  for (const n of ['typed_gate_v1', 'typed_fields_v1', 'typed_job_outcomes_v1']) {
    const f = m.slice(m.indexOf(`create or replace function security.${n}(`), m.indexOf(`revoke all on function security.${n}(`))
    expect([n, /\blanguage sql immutable\b/.test(f), /\b(from|join|into|update)\s+(pipeline|catalogue|public|ref)\./.test(f)]).toEqual([n, true, false])
  }
  expect((m.match(/^revoke all on function security\.typed_/gm) || []).length).toBe(4)
})
test('what may be written is the gate\'s own row with its place, never a bare value', () => {
  const m = MIG(), f = m.slice(m.indexOf('create or replace function security.typed_fields_v1('), m.indexOf('revoke all on function security.typed_fields_v1'))
  expect(f).toContain("jsonb_build_object('ordinal', g.ordinal, 'value', g.value, 'write_only', g.write_only)")
  expect(f).toContain("'record_without_value'"); expect(f).toContain("'typed_result_absent'")
})
test('a rule list never switches a provider on', () => {
  const m = MIG(), f = m.slice(m.indexOf('create or replace function security.typed_settings_v1('))
  expect(f).toContain("security.reader_rule_v1(null, 'fees', 'period_patterns', null)")  // the platform's first-year wording is read beside a university's own lists (Programme Control #3177)
  expect(f).toContain("select 'this university and field are not switched on' where p_switched_on is distinct from true")
  expect(f).toContain("is a shared list, not the university''s own")
})
test('housekeeping: Replaces and Retires lines, no job, nothing dropped or deleted, no catalogue value', () => {
  const m = MIG()
  expect(m).toMatch(/^-- Replaces: nothing$/m); expect(m).toMatch(/^-- Retires: nothing$/m)
  expect(m).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema)\b|\bdelete\s+from\b|cron\.schedule/i)
  expect(m).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b|\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b/i)
})
