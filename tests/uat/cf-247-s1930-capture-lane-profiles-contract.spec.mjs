// Guards: design change part A: a page capture uses its capture lane's Firecrawl format profile (configuration), a screenshot the profile asks for is stored beside the page at once and recorded on the evidence row, never a value source; the course page cycle's second capture after a failed vet uses lane course_cycle_retry; a lane with no profile sends the request it sent before (Platform Admin approval by name 12 Dec 2026 07:38 and 07:59)
// CF-247 s1930. supabase/migrations/20261216160000_cf247_s1930_capture_lane_profiles.sql, supabase/functions/ondemand-crawl/index.ts
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216160000_cf247_s1930_capture_lane_profiles.sql', 'utf8')
const f = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')

test('the capture request names its lane; the cycle retry has its own lane', () => {
  expect(s).toContain("'lane', coalesce(nullif(current_setting('cf.capture_lane', true), ''), 'capture_' || coalesce(nullif(p_via, ''), 'claude_session'))")
  expect(s).toContain("then ''course_cycle_retry'' else '''' end, true)")
  expect(s).toContain("perform set_config(''cf.capture_lane'', '''', true)")
  expect(s).toContain("<> '879574551be8849df462b1f3019ba1d3'")
  expect(s).toContain("<> '4caae7fe376bfb34c04af702817c74e5'")
})

test('ondemand-crawl uses the lane profile under its own logged use case and keeps a lane with no profile as before', () => {
  expect(f).toMatch(/const VERSION = "ondemand-crawl-v1\.(1[3-9]|[2-9][0-9])\.[0-9]+";/)
  expect(f).toContain('export function captureLaneProfiles(all: FcProfiles | null, lane: string): FcProfiles | null {')
  expect(f).toContain('lanes: prof ? { ondemand_page_capture: prof } : {}')
  expect(f).toContain('if (!prof && !overrides.length) return null;')
  expect(f).toContain('profiles: lane ? captureLaneProfiles(await fcProfilesFrom(c).catch(() => null), lane) : null')
  expect(f).toContain('use_case: "ondemand_page_capture"')
})

test('the screenshot is stored at once beside the page, capped by a setting, recorded, and never fails the capture', () => {
  expect(f).toContain('async function keepFormats(c: any, cap: Capture, path: string)')
  expect(f).toContain('ws.screenshot_max_mb')
  expect(f).toContain('`${base}.screenshot.')
  expect(f).toContain('svc_evidence_formats_attach_v1')
  expect(f).toContain('await keepFormats(c, cap, path).catch(() => null)')
})

test('no D74 function, no catalogue value, header lines, nothing dropped', () => {
  expect(s).not.toMatch(/function\s+security\.d74_/i)
  expect(s).not.toMatch(/https?:\/\//)
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
})
