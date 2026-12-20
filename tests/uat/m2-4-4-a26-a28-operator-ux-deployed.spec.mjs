// Guards: M2.4.4 A26-A28 operator UX
import fs from 'node:fs/promises'
import { test, expect } from '@playwright/test'
import { attachRuntimeEvidence, assertNoServerErrors, clickPrimaryNav, DETERMINISTIC_UI_TIMEOUT, loginAsUatUser, observeRuntime, writeRunEnvironment } from './support/runtime-evidence.mjs'
import { openLayer2, openLayer2Tab, openRetiredLayer3, openServiceDetails } from './support/navigation.mjs'

async function finish(testInfo,runtime){await attachRuntimeEvidence(testInfo,runtime);assertNoServerErrors(runtime)}

test.describe('M2.4.4 A26-A28 operator UX @deployed',()=>{
  test.beforeAll(async()=>{await writeRunEnvironment({suite:'m2-4-4-a26-a28-operator-ux',change_control:'CF-CHG-20260830-048'})})

  test('Administration opens a non-empty default workspace and switches sub-contexts',async({page},testInfo)=>{const runtime=observeRuntime(page);try{
    await loginAsUatUser(page)
    await clickPrimaryNav(page,'Administration')
    // v2.15.200: Administration opens Scrapers & fetchers; the Acquisition and Scheduling sub-tabs are retired
    // (scheduling is on Scheduled jobs). v2.15.300: Scrapers & fetchers is Models & services › Fetchers.
    await expect(page.locator('.m-title-wrap h1')).toContainText('Models & services',{timeout:DETERMINISTIC_UI_TIMEOUT})
    // SS-020 step 3 (Decision 269, 3 Nov 2026): Fetchers is part of Services & limits; v2.16.12: its registry is in the Details folds (s1015)
    await expect(page.locator('.cf-page-tabs [role="tab"][aria-selected="true"]')).toHaveText('Services & limits')
    await openServiceDetails(page)
    await expect(page.locator('.l2p-provider-list').first()).toBeVisible({timeout:20_000})
    await expect(page.getByRole('tab',{name:'Scheduling',exact:true})).toHaveCount(0)
    await expect(page.locator('main, .m-main').first()).not.toBeEmpty()
  }finally{await finish(testInfo,runtime)}})

  test('Layer 2 uses production wording, canonical Jobs/Evidence links and actionable blockers only',async({page},testInfo)=>{const runtime=observeRuntime(page);try{
    await loginAsUatUser(page)
    // v2.15.200: Overview, Fetch an area and History are retired (finished tasks are on Scheduled jobs > Jobs, running ones on the
    // Task manager). v2.15.300: Adapters (with Onboarding) is the Universities tab of Layer 2/3 Build & enrich.
    const ws=await openLayer2Tab(page,'Adapters')
    await expect(ws.locator('[data-adapters-list]')).toBeVisible({timeout:DETERMINISTIC_UI_TIMEOUT})
    const tabs=await page.locator('.cf-page-tabs [role="tab"]').allTextContents()
    expect(tabs.map(x=>x.trim())).toEqual(expect.arrayContaining(['Universities'])) // UI-V743-Navigation: Reader workbench › Universities
    for(const retired of ['Overview','Fetch an area','History','Source profiles'])expect(tabs.join('|')).not.toContain(retired)
    await expect(ws.getByText(/no manual per-Provider action is required/i)).toHaveCount(0)
    await expect(ws.getByText(/Meeting-ready Firecrawl example/i)).toHaveCount(0)
  }finally{await finish(testInfo,runtime)}})


  test('A26 child progress refreshes the owning batch heartbeat',async()=>{
    const sql=await fs.readFile('supabase/migrations-archive/20260901101500_m2_4_4_a26_child_heartbeat.sql','utf8')
    expect(sql).toContain('set heartbeat_at=now(),updated_at=now()')
    expect(sql).toContain("where id=v_batch and status in('queued','running')")
  })

  // v2.15.252 (Platform Admin, 12 Oct 2026): Layer 3 retired; its old address opens Layer 2 › Adapters.
  test('old Layer 3 address opens Layer 2 › Adapters; no Layer 3 work screen',async({page},testInfo)=>{const runtime=observeRuntime(page);try{
    await loginAsUatUser(page)
    await openRetiredLayer3(page)
    await expect(page.getByRole('heading',{name:'Work by task',exact:true})).toHaveCount(0)
  }finally{await finish(testInfo,runtime)}})
})
