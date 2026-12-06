// Guards: D74 D-5 retains Melbourne, Western Sydney and La Trobe first and rotates across ready providers and fields.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213146000_cf247_s1734_d74_provider_rotation.sql', 'utf8')

test('prioritises unserved target providers and returns each served scope to the rotation', () => {
  expect(migration).toContain('activity.last_batch_at is null and e.priority_rank is not null')
  expect(migration).toContain('activity.last_batch_at nulls first')
  expect(migration).toContain("m.module='intakes' and m.active_version is not null")
  expect(migration).toContain("m.module='fees' and m.active_version is not null")
  expect(migration).toContain('(b.reporting_year,b.field,b.provider_id)')
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})
