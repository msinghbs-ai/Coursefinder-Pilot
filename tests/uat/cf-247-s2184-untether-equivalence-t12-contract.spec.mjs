// Guards: CF-247 s2184 Untether-Equivalence (COORD-S1 release 193 §2; acceptance case T12): a reading of an older stored copy never replaces a fee proved from a newer copy of the same address (newer_copy_kept); copies are compared by when they were stored, and a newer copy still replaces an older value
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217222000_cf247_s2184_untether_equivalence_t12.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2184_untether_equivalence_t12.sql', 'utf8')

test('pre-flight: the replaced definition is the text read live, or the migration stops', () => {
  expect(code).toContain("md5(pg_get_functiondef('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure)) <> 'ceeb69a179735ecf5d5aac9647b546ed'")
})

test('the one fee writer keeps a value proved from a newer stored copy of the same address', () => {
  expect(code).toContain("if v_same is null and v_newer is null and nullif(r->>'evidence_id', '') is not null then")
  expect(code).toContain("and split_part(live.source_url, '#', 1) = split_part(mine.source_url, '#', 1) and live.created_at > mine.created_at")
  expect(code).toContain("'reason', case when v_older then 'newer_copy_kept' else 'newer_value_kept' end")
  expect(code).toContain('v_same := null; v_newer := null; v_older := false;')
  // the s1604 guard (a value written after the reading was taken) stays first
  expect(code).toContain("and greatest(x.created_at, coalesce(x.updated_at, x.created_at)) > (r->>'read_at')::timestamptz")
  expect(code.indexOf("> (r->>'read_at')::timestamptz")).toBeLessThan(code.indexOf('live.created_at > mine.created_at'))
})

test('housekeeping; no catalogue value; G3 untouched; nothing deleted; the rolled-back test covers each case', () => {
  expect(MIG).toMatch(/^-- Replaces: /m)
  expect(MIG).toMatch(/^-- Retires: /m)
  expect(code.match(/CREATE OR REPLACE FUNCTION/g)).toHaveLength(1)
  expect(code).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table)\b|\btruncate\b|create\s+temp/i)
  expect(code).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1/)
  expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\.|'\d{4}-\d{2}-\d{2}'/i)  // RULE 0 §5
  for (const k of ['(a)', '(b)', '(c)', '(d)']) expect(DBT).toContain(k)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED")
})
