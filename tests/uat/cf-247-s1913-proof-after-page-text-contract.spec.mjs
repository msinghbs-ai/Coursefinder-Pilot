// Guards: a stored D74 proof made before the page's latest page text reading is proved again, so the quote re-check judges on the page text (fix to s1897 and s1911 under the Platform Admin approvals of 11 Dec 2026 18:40 and 22:56 / 23:06 / 23:07)
// CF-247 s1913. supabase/migrations/20261215230000_cf247_s1913_proof_after_page_text.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261215230000_cf247_s1913_proof_after_page_text.sql', 'utf8')

test('claim and ready treat a proof older than the page text as stale; live bodies md5-checked; each edit found once; nothing dropped', () => {
  expect(s).toContain("r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from p_sha")
  expect(s).toContain('c.proved_at >= v_fresh and c.proved_at >= security.d74_page_text_at_v1(pg.evidence_id, pg.sha))')
  expect(s).toContain('c.proved_at >= k.fresh and c.proved_at >= security.d74_page_text_at_v1(pg.evidence_id, pg.sha)))')
  expect(s).toContain("<> '2a15ef8585f7fc94b4451dc245f43138'")
  expect(s).toContain("<> 'dc8a33d3943b877037d65059cfbda564'")
  expect(s).toContain('is found % time(s)')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate\s)/i)
})
