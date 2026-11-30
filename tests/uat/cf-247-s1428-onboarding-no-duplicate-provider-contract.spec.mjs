// Guards: CF-247 s1428 (PC-20261130-S2-RM-END-TO-END DW-06.N1): the generic register onboarding writer never creates a duplicate provider; a provider already registered under the same code in any scheme, or with the same normalised name, in the country is a conflict
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261202053000_cf247_s1428_onboarding_no_duplicate_provider.sql'), 'utf8')

test('replaced only from its read definition, by one anchored edit of the new-provider step', () => {
  expect(mig).toContain("'ab40a5e686b0bd00db205cbcc40043d4'")
  expect(mig).toMatch(/the anchor in % does not occur exactly once/)
  expect(mig).not.toMatch(/cron\.schedule|create table|alter table|grant execute/i)
})

test('the same code in any scheme or the same normalised name is a conflict, never a second provider', () => {
  expect(mig).toContain('where p2.country_id=v_country and upper(pr2.registration_code)=v_pcode;')
  expect(mig).toContain("lower(regexp_replace(p3.canonical_name,'[^a-zA-Z0-9]+','','g'))=lower(regexp_replace(v_pname,'[^a-zA-Z0-9]+','','g'))")
  expect(mig).toMatch(/if v_s1428_n > 0 then\s+v_conflicts:=v_conflicts\+1;\s+continue;/)
  expect(mig).toMatch(/post-check: providers or courses changed/)
})
