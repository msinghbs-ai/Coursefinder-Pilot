// Guards: CF-247 s1855 (COORD-20261208-476; D-FB-TZ, FB-8A.01; Platform Admin 8 Dec 2026 14:30: the default time zone is the branch time zone, a personal override kept): the picker names the branch default from the setting portal.default_timezone, read through the Portal's own reads; no zone name is written in the Portal.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { zoneCity } from '../../portal/src/lib/time.js'

const MIG = 'supabase/migrations/20261213293000_cf247_s1855_portal_branch_default_timezone_name.sql'
const strip = f => fs.readFileSync(f, 'utf8').replace(/^\s*\/\/.*$/gm, '')

test('the picker says "Use the branch default (<city>)" with the city of the setting\'s zone', () => {
  expect(zoneCity('Australia/Melbourne')).toBe('Melbourne')
  expect(zoneCity('America/Port_of_Spain')).toBe('Port of Spain')
  expect(zoneCity(null)).toBe('')
  const d = strip('portal/src/screens/Dashboard.jsx')
  expect(d).toContain("`Use the branch default${defaultTimezone ? ` (${zoneCity(defaultTimezone)})` : ''}`")
  expect(d).toContain("timezoneSource === 'default' ? ' (branch default)' : ''")
  expect(strip('portal/src/lib/portal.jsx')).toContain('defaultTimezone: state.context?.display?.default_timezone || null')
})

test('the default comes from the setting through portal_display_v1 and portal_context_v1, md5-guarded', () => {
  const m = fs.readFileSync(MIG, 'utf8')
  expect(m).toMatch(/^-- Replaces: /m); expect(m).toMatch(/^-- Retires: nothing/m)
  expect(m).toContain("'07c93ee58375de136b969701b047194d'")
  expect(m).toContain("'579a7da7bd61d974ef75331af784afeb'")
  expect(m).toContain("'default_timezone', case when security.portal_timezone_ok_v1(v_def) then v_def end,")
  expect(m).toContain("'default_timezone', v_d->>'default_timezone',")
  expect(m).not.toMatch(/Australia\//)
  expect(m).not.toMatch(/\b(drop|delete from|truncate)\b/i)
})
