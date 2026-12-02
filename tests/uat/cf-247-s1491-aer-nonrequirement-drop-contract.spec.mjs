// Guards: CF-247 s1491 (prompt 2 Dec 2026 20:30 AEDT, reason 4 "not entry requirements"; 29 refused courses): the course reader drops a kept row matching the setting entry.nonrequirement_patterns under the non-holding reason not_requirement (the same patterns the database read check uses), a pattern JavaScript cannot compile is left out, real requirements are kept, and the worker reads that one setting through svc_worker_settings_v1 (md5-guarded)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { courseEntrySliceRows, entryNonRequirementPatterns } from '../../supabase/functions/coverage-sweep/course-entry.ts'

const pats = entryNonRequirementPatterns(['^this is an? [a-z ]*(program|programme|course|degree)', '\\mis (structured|suitable|designed) (to|for)\\M', '\\mLANTITE\\M', '^if you have qualifications from another country', '(broken['])
const page = 'Entry requirements\nThis degree is designed for students who have completed a three-year degree.\nA bachelor degree in a related discipline with a credit average.\nStudents must pass the LANTITE before placement.\nIf you have qualifications from another country See entry requirements for students from other countries.'

test('the database patterns compile to JavaScript (\\m and \\M are word edges); a broken one is left out', () => {
  expect(pats.map(String)).toEqual(['/^this is an? [a-z ]*(program|programme|course|degree)/i', '/\\bis (structured|suitable|designed) (to|for)\\b/i', '/\\bLANTITE\\b/i', '/^if you have qualifications from another country/i'])
  expect(entryNonRequirementPatterns(null)).toEqual([])
})

test('a non-requirement line is dropped as not_requirement (not a hold reason); the real requirement is kept', () => {
  const rows = [
    { kind: 'general_note', audience: 'all', quote: 'This degree is designed for students who have completed a three-year degree.' },
    { kind: 'prior_qualification', audience: 'all', quote: 'A bachelor degree in a related discipline with a credit average.' },
    { kind: 'general_note', audience: 'all', quote: 'Students must pass the LANTITE before placement.' },
    { kind: 'general_note', audience: 'all', quote: 'If you have qualifications from another country See entry requirements for students from other countries.' }]
  const r = courseEntrySliceRows({ rows }, page, { nonRequirement: pats })
  expect(r.rows.map((x) => x.quote)).toEqual(['A bachelor degree in a related discipline with a credit average.'])
  expect(r.dropped.map((d) => d.reason)).toEqual(['not_requirement', 'not_requirement', 'not_requirement'])
  const off = courseEntrySliceRows({ rows }, page, {})
  expect(off.rows).toHaveLength(4)
})

test('the worker passes the setting at every course read; the settings read gains one key, md5-guarded', () => {
  const ix = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
  expect(ix.match(/nonRequirement: entryNonRequirementPatterns\(ws\["entry\.nonrequirement_patterns"\]\)/g)).toHaveLength(3)
  const m = fs.readFileSync('supabase/migrations/20261212051000_cf247_s1491_worker_reads_nonrequirement_patterns.sql', 'utf8')
  expect(m).toContain("if md5(v_def) <> '328f0fae93ee68297e1f45f1ea5e427f' then")
  expect(m).toContain("or (s.toolset_key = ''pipeline'' and s.key = ''entry.nonrequirement_patterns''));")
  expect(m).toContain("raise exception 'post-check: the worker does not read entry.nonrequirement_patterns'")
  expect(m).toMatch(/^-- Replaces: nothing/m)
})
