// Guards: CF-247 s1861 (COORD-20261208 16:46 item 4, from FB-FIX-A-1505 B1): security.d74_fee_proofs_v1 accepts an amount printed with cents and a trailing zero ("$34,432.50" for 34432.5; Swinburne 061755G); a whole amount keeps "34432" or "34432.00"; nothing else in the proof changes; not part of the read-back validator fingerprint; no consumer API change
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213293500_cf247_s1861_fee_proof_cents.sql', 'utf8')
const T = fs.readFileSync('tests/fixtures/s1861/s1861-tests.sql', 'utf8')

test('a guarded one-place edit of the amount pattern', () => {
  expect(M).toContain("if md5(d) not like '0cf302f0%' then raise exception 's1861 pre-check: security.d74_fee_proofs_v1'")
  expect(M).toContain("o := $o$replace(trim_scale(f.amount)::text,'.','[.]')||'([.]00)?(?![0-9.])'$o$;")
  expect(M).toContain("||case when f.amount <> trunc(f.amount) then '0?' else '([.]00)?' end||'(?![0-9.])'")
  expect(M).toContain("if k <> 1 then raise exception 's1861: anchor found % times', k;")
  expect(M).toMatch(/^-- Replaces: the amount pattern of security\.d74_fee_proofs_v1/m)
  expect(M).toMatch(/^-- Retires: nothing\.$/m)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\s/im)
  expect(M).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|validator\./)
  expect(T).toContain("e9d439e5-abfd-4583-a6e3-a19b85b3c73e")
})
