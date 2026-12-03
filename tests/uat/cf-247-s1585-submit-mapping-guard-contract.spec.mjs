// Guards: CF-247 s1585 (DR-1 qualification finding, 3 Dec 2026): svc_ondemand_submit_v1 refuses a by_provider entry that is not a mapping object
// with patterns, so a reader job is never opened with an empty mapping.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261213048000_cf247_s1585_submit_mapping_guard.sql', 'utf8')

test('the submit guard is added in place after a definition check', () => {
  expect(M).toContain("'a10661594584e89a5cd2eb2128d267ab'")
  expect(M).toContain('each mapping in by_provider must be a mapping object with patterns')
  expect(M).toContain("jsonb_typeof(b.value) <> ''object'' or not (b.value ? ''patterns'')")
  expect(M).toMatch(/-- Replaces: public\.svc_ondemand_submit_v1/)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
