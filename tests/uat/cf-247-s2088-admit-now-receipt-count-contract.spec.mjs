// Guards: COORD-S1 release 81 (20 Dec 2026; Admit now, permanent on-demand tool): a university's receipts in the Admit now status are the
// receipts written (filled + replaced over its fields), not the rows examined; the examined count stays visible as 'examined'.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217192100_cf247_s2088_admit_now_receipt_count.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2088_admit_now_receipt_count.sql', 'utf8')

test('the status sums filled + replaced over the unit fields; the stored counter is examined', () => {
  expect(code).toContain("'d8baa594402252b727e6215b15b38ffe'")  // the live definition it was written against
  expect(code).toContain("'receipts', (select coalesce(sum(coalesce((u.counts->f->>'filled')::int, 0) + coalesce((u.counts->f->>'replaced')::int, 0)), 0)")
  expect(code).toContain('from unnest(u.fields) f),')
  expect(code).toContain("'examined', u.receipts,")
})

test('the rolled-back database test checks both numbers', () => {
  expect(DBT).toContain("if (u->>'receipts')::int <> v_want then")
  expect(DBT).toContain("if (u->>'examined')::int <> 999 then")
  expect(DBT).toContain('CF-DBTEST-PASSED s2088')
})

test('status read only: no write path, table or consumer API change; nothing dropped', () => {
  expect(code).not.toMatch(/drop |delete from|alter table|website_|zoho_|admit_now_chunk_v1|admit_now_links_v1|admit_now_intakes_v1/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})
