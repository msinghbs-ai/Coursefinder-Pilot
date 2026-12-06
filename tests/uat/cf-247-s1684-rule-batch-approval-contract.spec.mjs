// Guards: CF-247 s1684 (D62 E3, COORD-237) only a signed Platform Admin can approve a batch and route an evidenced fix into governed configuration.
import fs from 'node:fs'
import { mockAdmin } from './support/admin-mock.mjs'
import { test, expect } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261213116000_cf247_s1684_rule_batch_approval.sql', 'utf8')
test('batch decisions recheck evidence and use the existing setting, recovery and D56 contracts', () => {
  expect(migration).toContain('auth.uid() is null or coalesce(security.current_role_rank(),0) < 6')
  expect(migration).toContain("where job_id=p_job and id=(choice->>'id')::bigint for update")
  expect(migration).toContain('candidate no longer qualifies')
  expect(migration).toContain('security.mapping_module_activate_service_v1(subject,')
  expect(migration).toContain("public.admin_toolsets_write('setting',")
  expect(migration).toContain("rr.action_kind is distinct from spec->>'action_kind'")
  expect(migration).not.toMatch(/(?:insert into|update) catalogue\./i)
})
test('Task manager offers explicit decisions and displays the receipt evidence', () => {
  const page = fs.readFileSync('src/LessonRuleBatch.jsx','utf8')
  expect(page).toContain("p_decisions: decisions, p_reason: reason.trim()")
  expect(page).toContain('Leave pending')
  expect(page).toContain('receipt')
  expect(fs.readFileSync('src/AdminTasks.jsx','utf8')).toContain('rank>=6 && <LessonRuleBatch')
})

test('a local batch review sends only the chosen candidate, expected value and reason', async ({ page }) => {
  await mockAdmin(page)
  const job = { id: 'lesson-job', kind: 'lesson_rule_approval', state: 'paused', title: 'Review repeated fixes', args: { candidates: 2 } }
  const items = [1, 2].map(id => ({ id, provider: 'Example provider', decision: 'pending',
    candidate_key: { provider_id: 'provider-a', method: 'verified method', field: 'fees', reason_code: 'source_changed' },
    evidence: { resolved_holds: 3, hold_events: [1, 2, 3], fix_events: [4, 5, 6] }, receipts: [] }))
  const options = { items, versions: [], modules: [], active: [], recovery: [],
    settings: [{ toolset: 'pipeline', key: 'rules.promote_after', label: 'Applied fixes', value: 3, kind: 'number' }] }
  let submitted
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_jobs', route => route.fulfill({ json: { jobs: [job], job, kinds: {} } }))
  await page.route('https://example.supabase.co/rest/v1/rpc/admin_lesson_rule_batch_v1', route => {
    const body = route.request().postDataJSON()
    if (body.p_decisions) submitted = body
    return route.fulfill({ json: body.p_decisions ? { remaining: 1 } : options })
  })
  await page.goto('/#scheduled-jobs?tab=tasks')
  const review = page.locator('[data-lesson-rule-review]')
  const first = review.locator('fieldset').first()
  await first.getByLabel('Decision').selectOption('approved')
  await first.getByLabel('Configuration').selectOption('setting')
  await first.getByLabel('Setting', { exact: true }).selectOption({ label: 'pipeline · Applied fixes (rules.promote_after)' })
  await first.getByLabel('New value').fill('4')
  const apply = review.getByRole('button', { name: 'Apply 1 decision' })
  await expect(apply).toBeDisabled()
  await review.getByLabel('Reason for this batch').fill('Reviewed the source receipts')
  await apply.click()
  await expect.poll(() => submitted).toEqual({ p_job: job.id, p_reason: 'Reviewed the source receipts',
    p_decisions: [{ id: 1, decision: 'approved', configuration: { kind: 'setting', toolset: 'pipeline', key: 'rules.promote_after', expected: 3, value: 4 } }] })
})
