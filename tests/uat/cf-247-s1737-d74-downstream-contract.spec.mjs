// Guards: D74 D-8 and Charter 10.3 require four atomic course follow-ups and daily stored consumer visibility by provider.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213147500_cf247_s1737_d74_downstream_requests.sql', 'utf8')

test('admissions and retained exact course captures enqueue all four governed follow-ups', () => {
  expect(migration).toContain("('description'),('academic_entry'),('intakes'),('scholarships')")
  expect(migration).toContain('on conflict(course_id,domain,input_key) do nothing')
  expect(migration).toContain("new.storage_path like 'aer-artifacts/%'")
  expect(migration).toContain('l.url=new.source_url')
  expect(migration).toContain('after insert on pipeline.enrich_plan_runs')
})

test('uses actual latest stored Website and Zoho outcomes for the daily observation', () => {
  expect(migration).toContain("o.consumer->>'website'='showing' and o.consumer->>'zoho'='showing'")
  expect(migration).toContain('security.d74_receipt_payload_active_v1(r.payload,r.course_id)')
  expect(migration).toContain('pending_readback')
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
})
