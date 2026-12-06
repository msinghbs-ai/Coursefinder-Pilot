// Guards: COORD-321 and D74 D-8 require exact bound-link rechecks, four atomic course follow-ups and daily stored consumer visibility by provider.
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

test('reopens only old official-link holds for the exact active URL and retains the recheck disposition', () => {
  expect(migration).toContain('after insert or update of course_id,url,status,link_type,evidence_id on catalogue.course_links')
  expect(migration).toContain("d.reason='OFFICIAL_COURSE_BINDING_MISSING'")
  expect(migration).toContain('e.source_url=l.url')
  expect(migration).toContain('prior.row_number,prior.link_revision')
  expect(migration).toContain('q.source_batch_id<>new.batch_id')
  expect(migration).toContain('security.d74_official_link_recheck_ready_v1(p.id,j.id,p_year,f.field)')
})

test('fallback requires fenced text, a unique active printed CRICOS and the same retained capture', () => {
  expect(migration).toContain('e.content_hash=p_sha and e.storage_path is not null')
  expect(migration).toContain("cr.status='active'")
  expect(migration).toContain("t.status='ok' and i.fenced")
  expect(migration).toContain('where not exists(select from printed_code)')
  expect(migration).toContain('having count(distinct course_id)=1')
})
