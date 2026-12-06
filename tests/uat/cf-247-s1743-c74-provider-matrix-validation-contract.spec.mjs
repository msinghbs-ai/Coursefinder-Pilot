// Guards: COORD-282 C74 provider-minimum receipts pass D57 only for the same provider, admitted matrix run and exact retained official quote.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213150500_cf247_s1743_c74_provider_matrix_validation.sql', 'utf8')

test('requires the native provider minimum, the same workflow, and the exact quote, SHA and source', () => {
  expect(migration).toContain("matrix.matrix_kind='provider_minimum' and matrix.course_id is null")
  expect(migration).toContain("event.detail->>'batch'=u.id::text and event.detail->>'provider_id'=u.provider_id::text")
  expect(migration).toContain("item.verification#>>'{admission,writer}'='public.svc_entry_matrix_record'")
  expect(migration).toContain("proof->>'quote'=matrix.quote and proof->>'sha256'=copy.content_hash")
  expect(migration).toContain("security.provider_page_host_v1(u.provider_id,copy.source_url)='own'")
})

test('retains the validator proof route and leaves preview, publication and qualification under their governing services', () => {
  expect(migration).toContain("values('catalogue.provider_entry_matrix','id','value'")
  expect(migration).toContain("'c74_native_provider_receipt_missing'")
  expect(migration).toContain("security.brain_small_provider_c74_receipt_v1(p_run,b.receipt)")
  expect(migration).not.toMatch(/\b(perform|select)\s+security\.pilot_write_validator_qualify_v1\(/)
  expect(migration).not.toMatch(/\b(update|insert into) catalogue\.provider_entry_matrix/i)
})
