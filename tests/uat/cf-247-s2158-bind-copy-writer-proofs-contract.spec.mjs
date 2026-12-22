// Guards: S3-Build QA HOLDs on #2479 (both), #2481 (writer run) and #2483, 22 Dec 2026 04:20:52 (COORD-S1 release 122 §1 to §4, release 116 §5(b)):
// a saved copy under a new number binds and the governed intakes writer admits the printed date from the chosen copy; a saved version with only its
// page view or only its fee block changed is refused no_read_under_declared_view with the binding unchanged; a mismatch row recovered by the bind
// is written by the governed writer, and a copy printing another course's code is refused and written nothing. Rolled-back test only:
// supabase/tests/s2158_bind_copy_writer_proofs.sql.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const DBT = fs.readFileSync('supabase/tests/s2158_bind_copy_writer_proofs.sql', 'utf8')

test('the five cases, each checked with the writer or its refusal', () => {
  for (const k of ["unnest(array['saved_copy_none_writer', 'saved_copy_page_view', 'saved_copy_fee_block', 'mismatch_none_writer', 'mismatch_other_code_writer'])",
    "when k in ('saved_copy_page_view', 'saved_copy_fee_block') then 'no_read_under_declared_view'",
    "is distinct from (k = 'saved_copy_none_writer') then",
    "w := security.reader_job_admit_intakes_governed_v2(jb, 's2158 rolled-back test', array[c]);",
    'x.start_date = d and x.evidence_id = e1',
    "(mismatch_other_code_writer) the governed writer wrote for the course from the refused copy",
    "raise exception 's2158: % of 5 cases ran'", 'CF-DBTEST-PASSED s2158'])
    expect(DBT).toContain(k)
})

test('each negative changes one block of the saved version and keeps the other', () => {
  expect(DBT).toContain("(saved_copy_page_view) the fee block changed")
  expect(DBT).toContain("(saved_copy_fee_block) the page view changed")
  expect(DBT).toContain("the saved version does not carry the same intakes block")
})

test('no catalogue value and no transaction of its own', () => {
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
  expect(DBT).not.toMatch(/https?:\/\//)
  expect(DBT).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
  expect(DBT).not.toMatch(/temporary table|temp table/i)
})
