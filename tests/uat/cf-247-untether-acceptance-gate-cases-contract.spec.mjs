// Guards: UNTETHER-01 §6 Untether-Equivalence (approved by name 19 Dec 2026 20:15; COORD-S1 release 148 item 2 and release 154 D5): v7.4.3 acceptance cases MAINT-02, GATE-01, GATE-04 and GATE-05 have a rolled-back database case on the existing reader rule draft route, with no catalogue value and no temporary object
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const FILE = 'supabase/tests/untether_acceptance_rule_drafts.sql'
const SQL = fs.readFileSync(FILE, 'utf8')
const BODY = SQL.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('each acceptance case is named and checked on the existing draft route', () => {
  const cases = { 'MAINT-02': [1, 2, 3, 4], 'GATE-01': [5, 6, 7], 'GATE-04': [8, 9], 'GATE-05': [10, 11, 12] }
  for (const [id, steps] of Object.entries(cases)) {
    expect(SQL).toContain(id)
    for (const n of steps) expect(BODY).toContain(`out := array_append(out, '${id}.${n} `)
  }
  for (const fn of ['reader_rule_draft_save_v1', 'reader_rule_draft_review_v1', 'reader_rule_draft_activate_v1', 'reader_rule_draft_rollback_v1']) {
    expect(BODY).toContain(`security.${fn}(`)
  }
  // the refusals each case relies on: self review, stale base, stale live, replay
  expect(BODY).toContain("exception when sqlstate '42501' then null; end;")
  expect(BODY.match(/exception when sqlstate '40001' then null; end;/g)?.length).toBe(2)
  expect(BODY).toContain("raise exception 'CF-DBTEST-PASSED untether_acceptance_rule_drafts: % checks: %'")
})

test('the case is rolled back by the runner and holds no catalogue value or temporary object', () => {
  // scripts/ci/db-test.sh opens and rolls back the transaction; the file must not
  const outside = SQL.replace(/(\$[A-Za-z_]*\$)[\s\S]*?\1/g, '')
  expect(outside).not.toMatch(/^\s*(begin|commit|rollback|end)\s*;/im)
  expect(BODY).not.toMatch(/\bconcurrently\b|pg_temp|create\s+(temp|temporary)\b|delete\s+from|drop\s+/i)
  // RULE 0 §5: the provider and the keys are picked at run time; no UUID, address, course code or provider name
  expect(BODY).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(BODY).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b|\buniversity of\b/i)
  expect(BODY).toContain('order by p.id limit 1;')
})
