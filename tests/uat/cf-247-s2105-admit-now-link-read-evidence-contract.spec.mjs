// Guards: COORD-S1 release 93 §4 (Engine-ReaderGateMaintenance; S3-UniAdmit receipt 437908): Admit now writes an official link only when it is
// the exact stored address of the evidence it read; a different final address, a different fallback or a path-case variant is held before any
// write, receipt or refresh, ahead of the unchanged branch.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217194000_cf247_s2105_admit_now_link_read_evidence.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2105_admit_now_link_read_evidence.sql', 'utf8')

test('the live writer is edited where it was read; the read evidence address is compared exactly before the unchanged branch', () => {
  expect(code).toContain("pg_temp.cf_edit_def('security.admit_now_links_v1(uuid,uuid[],uuid,uuid)'::regprocedure, '94c3bf6f8c8e48bcfc7a6d7e98dc5577',")
  expect(code).toContain("where e.id = r.ev and regexp_replace(coalesce(e.source_url, ''), '#.*$', '') = regexp_replace(v_url, '#.*$', '')) then 'URL_NOT_THE_READ_EVIDENCE'")
  expect(code).not.toContain('course_link_norm_v1(e.source_url)')
})

test('the rolled-back database test plants each mismatch and the matching write', () => {
  for (const k of ["'(%) a link that is not the read page was not held: %'", "'(%) something was written for a held link'", "'(5) a locked course was written: %'",
    "'(5) a Layer 4 pending course was written: %'", "'(4) the matching link was not written: %'", "'(4) the receipt does not keep the previous address'",
    'CF-DBTEST-PASSED s2105']) expect(DBT).toContain(k)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|https?:\/\/[a-z]|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
