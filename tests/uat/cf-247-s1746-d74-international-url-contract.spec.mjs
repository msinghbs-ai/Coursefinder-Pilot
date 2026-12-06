// Guards: COORD-322 and D74 require explicitly domestic official URLs to stay held in all three international field proof routes.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213152000_cf247_s1746_d74_international_url.sql', 'utf8')

test('gives the explicit domestic query parameter precedence while retaining normal binding and native evidence checks', () => {
  expect(migration).toContain("split_part(p_url,'#',1)~*'[?&]studentType=(dom|domestic)(&|$)'")
  for (const domain of ['intake', 'fee', 'english']) {
    expect(migration).toContain(`security.d74_${domain}_proofs_v1(uuid,uuid,integer)`)
  }
  expect(migration).toContain("'DOMESTIC_VIEW_SELECTED'")
  expect(migration).toContain("'OFFICIAL_COURSE_BINDING_MISSING'")
  expect(migration).not.toMatch(/\b(update|insert into) catalogue\./i)
})
