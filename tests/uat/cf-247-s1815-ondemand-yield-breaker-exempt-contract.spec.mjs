// Guards: CF-247 s1815 (COORD-20261208-427 item 8; on-demand work is held only by the account's own limits, Platform Admin 12 Nov 2026 21:07; G2): a Cloudflare reader domain is exempt from the yield breaker only by its setting cloudflare_reader.breaker_exempt.<domain> (seeded for ondemand); the budget gates still apply.
// CF-247 s1815. supabase/migrations/20261213247400_cf247_s1815_ondemand_yield_breaker_exempt.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213247400_cf247_s1815_ondemand_yield_breaker_exempt.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping and the setting (label, range, unit, used_by)', () => {
  expect(M).toMatch(/^-- Replaces: public\.svc_cloudflare_reader_v1 as live on 8 Dec 2026 \(body md5 7726c036ff5d7fbdc635286370b9b6bf\)\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toMatch(/\('pipeline','cloudflare_reader\.breaker_exempt\.ondemand','[^']+',\s*\n\s*'[^']+',\s*\n\s*'number','1',0,1,'switch',\d+,'Services & limits','public\.svc_cloudflare_reader_v1'/)
  expect(body).toContain("('setting', 'cloudflare_reader.breaker_exempt.ondemand', 'Platform', 'Enrichment',")
})

test('the breaker skips a domain only by its setting; the edit is guarded and read back', () => {
  expect(body).toContain("if v_dom is not null and security.pipeline_num_v1('cloudflare_reader.breaker_exempt.' || v_dom, 0) < 1 then")
  expect(body).toContain("<> '7726c036ff5d7fbdc635286370b9b6bf' then")
  expect(body).toContain("raise exception 'post-check: the s1815 edit is not in the live body';")
  expect(body).not.toMatch(/v_dom\s*(=|<>)\s*'ondemand'/)
})
