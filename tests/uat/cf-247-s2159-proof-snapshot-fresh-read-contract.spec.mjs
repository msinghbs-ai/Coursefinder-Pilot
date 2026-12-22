// Guards: S3-Build QA HOLD on #2480, 22 Dec 2026 04:20:52, second item (COORD-S1 release 122 §7): a fields_v1 submission that reads afresh carries
// a non-null job body whose proof block equals the university's snapshot; the all-reused submission stays a separate control. Rolled-back test
// only: supabase/tests/s2159_proof_snapshot_fresh_read.sql.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const DBT = fs.readFileSync('supabase/tests/s2159_proof_snapshot_fresh_read.sql', 'utf8')

test('the fresh case must read, carry a body and an equal, non-null proof block', () => {
  for (const k of ["for k in select unnest(array['fresh', 'all_reused']) loop",
    "case when k = 'fresh' then m || jsonb_build_object('s2159_note',",
    "(fresh) nothing was read under a new input hash",
    "(fresh) no dispatch body for a job that reads",
    "(fresh) the job body carries no proof block for the university",
    "is distinct from snap then raise exception '(fresh) the job''s proof block is not the university''s snapshot'",
    "raise exception 's2159: % of 2 cases ran'", 'CF-DBTEST-PASSED s2159'])
    expect(DBT).toContain(k)
})

test('no catalogue value and no transaction of its own', () => {
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
  expect(DBT).not.toMatch(/https?:\/\//)
  expect(DBT).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
  expect(DBT).not.toMatch(/temporary table|temp table/i)
})
