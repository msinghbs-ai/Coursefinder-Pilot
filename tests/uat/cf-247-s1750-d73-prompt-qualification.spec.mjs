// Guards: COORD-317 individual model and prompt qualification is visible to the Platform Admin.
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { COURSE_PROMPT, COURSE_PROMPT_VERSION } from '../../cloudflare/model-gateway/src/course-fields.ts'
import { expect, test } from '@playwright/test'
import { mockAdmin } from './support/admin-mock.mjs'
import { mockAi, services } from './support/ai-overview-fixture.mjs'

test('the evidence form names the deployed prompt and offers only its pinned model', async ({ page }) => {
  const sql = readFileSync(new URL('../../supabase/migrations/20261213148001_cf247_s1750_d73_sample_and_prompt.sql', import.meta.url), 'utf8')
  expect(sql).toContain(createHash('sha256').update(COURSE_PROMPT).digest('hex'))
  expect(sql).toContain(`v_prompt:='${COURSE_PROMPT_VERSION}'`)
  const service = { ...services()[0], service_code: 'field_extract_ai_v1', label: 'Extract quoted course fields',
    cascade: ['qwen3-30b'], qualification: [], migration_state: 'routed_single' }
  await mockAdmin(page, { rank: 6 })
  await mockAi(page, { services: [service] })
  await page.goto('/#models-services?tab=ai')
  const row = page.locator('[data-ai-service="field_extract_ai_v1"]')
  await row.getByRole('button', { name: service.label }).click()
  const detail = page.locator('[data-ai-service-detail="field_extract_ai_v1"]')
  await expect(detail.locator('[data-ai-qualify]')).toHaveCount(1)
  await detail.locator('[data-ai-qualify="qwen3-30b"]').click()
  await expect(detail.locator('.aim-qualify')).toContainText('qwen/qwen3-30b-a3b-instruct-2507')
  await expect(detail.locator('.aim-qualify')).toContainText('field-extract-ai-v1')
  await expect(detail.getByRole('textbox', { name: /Evidence that/i })).toBeEmpty()
})
