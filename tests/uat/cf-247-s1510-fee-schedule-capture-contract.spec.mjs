// Guards: CF-247 s1510 (Platform Admin 1 Dec 2026 17:00 AEDT): fee-schedule-etl mode capture stores a registered schedule as evidence only (plain read,
// robots.txt respected, no Firecrawl, no fee read or written); a capture-only schedule (TAFE NSW 2027) is refused by dry_run and apply.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const W = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const SQL = fs.readFileSync('supabase/migrations/20261210111000_cf247_s1510_fee_schedule_capture.sql', 'utf8')
const cap = W.slice(W.indexOf('if (mode === "capture") {'), W.indexOf('if (mode === "dry_run" || mode === "apply"', W.indexOf('if (mode === "capture") {')))

test('s1510: capture reads once, respects robots.txt, never spends and never writes fees', () => {
  expect(W).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.([7-9]|[1-9][0-9])";/)  // v0.9.7 or later (s1602: v0.9.8)
  expect(cap).toContain('if (robotsDisallows(rb, su.pathname + su.search)) throw Error("robots.txt disallows the schedule; nothing captured");')
  expect(cap).not.toMatch(/fcClient|svc_fc_spend|firecrawl/i)
  expect(cap).not.toMatch(/svc_fee_schedule_apply|svc_fee_schedule_preview/)
  expect(cap).toContain('c.rpc("svc_fee_schedule_capture_v1"')
  expect(W).toContain('if (sc.captureOnly) throw Error("capture only: no extraction is registered for this schedule; use mode capture");')
  expect(fs.readFileSync('supabase/migrations/20261213039500_cf247_s1570_fee_schedule_registrations.sql', 'utf8')).toContain("('tafensw_he_2027', '00591E', 'https://cd.tafensw.edu.au/api/-/media/Files/PDFs/Fees/Higher-Education-Tuition-Fees-2027.pdf', 2027, 'annual',")  // s1570
})

test('s1510: the capture is registered as evidence only', () => {
  expect(SQL).toContain("'fees_written', false")
  expect(SQL).not.toMatch(/insert into catalogue\./i)
  expect(SQL).toContain('grant execute on function public.svc_fee_schedule_capture_v1(text, int, text, text, text, text, int, text) to service_role;')
  expect(SQL).toMatch(/-- Replaces: nothing\n-- Retires: nothing/)
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
