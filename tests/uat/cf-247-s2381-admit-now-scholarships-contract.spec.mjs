// Guards: CF-247 s2381 AdmitNow-Scholarships (S2-BUILD-FINISH-V743 §8c item 3): one university's scholarships on demand, through the existing reader and publishing checks; preview by default; no paid step, nothing taken off
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const file = readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2381_admit_now_scholarships.sql'))
const sql = readFileSync(`supabase/migrations/${file}`, 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')

test('it uses the existing reader and checks, and starts no paid step', () => {
  expect(code).toContain("'mode', 'scholarship_read'")
  expect(code).toContain('security.scholarship_publishability_for_v1(')
  expect(code).toContain('security.layer4_search_blocked_scholarships')
  expect(code).not.toMatch(/scholarship_ai_enqueue|scholarship_ai_fire|scholarship_discover'/)
  expect(code).not.toMatch(/\b(drop|truncate|delete from|create table|cron\.schedule)\b/i)
})

test('preview is the default, publishing follows the existing switch, and nothing is taken off', () => {
  expect(code).toMatch(/p_preview boolean default true/)
  expect(code).toContain("p_step = 'publish' and v_on and")
  expect(code).not.toMatch(/publication_status = 'withdrawn'/)
})

test('one receipt an award with the way back; only a lane key through the service', () => {
  expect(code).toContain("'contract', 'pilot_write_v1'")
  expect(code).toContain("'reverse', jsonb_build_object('publication_status', s.publication_status)")
  expect(code).toContain('from public, anon, authenticated;')
})
