// Guards: CF-247 B6 AdmitNow-Field-AcademicEntry, release 361 §1. A shortened quote must still trace to the complete clause on the same copy, even if a provenance property disappears.
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'

// Source contract for the rolled-back s2226 proof. The short-clause case
// cannot supply the assertions for the long one. No database calls.
const proof = readFileSync('supabase/tests/s2226_course_entry_clause_submit.sql', 'utf8')
  .replace(/--[^\n]*/g, '').replace(/\s+/g, ' ')
const cases = proof.split(/\bv_res\s*:=\s*security\.course_entry_clause_submit_v1\s*\(/i)
const longCase = cases.find(block => /^[^;]*\bv_long\b/i.test(block) && /v_row\.quote/i.test(block))

// Missing start with the right length and missing length with the right
// start must each fail. An ordinary inequality alone accepts both cases.
for (const [field, expected] of [['start', '1000'], ['length', 'v_width\\s*\\+\\s*150']]) {
  test('long quote rehearsal rejects absent or wrong clause ' + field, () => {
    expect(longCase, 'keep the distinct over-width write and read-back').toBeDefined()
    const value = "v_row\\.provenance\\s*->>\\s*'" + field + "'"
    const integer = '\\(\\s*' + value + '\\s*\\)\\s*::\\s*(?:int|integer)\\b'
    const target = '\\s*\\(?\\s*' + expected + '\\b'
    const compares = new RegExp(integer + '\\s+is distinct from' + target, 'i')
    const explicitNull = new RegExp('(?:' + value + '|' + integer + ')\\s+is null', 'i')
    const mismatch = new RegExp(integer + '\\s*(?:<>|!=)' + target, 'i')
    const fallback = new RegExp('coalesce\\(\\s*' + integer + '\\s*,\\s*(?:0|-1)\\s*\\)\\s*(?:<>|!=)' + target, 'i')
    const checks = longCase.match(/\bif\b[^;]+?\bthen raise exception\b/gi) ?? []
    const rejectsMissing = checks.some(c => compares.test(c) || fallback.test(c) || explicitNull.test(c))
    const rejectsWrong = checks.some(c => compares.test(c) || fallback.test(c) || mismatch.test(c))
    expect(rejectsMissing, 'a missing ' + field + ' must fail case G').toBe(true)
    expect(rejectsWrong, 'compare ' + field + ' with the original span, not the quote width').toBe(true)
  })
}
