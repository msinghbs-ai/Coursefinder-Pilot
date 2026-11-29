// Guards: CF-247 s1393 (PC-20261130-0804-S1-REVIEW): the GDAM course_attribute domain also admits a campus link (one of the provider's own campuses), a study level (ref.study_levels) and a field of study (ref.fields_of_study), each printed in its quote, through the existing Enrich fields writer; no match or a value not in its quote is held
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261201233000_cf247_s1393_gdam_campus_level_field.sql'), 'utf8')

test('the live definitions are guarded; the Enrich fields writer is unchanged', () => {
  for (const m of ['f2ea4897db24e3143fda7d77c44c90be', 'b132d6e009951cf5f868239a87e284a1', 'd70e0f95888e88745f77aff6779cbdd0']) expect(mig).toContain(`'${m}'`)
  expect(mig).toMatch(/post-check: the Enrich fields writer changed/)
  expect(mig).not.toMatch(/cron\.schedule|drop (table|function|constraint)|create table/i)
})

test('campus, level and field of study resolve to one reference row and must be printed in the quote', () => {
  expect(mig).toContain("'duration', 'delivery', 'international', 'campus', 'level', 'field_of_study'")
  expect(mig).toMatch(/from catalogue\.campuses cp\s+where cp\.provider_id = i\.provider_id/)
  expect(mig).toMatch(/if v_n <> 1 then/)
  expect(mig).toMatch(/from ref\.study_levels l/)
  expect(mig).toMatch(/from ref\.fields_of_study f/)
  expect(mig).toMatch(/if v_q !~\* \(case v_name/)
  for (const h of ['HELD:NO_MATCH', 'HELD:VALUE_NOT_IN_QUOTE: the campus', 'HELD:VALUE_NOT_IN_QUOTE: the study level', 'HELD:VALUE_NOT_IN_QUOTE: the field of study']) expect(mig).toContain(h)
})
