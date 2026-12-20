// Guards: COORD-S1 releases 77, 78 and 80 (Platform Admin 20 Dec 2026 15:03 and 15:14; on-demand mandate §4): Admit now is a permanent on-demand tool,
// active in the component register and kept apart from the engine; the GitHub request workflow is retired; register rows only.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217191600_cf247_s2084_admit_now_permanent_register.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')

test('Admit now rows become active under Tool-AdmitNow; the GitHub request workflow row is retired', () => {
  expect(code).toContain("set status = 'active', replaced_by = null, introduced_in = 'Tool-AdmitNow', retire_after = null,")
  expect(code).toContain("where introduced_in = 'Throwaway-BasicAdmitNow';")
  expect(code).toContain("set status = 'retired', replaced_by = null, retire_after = null,")
  expect(code).toContain("where introduced_in = 'Throwaway-GitHubRequestRoute';")
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: .+$/m)
})

test('register rows only: no function, table, job or setting is created or changed', () => {
  expect(code).not.toMatch(/create (or replace )?(function|table|view|index)|alter table|cron\.|rollup_targets|platform_toolset_settings/i)
})
