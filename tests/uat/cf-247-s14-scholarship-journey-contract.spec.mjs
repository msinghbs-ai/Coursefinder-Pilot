// Guards: CF-247 v2.15.248 (S14): Platform Admin bugs 11/10-5. "Manually ran 4 unis scholarship, job completed and scholarship didn't show up ...
// CF-247 v2.15.248 (S14): Platform Admin bugs 11/10-5. "Manually ran 4 unis scholarship, job completed and scholarship didn't show
// up ... the journey that platform admin should know what is happening and how long it's going to take ... not complete auditing."
// Every page a task finds and reads is recorded with the task (Feature 2) and shown as a journey per university, on the task and on
// the university's Coverage panel (Feature 1); Jobs rows name the universities (Fix 1); every page read keeps a copy (Fix 2);
// non-scholarship pages are skipped by address rules (Fix 3); listing pages are suggested (Fix 4); an automatically published
// scholarship that now fails a check is held (Fix 5).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { mockAdmin } from './support/admin-mock.mjs'

const read = p => fs.readFileSync(p, 'utf8')
const SKIP = '/#models-services?card=services.toolset.firecrawl,services.scholarship-skip-rules'

test('migration: item record, journey, evidence, skip rules, listing suggestions, auto-hold; nothing dropped', () => {
  const sql = read('supabase/migrations-archive/20261011010200_cf247_scholarship_task_journey_evidence_skip_rules.sql')
  for (const s of ['create table if not exists pipeline.admin_job_items', 'create or replace function security.scholarship_job_items_sync_v1', 'create or replace function security.scholarship_job_journey_v1',
    'create or replace function public.admin_scholarship_job_journey', 'create or replace function public.admin_scholarship_provider_runs', 'create table if not exists pipeline.scholarship_skip_rules',
    "'scholarship_candidate_page'", "insert into pipeline.scholarship_listing_pages(provider_id,url,url_norm,source,active,status)", "'Failed a check after publishing: '", "like 'auto-publish%'",
    "perform security.scholarship_job_items_sync_v1(v_j.id);", "'provider_names'", 'task_title', "c.url ~* r.pattern and c.url !~* r.unless_pattern"]) expect(sql).toContain(s)
  for (const md5 of ['0080ad829614bf699f313e71db77417e', '70ae63d8f4600ba9e59abcb257c4ef5d', 'e6f873541c91a1dae6d5cddcd1b977b0', '90a14cb34e5383cdb265e7ec4c46a56e', '54edd7ac2ad149f0fefa5d92da88e22f', 'b5d89ce1e5b3b7c3de2398d5ef27289d']) expect(sql).toContain(md5)
  expect(sql).not.toMatch(/^(drop|delete|truncate)\b/im)
  expect(sql).not.toMatch(/^alter table .* drop /im)
})

test('worker v0.19.2 keeps a copy of every candidate page read, refused and too-thin pages too', () => {
  const w = read('supabase/functions/coverage-sweep/index.ts')
  expect(w).toContain('if (pg.html && (pg.status === "read" || pg.status === "too_thin")) {')
  expect(w).toMatch(/const WORKER = "coverage-sweep-worker-v(?:[1-9]\d*\.\d+\.\d+|0\.(19\.[2-9]|[2-9]\d\.\d+))"/) // v0.19.2 or later
})

test('mocked browser: a university\'s Coverage panel tells the journey of its last run, with reasons and stored copies', async ({ page }) => {
  await mockAdmin(page)
  await page.goto('/#scholarships?tab=coverage')
  await page.locator('[data-cov-row="vu-1"]').click()
  const runs = page.locator('[data-provider-runs]')
  await expect(runs).toContainText('Find scholarships runs')
  await expect(runs.locator('.ui-sj-sentence').first()).toContainText('2 new pages to check (1 refused, 1 skipped by a rule)')
  await expect(runs.locator('.ui-sj-sentence').first()).toContainText('1 scholarship cannot be published yet')
  await runs.getByRole('button', { name: /Find scholarships now: 2 providers/ }).click()
  const j = runs.locator('[data-journey-provider="cdu"]')
  await expect(j.locator('[data-journey-publish]')).toContainText('Australia Award Scholarships')
  await expect(j.locator('[data-journey-publish]')).toContainText('not for international students')
  await expect(j.locator('[data-journey-item="refused"]')).toContainText('For domestic students only')
  await expect(j.locator('[data-journey-item="refused"] [data-journey-evidence]')).toHaveAttribute('href', '#evidence?evidence_id=ev-1')
  await expect(j.locator('[data-journey-item="skipped"]')).toContainText('Skipped: Course page')
})

test('mocked browser: the skip rules on Services & limits show the pages each skipped; a change needs a reason (UI-Untether-Cleanup, release 320)', async ({ page }) => {
  await mockAdmin(page)
  await page.goto(SKIP)
  const c = page.locator('[data-card="services.scholarship-skip-rules"]')
  await expect(c).toHaveAttribute('data-card-open', 'true')
  await expect(c).toContainText('Course page')
  await expect(c.locator('[data-skip-rule="1"]')).toContainText('27')
  const sent = () => page.l3calls.map((x) => x.skipRules).filter((x) => x && x.p_action !== 'read')
  const box = c.locator('[data-skip-rule="1"]').getByRole('checkbox')
  page.once('dialog', (d) => d.dismiss()) // no reason: nothing is sent
  await box.click()
  expect(sent()).toHaveLength(0)
  page.once('dialog', (d) => d.accept('Checked with the university'))
  await box.click()
  await expect.poll(() => sent()[0]).toEqual({ p_action: 'set_active', p_args: { id: 1, active: false, reason: 'Checked with the university' } })
  await c.getByRole('textbox', { name: 'Rule name' }).fill('Event page')
  await c.getByRole('textbox', { name: 'Address pattern' }).fill('/events/')
  page.once('dialog', (d) => d.accept('Events are never scholarships'))
  await c.getByRole('button', { name: 'Add rule' }).click()
  await expect.poll(() => sent()[1]).toEqual({ p_action: 'add', p_args: { pattern: '/events/', label: 'Event page', reason: 'Events are never scholarships' } })
})

test('@responsive the skip rules fit a phone without a sideways scroll', async ({ page }) => {
  await mockAdmin(page)
  await page.goto(SKIP)
  expect(await page.evaluate(() => innerWidth)).toBeLessThanOrEqual(480)
  const c = page.locator('[data-card="services.scholarship-skip-rules"]')
  await expect(c.locator('[data-skip-rule="1"]')).toBeVisible()
  const m = await c.evaluate((e) => { const w = e.querySelector('.cf-table-wrap'), l = e.querySelector('.sch-switch').getBoundingClientRect(); return { over: w.scrollWidth - w.clientWidth, right: l.right <= w.getBoundingClientRect().right, tall: l.height >= 44 } })
  expect(m.over).toBeLessThanOrEqual(1)
  expect(m).toMatchObject({ right: true, tall: true })
})

test('mocked browser: a finished task in Jobs is named with its title and universities', async ({ page }) => {
  await mockAdmin(page)
  await page.goto('/#scheduled-jobs?tab=jobs')
  await expect(page.locator('[data-task-row-title]').first()).toContainText('Qualify 2 reader(s) in AU-NSW') /* UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42): display wording only, keys unchanged */
  await expect(page.locator('[data-task-row-providers]').first()).toContainText('University of Technology Sydney, University of New England')
})

test('source: the Task manager shows the journey for scholarship tasks; Coverage shows the runs', () => {
  expect(read('src/AdminTasks.jsx')).toContain('<ScholarshipJourney jobId={job.id}/>')
  expect(read('src/ScholarshipCoverage.jsx')).toContain('<ProviderRuns providerId={providerId}/>')
  expect(read('src/ui-v1/ScholarshipJourneyView.jsx')).toContain("supabase.rpc('admin_scholarship_job_journey',{p_job:jobId})")
})
