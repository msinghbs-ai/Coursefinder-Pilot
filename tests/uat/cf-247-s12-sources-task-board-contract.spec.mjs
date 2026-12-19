// Guards: CF-247 v2.15.246 (S12): Platform Admin bugs 11/10-3. A register run is one row in Jobs with its batches and evidence (Fix 1);
// CF-247 v2.15.246 (S12): Platform Admin bugs 11/10-3. A register run is one row in Jobs with its batches and evidence (Fix 1);
// a register whose file changes on every read but yields no change is not rerun every few hours (Fix 2); the Task manager shows
// everything using resources now and in the last 15 minutes, and never hides an error (Fix 3); the Automations read is fast
// (Fix 4); retired scholarship registers stop (Fix 5); an unhealthy source says why (Fix 6); Reference sources and Layer 1 › Sources
// are one list pattern with expandable rows (Fix 7, Feature 2); Manual batch runs is retired.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { PAGES, resolveTarget } from '../../src/nav-map.js'
import { mockAdmin } from './support/admin-mock.mjs'

const read = p => fs.readFileSync(p, 'utf8')
const noDrops = sql => { expect(sql).not.toMatch(/^(drop|delete|truncate)\b/im); expect(sql).not.toMatch(/^alter table .* drop /im) }

test('migrations: task board, jobs per run, noisy-register rule, retired registers, fast Automations, add source', () => {
  const a = read('supabase/migrations-archive/20261011009800_cf247_task_board_jobs_runs_register_reruns.sql')
  for (const s of ['layer1_auto_ingest_tick_v1()', "'recent_jobs'", "'recent_calls'", "'credits_15m'", "'ai_15m'", "'queues'", "'uncatalogued'", 'create or replace function security.layer1_run_for_job_v1', "'run', security.layer1_run_for_job_v1(v_id)"]) expect(a).toContain(s)
  for (const id of ['17a7d379-9448-41ca-bca5-bb7537ffff4b', 'a9443687-678b-436f-9c16-62fcb800af14', '717432c7-32f9-47c3-9111-7f75fd79c128']) expect(a).toContain(id)
  noDrops(a)
  expect(read('supabase/migrations-archive/20261011009900_cf247_automations_read_last_once.sql')).toContain('last as materialized')
  const c = read('supabase/migrations-archive/20261011010000_cf247_layer1_add_source.sql')
  expect(c).toContain('create or replace function public.admin_layer1_add_source(p_args jsonb)')
  expect(c).toContain("security.current_role_rank() < 6")
  expect(c).toContain("'needs_reader', true")
  noDrops(c)
})

test('navigation: Layer 1 is one Sources page (v2.15.301); old Runs, Source settings and Manual batch runs addresses open it', () => {
  expect(PAGES.layer1.tabs).toBeUndefined()
  expect(PAGES.layer1.min).toBe(3) // v2.16.26 (Platform Admin 17 Nov 2026 20:45): Curator and above open Layer 1
  for (const tab of ['settings', 'batch', 'operations']) expect(resolveTarget('layer-1-register', new URLSearchParams({ tab }))).toMatchObject({ page: 'layer1', tab: '' })
  expect(resolveTarget('regulatory-settings').unknown).toBe(true)  // v7.2 PR-D D4 (9 Dec 2026): the old address is retired
  expect(resolveTarget('layer-1-register', new URLSearchParams({ tab: 'scholarships' }))).toMatchObject({ page: 'scholarships', tab: 'reading' }) /* UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): Finding & reading */
  expect(read('src/mature-main.jsx')).toContain("{layer==='all'?<SourcesWorkspace/>:<Layer1Sources/>}")
})

test('mocked browser: Layer 1 › Sources is a list; a failing source says why; a row opens to edit; + Add source', async ({ page }) => {
  await mockAdmin(page)
  page.on('dialog', d => d.accept('Testing the list'))
  await page.goto('/#layer-1-register')
  const l = page.locator('[data-l1-sources]')
  await expect(l.locator('[data-l1-source]')).toHaveCount(2) // the retired register is hidden
  await expect(l.locator('[data-l1-source]').first()).toContainText('Centennial') // needs attention sorts first
  await l.getByRole('button', { name: 'Open Centennial College Program Catalogue API' }).click()
  await expect(l.locator('[data-l1-health-reason]')).toContainText('expected 195 unique source codes got 200')
  // Wave 2 addenda (Platform Admin 17 Nov 2026 19:09): each line shows its parser; flagged layout drift offers Re-infer Parser Spec
  await expect(l.locator('[data-l1-parser="ai_built"]')).toContainText('AI-built parser')
  await expect(l.locator('[data-l1-parser="hardcoded"]')).toContainText('Hardcoded parser')
  await expect(l.locator('[data-l1-parser-line]')).toContainText('spec v2')
  await expect(l.locator('[data-l1-drift]')).toContainText('expected 195 unique source codes got 200')
  await l.locator('[data-l1-reinfer]').click()
  await expect.poll(() => page.l3calls.find(c => c.l1Reinfer)?.l1Reinfer).toMatchObject({ p_source_id: 'l1-centennial', p_reason: 'Testing the list' })
  const f = l.locator('[data-l1-source-form]')
  await f.getByLabel('Load every (days)').fill('14')
  await f.getByLabel('Reason for the change (kept in the log)').fill('Weekly is too often')
  await f.getByRole('button', { name: 'Save changes' }).click()
  await expect.poll(() => page.l3calls.find(c => c.l1Command?.p_operation === 'save_source')?.l1Command.p_args).toMatchObject({ source_id: 'l1-centennial', ingestion_cadence_days: 14, reason: 'Weekly is too often' })
  await l.getByLabel('Show retired').check()
  await expect(l.locator('[data-l1-source]')).toHaveCount(3)
  await l.getByRole('button', { name: 'Add source' }).click()
  // Wave 2 (Platform Admin 17 Nov 2026 17:59): + Add source opens the six-step induction wizard; the single form is gone
  const a = page.locator('[data-l1-induction-wizard]')
  await expect(page.locator('[data-l1-add-source]')).toHaveCount(0)
  await a.locator('[data-l1i-country]').selectOption('CA')
  await a.locator('[data-l1i-scheme]').selectOption('mtcu|course_registration')
  await a.locator('[data-l1i-record-type]').selectOption('course_register')
  await a.getByRole('button', { name: 'Save & continue' }).click()
  await a.locator('[data-l1i-label]').fill('Ontario Colleges register')
  await a.locator('[data-l1i-url]').fill('https://www.ontariocolleges.ca/')
  await a.getByLabel('Authority that publishes it').fill('Ontario Colleges')
  await a.locator('[data-l1i-connector]').selectOption('html_pages')
  await a.locator('[data-l1i-terms]').selectOption('not_required')
  await a.getByRole('button', { name: 'Save & continue' }).click()
  await expect(a.locator('[data-l1i-automap]')).toBeDisabled() // the AI mapper is not deployed in the mock: map by hand
  await expect(a.locator('[data-l1i-parser-spec="none"]')).toContainText('proposed by the AI mapper, which is not deployed yet')
  await a.locator('[data-l1i-add-map]').click()
  await a.getByLabel('Source field').fill('Program title')
  await a.getByLabel('Platform field').selectOption('level')
  await a.getByRole('button', { name: 'Save & continue' }).click()
  await a.locator('[data-l1i-cadence]').selectOption('monthly')
  await a.locator('[data-l1i-staging-days]').fill('180')
  await expect(a.locator('[data-l1i-retention-note]')).toContainText('where the nightly housekeeping reads it')
  await a.getByRole('button', { name: 'Save & continue' }).click()
  await expect(a.locator('[data-l1i-dry-run="waiting_for_reader"]')).toContainText('Waiting for a reader')
  await a.getByRole('button', { name: 'Save & continue' }).click()
  await expect(a.locator('[data-l1i-activate]')).toBeDisabled() // a reason first
  await a.locator('[data-l1i-reason]').fill('Ontario Colleges approved')
  await a.locator('[data-l1i-activate]').click()
  await expect.poll(() => page.l3calls.filter(c => c.l1InductionSave).pop()?.l1InductionSave).toMatchObject({ p_payload: { country_code: 'CA', scheme: 'mtcu', target_record_type: 'course_register', source_label: 'Ontario Colleges register', source_url: 'https://www.ontariocolleges.ca/', cadence: 'monthly', staging_keep_days: 180 }, p_mappings: [{ source_field: 'Program title', target_field: 'level', category_key: 'course_basics' }] })
  await expect.poll(() => page.l3calls.find(c => c.l1InductionActivate)?.l1InductionActivate).toMatchObject({ p_id: 'ind-1', p_reason: 'Ontario Colleges approved' })
  await expect(a).toContainText('Activated and saved paused')
})

test('mocked browser: Task manager links to Progress › Running now (v2.15.266; its own Running now board is retired)', async ({ page }) => {
  await mockAdmin(page)
  await page.goto('/#scheduled-jobs?tab=tasks')
  await expect(page.locator('[data-task-running-link] a')).toHaveAttribute('href', '#data-delivery') // v2.15.301: Progress › Running now retired; this is the board; UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): Data delivery
  await expect(page.locator('[data-running-now]')).toHaveCount(0)
})

test('source: the Task manager shows an error instead of loading for ever; Jobs folds a register run and opens it', () => {
  const t = read('src/AdminTasks.jsx')
  expect(t).toContain('The task manager could not be read: {err}')
  const j = read('src/pipeline-ops-entry.jsx')
  expect(j).toContain('if(data.run)return <RunDetail run={data.run} job={data.job}/>')
  expect(j).toContain('href={`#evidence?evidence_id=${e.id}`}')
  expect(j).toContain('data-register-run={row.run_id}')
  expect(read('src/ui-v1/AutomationsView.jsx')).toContain('Not catalogued: no label or owner')
})
