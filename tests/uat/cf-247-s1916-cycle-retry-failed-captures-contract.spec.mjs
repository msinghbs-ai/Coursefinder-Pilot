// Guards: the course page cycle tries a failed, refused or host-held capture again after course_cycle.retry_failed_hours, and the page capture worker accepts the cookie names the platform check accepts (fix to s1905 and s1914 under the Platform Admin approvals of 11 Dec 2026 22:56 and 23:06/23:07)
// CF-247 s1916. supabase/migrations/20261216020000_cf247_s1916_cycle_retry_failed_captures.sql; supabase/functions/ondemand-crawl/index.ts
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216020000_cf247_s1916_cycle_retry_failed_captures.sql', 'utf8')
const e = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')

test('failed captures are due again after a setting; live body md5-checked; nothing dropped', () => {
  expect(s).toContain("'course_cycle.retry_failed_hours'")
  expect(s).toContain("t.capture_outcome in (''capture_failed'', ''capture_refused'', ''view_fails_on_host'')")
  expect(s).toContain("<> 'c009edab99571f06cf0009639c933793'")
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate\s)/i)
})

test('the capture worker accepts a cookie name with a hyphen and still refuses a malformed cookie', () => {
  const m = e.match(/if \(cookie && !(\/\^\[A-Za-z0-9_-\]\+=.*?\$\/)\.test\(cookie\)\)/)
  expect(m).not.toBeNull()
  const rx = eval(m[1])
  expect(rx.test('student-type=international')).toBe(true)
  expect(rx.test('a=1; b_c=2')).toBe(true)
  expect(rx.test('bad name=x')).toBe(false)
  expect(rx.test('a=1;b=2')).toBe(false)
})
