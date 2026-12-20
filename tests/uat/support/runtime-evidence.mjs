import fs from 'node:fs/promises'
import path from 'node:path'
import { expect } from '@playwright/test'
import { PAGES } from '../../../src/nav-map.js' // UI-V743-Navigation: labels and addresses come from the menu map

const ARTIFACT_DIR = path.resolve('uat-artifacts')
export const DETERMINISTIC_UI_TIMEOUT = 6_000

async function ensureArtifacts() {
  await fs.mkdir(ARTIFACT_DIR, { recursive: true })
}

export async function writeRunEnvironment(extra = {}) {
  await ensureArtifacts()
  const payload = {
    captured_at: new Date().toISOString(),
    base_url: process.env.UAT_BASE_URL || 'local-vite-smoke',
    github_sha: process.env.GITHUB_SHA || null,
    github_run_id: process.env.GITHUB_RUN_ID || null,
    github_run_attempt: process.env.GITHUB_RUN_ATTEMPT || null,
    ...extra,
  }
  await fs.writeFile(path.join(ARTIFACT_DIR, 'environment.json'), JSON.stringify(payload, null, 2))
}

function governedOperation(request) {
  try {
    if (!request.url().includes('/rest/v1/rpc/admin_read')) return null
    const body = request.postDataJSON()
    return typeof body?.p_operation === 'string' ? body.p_operation : null
  } catch {
    return null
  }
}

function responseEvidence(response) {
  const request = response.request()
  return { status: response.status(), url: response.url(), method: request.method(), operation: governedOperation(request) }
}

export function observeRuntime(page) {
  const serverErrors = [], recoveredServerErrors = [], clientErrors = [], consoleErrors = []
  page.on('response', response => {
    const status = response.status(), evidence = { ...responseEvidence(response), observed_at_ms: Date.now() }
    if (status >= 500) serverErrors.push(evidence)
    else if (status >= 400) clientErrors.push(evidence)
    else if (status >= 200 && status < 300 && evidence.operation) {
      const now = Date.now(), recovered = []
      for (let i = serverErrors.length - 1; i >= 0; i--) {
        const prior = serverErrors[i]
        if (prior.operation === evidence.operation && now - Number(prior.observed_at_ms || 0) <= 5000) {
          recovered.unshift(...serverErrors.splice(i, 1))
        }
      }
      for (const prior of recovered) recoveredServerErrors.push({ ...prior, recovered_by_status: status, recovered_at_ms: now })
    }
  })
  page.on('console', message => { if (message.type() === 'error') consoleErrors.push({ text: message.text(), location: message.location() }) })
  page.on('pageerror', error => { consoleErrors.push({ text: error.message, stack: error.stack || null, page_error: true }) })
  return { serverErrors, recoveredServerErrors, clientErrors, consoleErrors }
}

export async function attachRuntimeEvidence(testInfo, runtime) {
  await ensureArtifacts()
  const safeTitle = testInfo.title.replace(/[^a-z0-9]+/gi, '-').replace(/^-|-$/g, '').toLowerCase()
  const payload = {
    test: testInfo.title, project: testInfo.project.name, status_at_capture: testInfo.status,
    expected_status: testInfo.expectedStatus,
    final_status_source: 'Playwright JSON/JUnit report and GitHub job/commit status',
    server_errors: runtime.serverErrors, recovered_server_errors: runtime.recoveredServerErrors ?? [], client_errors: runtime.clientErrors, console_errors: runtime.consoleErrors,
  }
  const filePath = path.join(ARTIFACT_DIR, `${safeTitle || 'test'}-runtime.json`)
  await fs.writeFile(filePath, JSON.stringify(payload, null, 2))
  await testInfo.attach('runtime-evidence', { path: filePath, contentType: 'application/json' })
}

export function assertNoServerErrors(runtime) {
  expect(runtime.serverErrors, `Unexpected HTTP 5xx responses: ${JSON.stringify(runtime.serverErrors)}`).toEqual([])
}

export async function milestoneScreenshot(page, testInfo, name, options = {}) {
  await ensureArtifacts()
  const safeName = name.replace(/[^a-z0-9]+/gi, '-').replace(/^-|-$/g, '').toLowerCase()
  const filePath = path.join(ARTIFACT_DIR, `${testInfo.project.name}-${safeName}.png`)
  await page.screenshot({ path: filePath, fullPage: options.fullPage ?? true })
  await testInfo.attach(name, { path: filePath, contentType: 'image/png' })
  return filePath
}

async function signIn(page,email,password){
  const emailInput=page.locator('input[type="email"]').first()
  await expect(emailInput).toBeVisible({timeout:45_000})
  await emailInput.fill(email)
  await page.locator('input[type="password"]').first().fill(password)
  await page.getByRole('button',{name:/^sign in$/i}).click()
  await expect(emailInput).toBeHidden({timeout:45_000})
}

async function shellReady(page,timeout=45_000){
  try{
    await expect(page.locator('[data-ui-admin-nav]')).toBeVisible({timeout})
    await expect(page.locator('.m-role-pill')).not.toContainText(/Loading/i,{timeout})
    await expect(page.locator('.m-release-pill')).toBeVisible({timeout})
    return true
  }catch{return false}
}

// Role-specific UAT accounts (Platform Admin 23 Nov 2026 22:10; secrets added 24 Nov 2026 09:05): rank 6 Platform Admin for full
// administrative acceptance (UAT_EMAIL), rank 4 Pipeline Operator for operational access and permission regression (UAT_R4_*), rank 2
// Counsellor for Counsellor workflows (UAT_R2_*). Each sign-in also proves the account holds the role the spec asserts.
export const UAT_ACCOUNTS = {
  6: { email: 'UAT_EMAIL', password: 'UAT_PASSWORD', secrets: 'COURSEFINDER_UAT_EMAIL and COURSEFINDER_UAT_PASSWORD', role: /Platform Admin/i },
  4: { email: 'UAT_R4_EMAIL', password: 'UAT_R4_PASSWORD', secrets: 'SS_UATR4_Email and SS_UATR4_PWD', role: /Pipeline Operator/i },
  2: { email: 'UAT_R2_EMAIL', password: 'UAT_R2_PASSWORD', secrets: 'SS_UATR2_Email and SS_UATR2_PWD', role: /Counsellor/i },
}

export async function loginAsUatUser(page, rank = 6) {
  const acct = UAT_ACCOUNTS[rank]
  if (!acct) throw new Error(`No UAT account is set up for rank ${rank}`)
  const email = process.env[acct.email]?.trim(), password = process.env[acct.password]
  if (!email || !password) throw new Error(`Missing ${acct.email}/${acct.password}. Configure repository Actions secrets ${acct.secrets}.`)
  await signInShell(page, email, password)
  if (rank !== 6) await expect(page.locator('.m-role-pill'), `the rank ${rank} UAT account must hold its role`).toContainText(acct.role, { timeout: 45_000 })
}

async function signInShell(page, email, password) {
  await page.goto('/')
  const emailInput = page.locator('input[type="email"]').first()
  if (await emailInput.isVisible().catch(() => false)) await signIn(page,email,password)
  if(await shellReady(page,12_000))return

  // Supabase auth and PostgREST can very occasionally disagree by a fraction of a second
  // immediately after password sign-in ("JWT issued at future"). This is not an authority
  // bypass: wait briefly, reload the same persisted authenticated session once, and require
  // the governed shell/rank context to become fully ready. Any persistent auth failure still fails UAT.
  const futureJwt=await page.getByText(/JWT issued at future/i).isVisible().catch(()=>false)
  if(futureJwt){
    await page.waitForTimeout(1500)
    await page.reload({waitUntil:'domcontentloaded'})
  }
  if(!(await shellReady(page,30_000))){
    const visibleEmail=await emailInput.isVisible().catch(()=>false)
    if(visibleEmail)await signIn(page,email,password)
    await expect(page.locator('[data-ui-admin-nav]')).toBeVisible({timeout:45_000})
    await expect(page.locator('.m-role-pill')).not.toContainText(/Loading/i,{timeout:45_000})
    await expect(page.locator('.m-release-pill')).toBeVisible({timeout:45_000})
  }
}

async function inViewport(locator,page){
  const box=await locator.boundingBox().catch(()=>null),vp=page.viewportSize()
  return !!box&&!!vp&&box.x>=0&&box.y>=0&&box.x+box.width<=vp.width&&box.y+box.height<=vp.height
}

// v2.15.107: old menu labels used by the deployed suites → new menu item and page tab (src/nav-map.js).
// v2.15.300 (Platform Admin, 20 Oct 2026): Layer 2 is 'Layer 2/3 Build & enrich' (Adapters is its Universities tab) and Scrapers & fetchers
// is Models & services › Fetchers, where the old Administration address lands. v2.15.301: Key dates and Reference sources are one
// Reference data list with a type filter (no tabs).
const TABBED_NAV={
  'Jobs':['Scheduled jobs','Jobs'],'Scheduled Tasks':['Scheduled jobs',''],'Jobs & Schedules':['Scheduled jobs',''],
  'Layer 1 — Operations':[PAGES.layer1.label,''],'Layer 2 — Enrichment':[PAGES.readers.label,'Universities'],
  'Layer 3 — AI Interpretation':[PAGES.readers.label,'Universities'],'Layer 4 — Human Resolution':['Layer 4 Review',''],
  'Completeness':['Coverage & completeness',''],'Statistics & Rankings':['Rankings & statistics',''],'Compare':['Rankings & statistics','Compare'],
  'Campuses':['Providers','Campuses'],'Provider Contacts':['Provider contacts',''],'Important Dates':['Reference data',''],
  'Important Links':['Reference data',''],
  // SS-020 step 3 (Decision 269, 3 Nov 2026): Fetchers is part of Models & services › Services & limits (s1015)
  'Administration':['Models & services','Services & limits'],'Scrapers & fetchers':['Models & services','Services & limits'],
}
export async function clickPrimaryNav(page,label){
  if(TABBED_NAV[label]){const[menu,tab]=TABBED_NAV[label];await clickPrimaryNav(page,menu);if(tab){
    // v2.15.126: a page whose only visible tab is the one asked for shows no tab bar (ui-kit PageTabs needs 2+),
    // e.g. Layer 1 Register for a rank-4 operator since Sources moved to Operations; the page already shows it.
    const bar=page.locator('.cf-page-tabs')
    await expect(page.locator('h1').filter({hasText:menu}).first()).toBeVisible({timeout:DETERMINISTIC_UI_TIMEOUT})
    // The tab bar is drawn a moment after the title (the page body is loaded on demand), so wait briefly for it before deciding the page
    // has no tabs; a page with one visible tab has no bar at all.
    await bar.first().waitFor({state:'visible',timeout:5_000}).catch(()=>{})
    if(await bar.count()===0)return
    const t=bar.locator('[role="tab"]').filter({hasText:tab}).first()
    await t.click({timeout:DETERMINISTIC_UI_TIMEOUT})
    await expect(t).toHaveAttribute('aria-selected','true',{timeout:DETERMINISTIC_UI_TIMEOUT})}
  return}
  const item=page.locator('a[data-nav-page]').filter({hasText:label}).first()
  await expect(item,`Missing accepted primary navigation item: ${label}`).toBeVisible({timeout:DETERMINISTIC_UI_TIMEOUT})
  if(!(await inViewport(item,page))){
    const menu=page.locator('[data-ui-admin-shell] .ui-nav-toggle')
    if(await menu.isVisible().catch(()=>false)){
      await menu.click({timeout:DETERMINISTIC_UI_TIMEOUT})
      await expect(page.locator('.ui-admin')).toHaveClass(/is-open/,{timeout:DETERMINISTIC_UI_TIMEOUT})
    }
    await item.scrollIntoViewIfNeeded({timeout:DETERMINISTIC_UI_TIMEOUT})
  }
  await item.click({timeout:DETERMINISTIC_UI_TIMEOUT})
}

export async function signOutUatUser(page){
  const button=page.getByTitle('Sign out')
  await expect(button).toBeVisible({timeout:DETERMINISTIC_UI_TIMEOUT})
  if(!(await inViewport(button,page))){
    const menu=page.locator('[data-ui-admin-shell] .ui-nav-toggle')
    if(await menu.isVisible().catch(()=>false)){
      await menu.click({timeout:DETERMINISTIC_UI_TIMEOUT})
      await expect(page.locator('.ui-admin')).toHaveClass(/is-open/,{timeout:DETERMINISTIC_UI_TIMEOUT})
    }
    await button.scrollIntoViewIfNeeded({timeout:DETERMINISTIC_UI_TIMEOUT})
  }
  await button.click({timeout:DETERMINISTIC_UI_TIMEOUT})
  await expect(page.locator('input[type="email"]').first()).toBeVisible({timeout:45_000})
}

// Data Quality moved into Coverage & completeness > Attributes (a collapsed "By area" section); counts are read from the page, not hard-coded.
export async function openDataQuality(page) {
  await clickPrimaryNav(page,'Completeness')
  await expect(page.locator('h1').filter({ hasText: 'Coverage & completeness' }).first()).toBeVisible({ timeout: DETERMINISTIC_UI_TIMEOUT })
  // The tab bar is drawn with the page; wait for the Attributes tab rather than skipping it when the bar is not there yet.
  const attributes = page.locator('.cf-page-tabs [role="tab"]').filter({ hasText: 'Attributes' }).first()
  await expect(attributes).toBeVisible({ timeout: 20_000 })
  await attributes.click({ timeout: DETERMINISTIC_UI_TIMEOUT })
  await expect(attributes).toHaveAttribute('aria-selected', 'true', { timeout: DETERMINISTIC_UI_TIMEOUT })
  // The Attributes tab now loads field coverage, the gap queue and cross-checks before the By area section (v2.15.3xx), so it is
  // given the data-load timeout rather than the 6-second UI timeout.
  const area = page.locator('details.cov-by-area')
  await expect(area).toBeVisible({ timeout: 45_000 })
  if (!(await area.evaluate(el => el.open))) await area.locator('summary').click({ timeout: DETERMINISTIC_UI_TIMEOUT })
  await expect(area.getByText('Each area counted separately. Select a count to list those records.')).toBeVisible({ timeout: 20_000 })
  await expect(area.locator('section.dq-domain-card').first()).toBeVisible({ timeout: 20_000 })
}

export async function openRegulatoryFeeSourceNull(page) {
  const card = page.locator('details.cov-by-area section.dq-domain-card').filter({ has: page.getByRole('heading', { name: 'Regulatory fee', exact: true }) })
  await expect(card).toBeVisible()
  const sourceNull = card.locator('[title^="Source-null: "]').first()
  await expect(sourceNull).toBeVisible()
  const count = Number(((await sourceNull.getAttribute('title')) || '').replace(/\D/g, ''))
  expect(count, 'Regulatory fee source-null count').toBeGreaterThan(0)
  await expect(card.locator('[title^="Present: "]').first()).toBeVisible()
  await expect(card.locator('[title^="Not applicable: "]').first()).toBeVisible()
  await expect(card.locator('[title^="Zero: "]').first()).toBeVisible()
  await expect(card.locator(".dq-rate strong").filter({ hasText: /^\d+(\.\d+)?%$/ }).first()).toBeVisible()
  await sourceNull.click()
  await expect(page.locator('.dq-exception-summary')).toBeVisible()
  await expect(page.getByText(`${count.toLocaleString('en-US')} records`, { exact: true })).toBeVisible()
  return count
}
