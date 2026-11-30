// Guards: PC-20261130-2028-PORTAL-RECONCILE (S1-Build s1409): the existing authorised rank-2 Counsellor UAT identity (Actions secrets SS_UATR2_Email and SS_UATR2_PWD) signs in to the live Portal and one reusable, read-only journey (Courses search, Course details) shows each rendered-ready feedback case's course with its corrected values; no secret is printed and nothing is saved.
// Read-only: it searches and opens Course details only (no save, no proposal, no report). Cases: tests/fixtures/portal/feedback-ready-cases.json.
// Runs in the existing Deployed UAT workflow (targeted when portal/, the fixture or this spec change); no new schedule.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const PORTAL = (process.env.UAT_PORTAL_URL || 'https://studysearch-portal.techm.workers.dev').replace(/\/$/, '')
const FIX = JSON.parse(fs.readFileSync('tests/fixtures/portal/feedback-ready-cases.json', 'utf8'))

async function portalSignIn(page) {
  const email = process.env.UAT_R2_EMAIL?.trim(), password = process.env.UAT_R2_PASSWORD
  if (!email || !password) throw new Error('Missing UAT_R2_EMAIL/UAT_R2_PASSWORD. Configure repository Actions secrets SS_UATR2_Email and SS_UATR2_PWD.')
  await page.goto(`${PORTAL}/#/courses`)
  const emailInput = page.locator('input[type="email"]').first()
  if (await emailInput.isVisible({ timeout: 20_000 }).catch(() => false)) {
    await emailInput.fill(email)
    await page.locator('input[type="password"]').first().fill(password)
    await page.getByRole('button', { name: /^sign in$/i }).click()
  }
  await expect(page.locator('nav[aria-label="Portal"]')).toBeVisible({ timeout: 60_000 })
}

test.describe('Portal rank-2 feedback journey on the live Portal @deployed', () => {

  test('the rank-2 Counsellor identity signs in to the Portal and reaches Courses', async ({ page }) => {
    await portalSignIn(page)
    await expect(page.locator('input[aria-label="Describe the course you want"]')).toBeVisible({ timeout: 30_000 })
  })

  for (const c of FIX.cases) {
    test(`${c.id}: ${c.title} (${c.code}) shows its course and corrected values in Course details`, async ({ page }, info) => {
      await portalSignIn(page)
      let found = false
      const seen = []
      // first the title, then the course code (a provider can list many courses whose titles start the same; the title search ranks them)
      for (const q of [c.query, c.code]) {
        if (found) break
        await page.goto(`${PORTAL}/#/courses?${new URLSearchParams({ q, provider: c.provider_id, providerName: c.provider_name })}`)
        const anyCard = page.locator('article.card.course').first()
        if (!(await anyCard.waitFor({ timeout: 45_000 }).then(() => true).catch(() => false))) { seen.push(`"${q}": no cards`); continue }
        const card = page.locator('article.card.course').filter({ has: page.locator('h3', { hasText: new RegExp(`^${c.title}$`, 'i') }) })
        const n = await card.count()
        if (!n) { seen.push(`"${q}": no card titled ${c.title}; first: ${(await anyCard.locator('h3').innerText().catch(() => ''))}`); continue }
        for (let i = 0; i < n && !found; i++) {
          await card.nth(i).getByRole('button', { name: 'Course details' }).click()
          const region = page.locator('[role="region"][aria-label="Course details"]').last()
          await expect(region).toBeVisible({ timeout: 30_000 })
          // Course details loads after the drawer opens: wait for this course's code, or for the drawer to settle on another course
          const hasCode = await region.getByText(c.code, { exact: false }).first().waitFor({ timeout: 20_000 }).then(() => true).catch(() => false)
          seen.push(`"${q}": ` + ((await card.nth(i).innerText()).split('\n').slice(0, 3).join(' | ')) + (hasCode ? ' [code found]' : ''))
          if (hasCode) {
            found = true
            const english = region.locator('section.d-sec', { has: page.locator('h4', { hasText: 'English language requirements' }) })
            const text = (await english.innerText().catch(() => '')).replace(/\s+/g, ' ')
            for (const v of c.english) expect(text, `${c.id}: English requirements show ${v}`).toContain(v)
            const dir = path.resolve('uat-artifacts'); fs.mkdirSync(dir, { recursive: true })
            fs.writeFileSync(path.join(dir, `s1409-${info.project.name}-${c.id}.txt`), `${c.id} ${c.code} (search "${q}")\n${text}\n`)
            await page.screenshot({ path: path.join(dir, `s1409-${info.project.name}-${c.id}.png`), fullPage: false })
            await info.attach(`${c.id}-english`, { body: text, contentType: 'text/plain' })
          } else {
            await page.keyboard.press('Escape')
          }
        }
      }
      await info.attach(`${c.id}-cards`, { body: seen.join('\n'), contentType: 'text/plain' })
      expect(found, `${c.id}: a card for ${c.code} is found by "${c.query}" (cards opened: ${seen.join(' || ')})`).toBe(true)
    })
  }
})
