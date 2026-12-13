// Guards: the course page cycle stops capturing a host where the declared view keeps failing and records VIEW_FAILS_ON_HOST or NO_BUILDABLE_VIEW in the field check ledger with a gap request (COORD-S1 12 Dec 00:15; fix to s1905 under the Platform Admin approvals of 11 Dec 2026 22:56 and 23:06/23:07)
// CF-247 s1912. supabase/migrations/20261215220000_cf247_s1912_cycle_view_fails_on_host.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261215220000_cf247_s1912_cycle_view_fails_on_host.sql', 'utf8')

test('streak and window are settings, holds go to the ledger and gap asks, fresh value outcomes are kept, live body md5-checked', () => {
  expect(s).toContain("'course_cycle.view_fail_streak'")
  expect(s).toContain("'course_cycle.view_fail_window_hours'")
  expect(s).toContain("('VIEW_FAILS_ON_HOST', ")
  expect(s).toContain("('NO_BUILDABLE_VIEW', ")
  expect(s).toContain("l.outcome in ('new', 'changed', 'same', 'absent_on_page')")
  expect(s).toContain('security.field_check_apply_v1(v_rows)')
  expect(s).toContain("<> '1422c7c59f2721aa8699887b7512fda2'")
  expect(s).toContain('is found % time(s)')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger)|truncate\s)/i)
})

test('no university, host or address is written into the migration', () => {
  expect(s).not.toMatch(/\.edu\.au|unimelb|handbook\./i)
})
