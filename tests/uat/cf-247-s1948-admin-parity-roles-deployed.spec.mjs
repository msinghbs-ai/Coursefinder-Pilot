// Guards: UI-AdminCatalogueOperationsParity (Platform Admin approval by name, 14 Dec 2026, PC-V73-20261214-03): signed role and route matrix of the live new Admin (studysearch-admin), ranks 6, 4 and 2, at 1440 px and 412 px, read-only.
// CF-247 s1948. The new Admin has its own shell (.shell, .top .who .pill), so it signs in with its own helper below; the current Admin's helper
// (support/runtime-evidence.mjs signInShell) is not used or changed. It waits for the deployed build that carries the interim access view,
// records the build commit the page names, then opens every one of the 39 destinations. It only opens screens: nothing is saved or changed.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'
import { execSync } from 'node:child_process'
import { SCREENS } from '../../admin/src/lib/screens.js'
import { PILOT_ROUTES } from '../../admin/src/lib/pilotAdmin.js'

const ADMIN = (process.env.UAT_NEW_ADMIN_URL || 'https://studysearch-admin.techm.workers.dev').replace(/\/$/, '')
const PILOT = 'https://coursefinder-pilot.techm.workers.dev'
const ACCOUNTS = {
  6: { email: 'UAT_EMAIL', password: 'UAT_PASSWORD', label: /Platform Admin/i },
  4: { email: 'UAT_R4_EMAIL', password: 'UAT_R4_PASSWORD', label: /Pipeline Operator/i },
  2: { email: 'UAT_R2_EMAIL', password: 'UAT_R2_PASSWORD', label: null },
}
// the 16 destinations with no screen of their own yet (Courses, Providers and Scholarships are native on C6 from s1948 step 2) (the contract spec s1948 checks this list against the Shell)
const INTERIM = ['contacts', 'entry', 'rankings', 'destination', 'reference',
  'sources', 'routes', 'countries', 'evidence', 'human-edits', 'consumers', 'ai', 'owners', 'settings', 'go-live', 'guides']
const DEPLOY_WAIT_MS = 15 * 60_000  // fixed: Cloudflare Workers Builds deploys the new Admin on its own after the merge
test.setTimeout(DEPLOY_WAIT_MS + 10 * 60_000)

const dir = path.resolve('uat-artifacts'); fs.mkdirSync(dir, { recursive: true })
const record = (info, name, body) => {
  const line = `${name} @ ${info.project.name}\n${body}\n`
  fs.writeFileSync(path.join(dir, `s1948-${info.project.name}-${name}.txt`), line)
  console.log(`[s1948 evidence] ${line}`)  // also in the run log, which can be read where the artifact cannot
  return info.attach(`${name}-${info.project.name}`, { body: line, contentType: 'text/plain' })
}

// When the commit under test changed admin/, the live page must name that very commit (Workers Builds deploys it on its own after the merge);
// otherwise any stamped build is the current one.
const WANT = (() => { try {
  const head = execSync('git rev-parse HEAD', { encoding: 'utf8' }).trim()
  const touched = execSync('git diff-tree --no-commit-id --name-only -r HEAD', { encoding: 'utf8' }).split('\n').some((f) => f.startsWith('admin/'))
  return touched ? head : null
} catch { return null } })()
// Waits until the live build carries the interim access view (s1948), then returns the commit the page names.
async function liveBuild(page) {
  const until = Date.now() + DEPLOY_WAIT_MS
  for (;;) {
    const html = await (await page.request.get(`${ADMIN}/?s1948=${Date.now()}`)).text()
    const commit = html.match(/<meta name="studysearch-build" content="([0-9a-z]+)"/i)?.[1]
    if (commit && (!WANT || commit === WANT)) return commit
    if (Date.now() > until) throw new Error(`The new Admin has not deployed ${WANT ? 'build ' + WANT : 'a build with the s1948 build stamp'} within 15 minutes.`)
    await page.waitForTimeout(30_000)
  }
}

async function signInNewAdmin(page, rank) {
  const acct = ACCOUNTS[rank]
  const email = process.env[acct.email]?.trim(), password = process.env[acct.password]
  if (!email || !password) throw new Error(`Missing ${acct.email}/${acct.password} (repository Actions secrets for the rank ${rank} UAT account).`)
  await page.goto(`${ADMIN}/#/home`)
  const emailInput = page.locator('input[type="email"]').first()
  await expect(emailInput.or(page.locator('.shell')).or(page.locator('[data-no-access]')).first()).toBeVisible({ timeout: 60_000 })
  if (await emailInput.isVisible()) {
    await emailInput.fill(email)
    await page.locator('input[type="password"]').first().fill(password)
    await page.getByRole('button', { name: /^sign in$/i }).click()
  }
  if (rank < 3) return expect(page.locator('[data-no-access]')).toBeVisible({ timeout: 60_000 })
  await expect(page.locator('.shell .top .who .pill')).toHaveText(acct.label, { timeout: 60_000 })
}

const noOverflow = (page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)

test.describe('the new Admin: role and route matrix with interim access to the current Admin @deployed', () => {
  test('measured viewport: 1440 px on desktop, 412 px on the phone', async ({ page }, info) => {
    expect(page.viewportSize().width).toBe(info.project.name === 'chromium-mobile' ? 412 : 1440)
  })

  for (const rank of [6, 4]) {
    test(`rank ${rank}: every one of the 39 destinations opens its screen, its interim link or the role notice, never a placeholder`, async ({ page }, info) => {
      const commit = await liveBuild(page)
      await signInNewAdmin(page, rank)
      const rows = [`build commit named by the page: ${commit}`, 'id | path | minRank | outcome | link | width']
      for (const s of SCREENS) {
        await page.goto(`${ADMIN}/#${s.path}`)
        const main = page.locator('main.content')
        await expect(main).toBeVisible({ timeout: 30_000 })
        let outcome, link = ''
        if (rank < s.minRank) {
          await expect(main.getByRole('alert')).toHaveText('This screen needs a higher role than yours.')
          await expect(main.locator('[data-interim-link]')).toHaveCount(0)
          outcome = 'role notice'
        } else if (INTERIM.includes(s.id)) {
          await expect(main.locator(`[data-interim-access="${s.id}"]`)).toBeVisible({ timeout: 30_000 })
          const p = PILOT_ROUTES[s.id]
          if (p) {
            const a = main.locator(`[data-interim-link="${s.id}"]`)
            await expect(a).toHaveAttribute('href', `${PILOT}/#${p.route}`)
            await expect(a).toHaveAttribute('rel', 'noopener noreferrer')
            await expect(main.locator('button, input, select, textarea')).toHaveCount(0)
            link = `${PILOT}/#${p.route}`
            outcome = 'interim link'
          } else {
            await expect(main.locator(`[data-interim-unavailable="${s.id}"]`)).toBeVisible()
            outcome = 'not available in either Admin'
          }
        } else {
          await expect(main.locator('[data-interim-access]')).toHaveCount(0)
          await expect(main.locator('h1, h2').first()).toBeVisible({ timeout: 30_000 })
          await expect(main.getByText('This screen needs a higher role than yours.')).toHaveCount(0)
          outcome = 'native screen'
        }
        // the screens this change adds must fit; a native screen that does not is recorded as a parity finding, not hidden
        const fits = await noOverflow(page)
        if (outcome !== 'native screen') expect(fits, `${s.id}: no sideways scroll`).toBe(true)
        rows.push(`${s.id} | ${s.path} | ${s.minRank} | ${outcome} | ${link} | ${fits ? 'fits' : 'SIDEWAYS SCROLL'}`)
      }
      await page.goto(`${ADMIN}/#/courses`)
      await page.screenshot({ path: path.join(dir, `s1948-${info.project.name}-rank${rank}-courses.png`) })
      await record(info, `rank${rank}-matrix`, rows.join('\n'))
    })
  }

  test('rank 2 (Counsellor): no access to the new Admin and no interim link', async ({ page }, info) => {
    const commit = await liveBuild(page)
    await signInNewAdmin(page, 2)
    await expect(page.locator('[data-interim-link]')).toHaveCount(0)
    await page.goto(`${ADMIN}/#/courses`)
    await expect(page.locator('[data-no-access]')).toBeVisible({ timeout: 30_000 })
    await expect(page.locator('[data-interim-link]')).toHaveCount(0)
    await page.screenshot({ path: path.join(dir, `s1948-${info.project.name}-rank2.png`) })
    await record(info, 'rank2', `build commit named by the page: ${commit}\n/#/courses: No access, no interim link`)
  })
})

// The deployed phone gate runs only when a targeted spec holds @responsive (deployed-uat.yml). This block makes the phone project run, so the
// matrix above also runs there at 412 px; it first asserts the phone width (G4).
test.describe('the new Admin at phone width @deployed @responsive', () => {
  test('412 px: signed in as rank 6, the menu opens and an interim screen fits with no sideways scroll', async ({ page }, info) => {
    expect(page.viewportSize().width).toBe(412)
    const commit = await liveBuild(page)
    await signInNewAdmin(page, 6)
    await page.goto(`${ADMIN}/#/provider-contacts`)
    const link = page.locator('[data-interim-link="contacts"]')
    await expect(link).toHaveAttribute('href', `${PILOT}/#provider-contacts`, { timeout: 30_000 })
    const box = await link.boundingBox()
    expect(box.x + box.width).toBeLessThanOrEqual(412)
    expect(await noOverflow(page), 'no sideways scroll at 412 px').toBe(true)
    await page.getByRole('button', { name: 'Menu' }).click()
    await expect(page.locator('#admin-nav')).toBeVisible()
    await page.screenshot({ path: path.join(dir, `s1948-${info.project.name}-phone-contacts.png`) })
    await record(info, 'phone', `build commit named by the page: ${commit}\n/#/provider-contacts at 412 px: interim link ${PILOT}/#provider-contacts, no sideways scroll, menu opens`)
  })
})
