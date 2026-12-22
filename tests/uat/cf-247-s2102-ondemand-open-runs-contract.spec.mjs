// Guards: COORD-S1 release 91 §1 (P0; Engine-ReaderGateMaintenance; MANDATE-V743 rule 6): an ended or non-on-demand open run never refuses an
// on-demand read (the run start's governed supersede ends a run that fetched nothing); a monitor event never starts a university run.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217193700_cf247_s2102_ondemand_open_runs_monitor_no_start.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2102_ondemand_open_runs.sql', 'utf8')

test('only an open on-demand run that has not ended is joined or refuses (definition pinned)', () => {
  expect(code).toContain("'84f5b0255c90e217c7efce47aa7a3ef3'")
  expect(code).toContain("and u.ended_at is null and u.template_key is not null and jsonb_typeof(u.stage_state->'ondemand') = 'object'")
})

test('a monitor event starts no run; its sources are marked for the next on-demand read; the start is registered retiring', () => {
  expect(code).toContain("'4653d272fbc82cf39b61d556b7990e87'")
  const after = code.slice(code.indexOf('$n2$'))
  expect(after.slice(0, after.indexOf('$n2$', 4))).not.toContain('insert into pipeline.university_runs')
  expect(code).toContain("'outcome',case when jsonb_array_length(marked)>0 then 'marked_for_ondemand' else 'source_removed' end")
  expect(code).toContain("'monitor event changed_pages run start'")
  expect(code).toContain("'retiring'")
})

test('the rolled-back database test covers each control', () => {
  for (const k of ["'an open changed_pages run refused the on-demand read: %'", "'the changed_pages run was not ended by the governed supersede: %'",
    "'an open on-demand run did not keep one writer: %'", "'a stale ended run refused the on-demand read: %'", "'a monitor event started a run or marked nothing: %'",
    'CF-DBTEST-PASSED s2102']) expect(DBT).toContain(k)
})

test('no catalogue value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
