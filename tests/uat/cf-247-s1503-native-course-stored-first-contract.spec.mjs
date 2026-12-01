// Guards: CF-247 s1503 (Standing Authority Charter 23 Nov 2026, Tier 1 fetch: the stored artifact first): native module native-l3-course-page reads a
// held copy of the linked entry-requirements page first and makes one $0 direct read only when none is held; a blocked site is never bypassed.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = fs.readFileSync('supabase/migrations/20261210070000_cf247_s1503_native_course_stored_first.sql', 'utf8')
const IX = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
const mode = IX.slice(IX.indexOf('if (mode === "native_l3_course_read")'), IX.indexOf('if (mode === "intake_verify")'))

test('s1503: the held copy is read before any direct read, within the verifier freshness', () => {
  const held = mode.indexOf('await rpc("svc_native_l3_course_stored_v1", { p_url: link })'), direct = mode.indexOf('const d = await readDirect(link);')
  expect(held).toBeGreaterThan(-1)
  expect(direct).toBeGreaterThan(held)
  expect(mode).toContain('if (!html) {')
  expect((mode.match(/readDirect\(/g) || []).length).toBe(1)
  expect(MIG).toContain("e.captured_at >= now() - make_interval(days => security.pipeline_num_v1('aer.stale_source_days', 90)::int)")
  expect(MIG).toContain("grant execute on function public.svc_native_l3_course_stored_v1(text) to service_role;")
  expect(MIG).toMatch(/-- Replaces: .+\n-- Retires: nothing/)
  expect(MIG).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})

test('s1503: a refused direct read is recorded as refused, never retried another way', () => {
  expect(mode).toContain('status: "refused", read_url: link, note: `direct read: ${d.status} (HTTP ${d.http ?? "none"})`')
  expect(mode).not.toMatch(/fcx\.|firecrawl|proxy/i)
})
