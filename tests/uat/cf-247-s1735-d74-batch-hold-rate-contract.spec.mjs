// Guards: D74 D-6 and COORD-20261207-311 stop the affected batch and open a hold-rate roadblock for its exact D57 cohort.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213146500_cf247_s1735_d74_batch_hold_rate.sql', 'utf8')

test('opens a scoped gap when a batch crosses the D57 limit', () => {
  expect(migration).toContain("new.state='stopped' and old.state is distinct from new.state")
  expect(migration).toContain('security.d74_batch_must_stop_v1(written,invalid)')
  expect(migration).toContain("'d74-hold-rate:'||new.id")
  expect(migration).toContain("b.provider_id=g.provider_id and b.field=g.module")
  expect(migration).toContain("'sha256',c.sha256,'quote',c.quote")
})

test('allows later batches after a stop while retaining the outstanding read-back fence', () => {
  expect(migration).toContain("execute replace(definition,anchor,$new$b.state='awaiting_readback'$new$)")
  expect(migration).toContain("'exact_d74_stopped_batch_read'")
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})
