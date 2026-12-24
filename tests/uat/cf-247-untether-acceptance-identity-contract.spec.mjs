// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 release 148 item 2 and release 154 D5): v7.4.3 acceptance case GATE-02 (identity) has a rolled-back database case on the existing D74 identity routes, with every provider, copy and course picked at run time, no catalogue value and no temporary object
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const FILE = 'supabase/tests/untether_acceptance_identity.sql'
const SQL = fs.readFileSync(FILE, 'utf8')
const BODY = SQL.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('GATE-02 is checked step by step on the existing identity routes', () => {
  expect(SQL).toContain('GATE-02')
  for (const n of [1, 2, 3, 4, 5]) expect(BODY).toContain(`out := array_append(out, 'GATE-02.${n} `)
  // both routes are the live ones: the stored-copy match and the intake title binding
  expect(BODY).toContain('security.stored_copy_identity_v1(')
  expect(BODY).toContain('security.d74_intake_title_identity_v1(')
  // each failure case: shared title, conflicting registration, unmatched printed code (both halves), and title identity only where the mapping allows it
  expect(BODY).toContain("update catalogue.courses set canonical_title = ta where id = co;")
  expect(BODY).toContain('insert into catalogue.course_registrations (course_id, scheme, registration_code, status)')
  expect(BODY).toContain("update catalogue.course_registrations cr set status = 'inactive'")
  expect(BODY).toContain('security.d74_intake_title_identity_v1(pa, ea, v_code, ua) is not null')
  expect(BODY).toContain("#>> '{identity,rule}', 'cricos_or_title') <> 'cricos_or_title'")
  // the unmatched-code binding check runs while the title is still unique, before the shared-title change
  expect(BODY.indexOf('security.d74_intake_title_identity_v1(pa, ea, v_code, ua)')).toBeLessThan(BODY.indexOf('update catalogue.courses set canonical_title'))
  // a course under a manual lock is never touched
  expect(BODY.match(/not exists \(select from pipeline\.manual_locks l where l\.entity = 'course' and l\.entity_id = c\.id\)/g)?.length).toBe(2)
  expect(BODY).toContain("raise exception 'CF-DBTEST-PASSED untether_acceptance_identity: % checks: %'")
})

test('the case is rolled back by the runner and holds no catalogue value or temporary object', () => {
  // scripts/ci/db-test.sh opens and rolls back the transaction; the file must not
  const outside = SQL.replace(/(\$[A-Za-z_]*\$)[\s\S]*?\1/g, '')
  expect(outside).not.toMatch(/^\s*(begin|commit|rollback|end)\s*;/im)
  expect(BODY).not.toMatch(/\bconcurrently\b|pg_temp|create\s+(temp|temporary)\b|delete\s+from|drop\s+/i)
  // RULE 0 §5: providers, copies and courses are picked at run time; no UUID, address, course code or provider name
  expect(BODY).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(BODY).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b|\buniversity of\b/i)
  expect(BODY.match(/order by p\.id loop/g)?.length).toBe(3)
})
