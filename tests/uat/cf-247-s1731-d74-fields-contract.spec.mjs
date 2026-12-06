// Guards: D74 and COORD-20261207-311 require exact international fee and IELTS evidence, native writes and a checked provider-field batch.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213144500_cf247_s1731_d74_verified_fees_english.sql', 'utf8')

test('requires the existing exact course proof and published currency, amount and annual unit', () => {
  expect(migration).toContain('security.d74_course_pages_v1(p_provider,p_job)')
  expect(migration).toContain("f.output->'international_view' is distinct from 'true'::jsonb")
  expect(migration).toContain("'FEE_BASIS_UNPROVED'")
  expect(migration).toContain("'FEE_OUTSIDE_LEVEL_BAND'")
  expect(migration).toContain('security.native_fee_admit_v1(requests,fenced')
})

test('uses the sole English writer and gates new batches behind D57', () => {
  expect(migration).toContain('security.elr_det_record_v1')
  expect(migration).toContain("'ELR_NATIVE_EVIDENCE_UNBOUND'")
  expect(migration).toContain("'IELTS_COMPONENT_MINIMUM_UNPROVED'")
  expect(migration).toContain("b.state in ('awaiting_readback','stopped')")
  expect(migration).toContain('security.d74_validate_pending_v1')
  expect(migration).toContain("'d74_funnel',security.d74_funnel_v1")
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})
