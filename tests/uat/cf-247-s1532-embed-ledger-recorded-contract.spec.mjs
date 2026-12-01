// Guards: CF-247 s1532 (SS-Programme-Control S1 addendum 2 Dec 2026 10:33 AEDT, P1 IQ-00676): a portal_search_embed call that recorded
// embeddings counts them as work in the worker ledger (it was marked idle with 0 items), and the rows already written are recounted.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const IX = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
const SQL = fs.readFileSync('supabase/migrations/20261211005000_cf247_s1532_embed_ledger_recorded.sql', 'utf8')

test('the embed reply carries recorded and no items, so the ledger counts recorded when items is absent', () => {
  const mode = IX.slice(IX.indexOf('if (mode === "portal_search_embed")'), IX.indexOf('if (mode === "scholarship_listing")'))
  expect(mode).toContain('return j({ ok: true, mode, batches, recorded, failed, tokens,')
  expect(SQL).toContain("+ coalesce(case when not (j ? 'items') and jsonb_typeof(j->'recorded') = 'number' then (j->>'recorded')::numeric end, 0);")
  expect(SQL).toContain("md5(pg_get_functiondef('security.worker_call_work_v1(text)'::regprocedure)) <> '79078cbb21c0a4ee55000218ade6d2a3'")
})

test('the rows already written are recounted from their own detail, and nothing is dropped or deleted', () => {
  expect(SQL).toMatch(/set items = \(l\.detail->>'recorded'\)::numeric::int/)
  expect(SQL).toContain("security.worker_call_work_v1('{\"items\":3,\"recorded\":3}') <> 3")
  expect(SQL).toContain('embed rows with work still idle')
  expect(SQL).toMatch(/^-- Replaces: security\.worker_call_work_v1/m)
  expect(SQL).toMatch(/^-- Retires: nothing\./m)
  expect(SQL).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(table|function)|\btruncate\b/i)
})
