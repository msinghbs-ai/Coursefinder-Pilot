// Guards: CF-247 s1389 (PC-20261130-0105-OUTCOME, DW-02/21 P0 regression): a course page search task is credited with movement only for found pages that are still the course's bound page and were read; its own found counter is never counted (plans 0f1f7203 and 6b11d84d)
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..')
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261201223000_cf247_s1389_page_find_retained_movement.sql'), 'utf8')
const branch = mig.slice(mig.indexOf("elsif j.kind = 'course_page_find' then"), mig.indexOf("elsif j.kind in ('scholarship_provider_scan'"))

test('the live definition is guarded and the regression tasks are checked after the change', () => {
  expect(mig).toContain("'945a51b0df8fbe319edb9bb287c0544c'")
  expect(mig).toContain("'337ac25c-4e87-4bfe-ba6c-9bd28082f304'")
  expect(mig).toContain("'8f7e40c6-43dc-415e-b2ac-1f6c75462d70'")
  expect(mig).toMatch(/^-- Replaces: security\.job_movement_v1/m)
  expect(mig).toMatch(/^-- Retires: nothing/m)
})

test('course_page_find movement counts retained, read, bound pages only, never the task counter', () => {
  expect(branch).not.toMatch(/v_a := \(j\.result->>'found'\)/)
  expect(branch).toMatch(/g\.status = 'bound' and g\.read_status = 'read'/)
  expect(branch).toMatch(/on g\.url = s\.bound_url/)
  expect(branch).toMatch(/'claimed', j\.result->'found'/)
  expect(branch).toMatch(/'bound_unread', v_b/)
})
