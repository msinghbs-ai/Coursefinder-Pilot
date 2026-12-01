// Guards: Platform Admin 1 Dec 2026 19:16 AEDT (S1-RM-Design s1513, standing rule "Self-Sustaining API & Key Governance"): every v3 call is logged with its own version and key, so Settings › API usage shows its use. The log casts the edge function's text request id to the uuid column (a value that is not a uuid is kept as null, never failing the row) and its byte count to the integer column; nothing else in the log changes.
// CF-247 S1513. supabase/migrations/20261210140000_cf247_s1513_v3_request_log_uuid.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = fs.readFileSync('supabase/migrations/20261210140000_cf247_s1513_v3_request_log_uuid.sql', 'utf8')

test('s1513 log: the request id is cast to uuid and the bytes to integer, guarded by the read definition', () => {
  expect(MIG).toContain("then p_request_id::uuid end")
  expect(MIG).toContain("p_request_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'")
  expect(MIG).toContain('least(p_bytes, 2147483647)::int')
  expect(MIG).toContain("'c9ac255d9c0ab93c863476f1ef544e7b'")
  expect(MIG).not.toMatch(/,\s*p_request_id\);/)  // the uncast text value that failed every insert
  expect(MIG).toMatch(/-- Replaces: .+\n-- Retires: nothing/)
})

test('s1513 post-check: the edge function\'s call writes its row inside a sub-transaction that is always rolled back; nothing is deleted', () => {
  expect(MIG).toContain("pipeline.api_request_log_v1('website', 'v3', 'website_developer_v3', 's1513_post_check', 200, 1, 0, 1, null, rid::text)")
  expect(MIG).toContain("'not-a-uuid'")
  expect(MIG).toContain("message = 's1513_rollback'")
  expect(MIG).not.toMatch(/^\s*delete\s+from/im)
})

test('s1513 edge functions: v3 logs through the public entry point with the request id it returns to the caller', () => {
  for (const fn of ['website-api-v3', 'zoho-api-v3']) {
    const src = fs.readFileSync(`supabase/functions/${fn}/index.ts`, 'utf8')
    expect(src).toContain('svc.rpc("api_request_log_v1"')
    expect(src).toContain('p_request_id: requestId')
  }
})
