// Guards: CF-247 s1683 (D62 deploy verifier) a superseded fingerprint belongs to its later applied release, and unexpected current drift still raises a mismatch.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

test('the latest applied release owns each signature and missing migrations stay visible', () => {
  const sql = fs.readFileSync('supabase/migrations/20261213115000_cf247_s1683_release_verifier_ownership.sql', 'utf8')
  expect(sql).toContain('join supabase_migrations.schema_migrations h on h.version = r.migration_version')
  expect(sql).toContain('r.migration_version > manifest.migration_version and r.functions ? fingerprint.key')
  expect(sql).toContain('order by r.migration_version desc')
  expect(sql).toContain('left(actual, length(fingerprint.value)) <> fingerprint.value')
  expect(sql).toContain("'live', 'not applied'")
})

test('the s1681 E2 record pins all three definitions found at release', () => {
  const sql = fs.readFileSync('supabase/migrations/20261213113000_cf247_s1681_e2_release_record.sql', 'utf8')
  for (const signature of ['security.reconciler_tick_v1()', 'security.release_verify_v1(text)', 'security.workflow_retire_daily_cycle_v1()']) {
    expect(sql).toContain(signature)
  }
  expect(sql).toContain('md5(pg_get_functiondef(fingerprint.key::regprocedure)) <> fingerprint.value')
  expect(sql).toContain('on conflict (release) do nothing')
})
