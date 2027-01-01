// Guards: CF-247 s2389 UniversityRun-FieldReason (COORD-S1 release 693, fault U2 of rehearsal 2): a field that a university run did not read says why and for how many courses, before and after the run
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'

const code = readFileSync('supabase/migrations/20261217231102_cf247_s2389_university_run_field_reason.sql', 'utf8').replace(/^\s*--.*$/gm, '')

test('exact replacements on the two live definitions, and nothing else', () => {
  for (const m of ['0e60277aff7b1e6b4f394c6c387c545f', 'f16fe806ecc790d6cdc305b21b162a41']) expect(code).toContain(m)
  expect(code).toContain('is not found exactly once')
  expect(code).toContain('more than the named places changed')
  expect(code).not.toMatch(/\b(drop|truncate|delete from|insert into|grant|revoke|cron\.)\b/i)
})

test('the reason is the run\'s own, with a number; the preview names the field and still asks for it', () => {
  expect(code).toContain("r.stage_state->'skipped'->>f")
  expect(code).toContain("'NOT_READ_' || btrim(split_part(v_why, ':', 1)), v_all")
  expect(code).toContain("when jsonb_typeof(h.value) = 'null' then to_jsonb(v_all)")
  expect(code.match(/'not_ready', v_not_ready\)/g)).toHaveLength(2)
})
