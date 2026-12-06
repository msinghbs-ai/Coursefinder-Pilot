// Guards: Charter 10.3 queues one set of downstream intents for each SHA-bound native official-link receipt.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213180500_cf247_s1747_d74_native_link_receipts.sql', 'utf8')

test('admits the native link event only through the exact active official link and retained SHA', () => {
  expect(migration).toContain("new.action='course_link_update' and new.detail->>'table'='catalogue.course_links'")
  expect(migration).toContain('security.d74_receipt_payload_active_v1(receipt.detail,course)')
  expect(migration).toContain("e.content_hash=receipt.detail#>>'{evidence,sha256}'")
  expect(migration).toContain('l.evidence_id=artifact')
  expect(migration).toContain("input_key:='link:'")
})

test('keeps historical replay within D74 admissions and the downstream helper private', () => {
  expect(migration.split('do $replay$')[1]).toContain("detail->>'by'='D74'")
  expect(migration).toContain('from public,anon,authenticated,service_role')
  expect(migration).not.toMatch(/\b(update|insert into) catalogue\./i)
})
