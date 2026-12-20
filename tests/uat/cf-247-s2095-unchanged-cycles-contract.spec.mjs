// Guards: COORD-S1 release 88 (inside the approved on-demand engine item; generic): a cycle whose cohort is all UNCHANGED_EVIDENCE ends
// unchanged, not HELD:NO_READ_RESULT; a READY source always gets a reader job; the cycle's unchanged keys reach Admit now's per-field counts.
// The s2077 and s2081 negative controls stay.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217193200_cf247_s2095_unchanged_cycles.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2095_unchanged_cycles.sql', 'utf8')

test('item 1: only a cohort that is all unchanged with no job and no item ends unchanged (definition pinned)', () => {
  expect(code).toContain("'db219f108bddd4b8404964d941c4fb77'")
  expect(code).toContain("where z.key like '%:UNCHANGED_EVIDENCE' and z.value ~ '^[0-9]+$';")
  expect(code).toContain("if v_keys > 0 and v_unch = v_keys and jsonb_array_length(coalesce(cy.jobs, '[]'::jsonb)) = 0")
  expect(code).toContain("and coalesce((v_rc->>'items')::int, 0) = 0 and coalesce((v_rc->>'jobs')::int, 0) = 0 then")
  expect(code).toContain("'passed', true, 'note', 'all_unchanged'")
  // the failed-read branch is kept after it
  expect(code).toContain("  end if;\n  if coalesce((v_rc->>'results_ok')::int, 0) = 0 and (coalesce((v_rc->>'items')::int, 0) > 0 or v_keys > 0) then\n    v_stop := 'HELD:NO_READ_RESULT ('")
})

test('item 2: the cycle reads its READY pages even when filled; a job in flight joins only when it exists (definition pinned)', () => {
  expect(code).toContain("'7724765bd90e02414a4f556d1519da02'")
  expect(code).toContain("perform set_config('ondemand.skip_filled', 'off', true);")
  expect(code).toContain("where exists (select 1 from pipeline.reader_jobs rj where rj.id::text = q #>> '{}')")
})

test('item 3: Admit now adds the cycle\'s unchanged keys of the field to its unchanged count (definition pinned)', () => {
  expect(code).toContain("'a76609424a0af8c3e64439b340bfefe3'")
  expect(code).toContain("+ coalesce((select (y.sources->>(f || ':UNCHANGED_EVIDENCE'))::int from pipeline.mdg_cycles y where y.id = v_cycle), 0)")
})

test('the rolled-back database test covers the unchanged cycle and both failed-read controls', () => {
  for (const k of ["'an all-unchanged cycle did not end unchanged: % / %'", "'a READY key with no job was not held NO_READ_RESULT: % / %'",
    "'a cycle naming a missing job was taken as unchanged: % / %'", 'CF-DBTEST-PASSED s2095']) expect(DBT).toContain(k)
})

test('no university value, no drop or delete, no consumer API change', () => {
  expect(code).not.toMatch(/drop |delete from|website_|zoho_|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
