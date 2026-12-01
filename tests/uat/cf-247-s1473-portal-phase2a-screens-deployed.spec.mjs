// Guards: CF-247 s1473 (PC-20261130-WEEKEND-24X7-DELIVERY; S1-Portal-UX-Search design §18.5 and S1-Portal-Admin-Config §24.6 A3–A8): the live Portal, signed in as the existing rank-2 Counsellor UAT identity, shows the Phase 2A screens at the measured desktop (1440 px) and phone (Pixel 7, 412 px) widths: the display time zone line on the Dashboard (S6a), the "describe the course, not the student" line under both search boxes (S6c, §25.3 item 2), no horizontal overflow, and Course details intakes in date order (FB-8A.04; Bachelor of Accounting cards, Charles Sturt first when shown). Read-only: it signs in, searches and opens Course details, and opens then cancels the Clear history confirm step (S7c); it saves, clears and changes nothing. No secret is printed.
// Runs in the existing Deployed UAT workflow (targeted with s1409 when portal/ or this spec change); the phone project runs it because it is @deployed.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const PORTAL = (process.env.UAT_PORTAL_URL || 'https://studysearch-portal.techm.workers.dev').replace(/\/$/, '')
const HELP = "Describe the course, not the student. Don't type names or contact details."
const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec']

async function portalSignIn(page, to) {
  const email = process.env.UAT_R2_EMAIL?.trim(), password = process.env.UAT_R2_PASSWORD
  if (!email || !password) throw new Error('Missing UAT_R2_EMAIL/UAT_R2_PASSWORD. Configure repository Actions secrets SS_UATR2_Email and SS_UATR2_PWD.')
  await page.goto(`${PORTAL}/#/${to}`)
  const emailInput = page.locator('input[type="email"]').first()
  if (await emailInput.isVisible({ timeout: 20_000 }).catch(() => false)) {
    await emailInput.fill(email)
    await page.locator('input[type="password"]').first().fill(password)
    await page.getByRole('button', { name: /^sign in$/i }).click()
  }
  await expect(page.locator('nav[aria-label="Portal"]')).toBeVisible({ timeout: 60_000 })
}

async function evidence(page, info, name, body) {
  const dir = path.resolve('uat-artifacts'); fs.mkdirSync(dir, { recursive: true })
  const vp = page.viewportSize()
  const line = `${name} @ ${vp.width}x${vp.height}\n${body}\n`
  fs.writeFileSync(path.join(dir, `s1473-${info.project.name}-${name}.txt`), line)
  await page.screenshot({ path: path.join(dir, `s1473-${info.project.name}-${name}.png`), fullPage: false })
  await info.attach(`${name}-${info.project.name}`, { body: line, contentType: 'text/plain' })
}

// WCAG contrast of an element's text against the first opaque background behind it (s1476: the helper line on the dark search panel)
const contrast = loc => loc.evaluate((el) => {
  const rgb = (c) => (c.match(/[\d.]+/g) || []).map(Number)
  const lum = ([r, g, b]) => { const f = (v) => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4 }; return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b) }
  const fg = rgb(getComputedStyle(el).color); let n = el; let bg = [255, 255, 255, 0]
  while (n && (bg.length > 3 && bg[3] === 0 || bg.length < 3)) { bg = rgb(getComputedStyle(n).backgroundColor); n = n.parentElement }
  const a = fg[3] ?? 1, mix = fg.slice(0, 3).map((v, i) => v * a + bg[i] * (1 - a))
  const [l1, l2] = [lum(mix), lum(bg)].sort((x, y) => y - x)
  return (l1 + 0.05) / (l2 + 0.05)
})
const noOverflow = page => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)

test.describe('Portal Phase 2A screens on the live Portal @deployed', () => {
  test('measured viewport: 1440 px on desktop, 412 px on the phone', async ({ page }, info) => {
    expect(page.viewportSize().width).toBe(info.project.name === 'chromium-mobile' ? 412 : 1440)
  })

  test('Dashboard: the display time zone line (S6a) and the search helper line (S6c), no horizontal overflow', async ({ page }, info) => {
    await portalSignIn(page, '')
    const tz = page.locator('p.tz-note')
    await expect(tz).toBeVisible({ timeout: 30_000 })
    await expect(tz).toContainText(/^Times shown in /)
    await expect(page.locator('p.search-help').first()).toHaveText(HELP)
    const ratio = await contrast(page.locator('section.hero p.search-help').first())
    expect(ratio, `helper line contrast ${ratio.toFixed(2)}:1 (s1476 fix)`).toBeGreaterThanOrEqual(4.5)
    expect(await noOverflow(page), 'no horizontal overflow on the Dashboard').toBe(true)
    await evidence(page, info, 'dashboard', `${(await tz.innerText()).replace(/\s+/g, ' ')}\n${await page.locator('p.search-help').first().innerText()}`)
  })

  test('Dashboard: Clear history is offered with a confirm step (S7c); this read-only check never confirms it', async ({ page }, info) => {
    await portalSignIn(page, '')
    const btn = page.locator('.clear-history button', { hasText: 'Clear history' }).first()
    await expect(btn).toBeVisible({ timeout: 30_000 })
    await btn.click()
    await expect(page.locator('.clear-history [role="group"]')).toContainText('Clear your recent searches and opened items? Proposals, saved courses and reports are not affected.')
    await page.locator('.clear-history button', { hasText: 'Cancel' }).click()  // Cancel only: nothing is cleared
    await expect(page.locator('.clear-history [role="group"]')).toHaveCount(0)
    await evidence(page, info, 'clear-history-cancelled', 'confirm shown, then cancelled; nothing cleared')
  })

  test('Courses: the search helper line sits under the search box (S6c), no horizontal overflow', async ({ page }, info) => {
    await portalSignIn(page, 'courses')
    await expect(page.locator('input[aria-label="Describe the course you want"]')).toBeVisible({ timeout: 30_000 })
    await expect(page.locator('p.search-help').first()).toHaveText(HELP)
    expect(await noOverflow(page), 'no horizontal overflow on Courses').toBe(true)
    await evidence(page, info, 'courses', await page.locator('p.search-help').first().innerText())
  })

  test('FB-8A.04: Course details lists intakes in date order (Bachelor of Accounting cards, Charles Sturt first when shown)', async ({ page }, info) => {
    await portalSignIn(page, 'courses')
    await page.goto(`${PORTAL}/#/courses?${new URLSearchParams({ q: 'Bachelor of Accounting' })}`)
    const cards = page.locator('article.card.course')
    await expect(cards.first(), 'cards for "Bachelor of Accounting"').toBeVisible({ timeout: 45_000 })
    const n = await cards.count()
    const order = [...Array(n).keys()]
    for (let i = n - 1; i >= 0; i--) if (/Charles Sturt/i.test(await cards.nth(i).innerText())) { order.splice(order.indexOf(i), 1); order.unshift(i) }
    const log = []
    let checked = 0
    for (const i of order.slice(0, 3)) {
      await cards.nth(i).getByRole('button', { name: 'Course details' }).click()
      const region = page.locator('[role="region"][aria-label="Course details"]').last()
      const sec = region.locator('section.d-sec', { has: page.locator('h4', { hasText: 'Intakes and deadlines' }) })
      await expect(sec).toBeVisible({ timeout: 30_000 })
      const shown = await sec.locator('li > strong').allInnerTexts()
      const keys = shown.map(s => {
        const m = /\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b.*?\b(20\d{2})\b/i.exec(s)
        return m ? Number(m[2]) * 100 + MONTHS.indexOf(m[1].toLowerCase()) + 1 : null
      }).filter(k => k !== null)
      const title = (await cards.nth(i).innerText()).split('\n').slice(0, 2).join(' | ')
      log.push(`${title}: ${shown.join(' | ') || '(no intake recorded)'}`)
      expect(keys, `intakes in date order for ${title}: ${shown.join(' | ')}`).toEqual([...keys].sort((a, b) => a - b))
      expect(await noOverflow(page), 'no horizontal overflow with Course details open').toBe(true)
      checked++
      await page.keyboard.press('Escape')
    }
    await evidence(page, info, 'accounting-intakes', log.join('\n'))
    expect(checked).toBeGreaterThan(0)
  })
})

// The deployed phone gate runs only when a targeted spec holds @responsive (deployed-uat.yml). This block makes the phone project run (the
// block above then also runs there, at 412 px); it first asserts the phone width (G4).
test.describe('Portal Phase 2A screens at phone width @deployed @responsive', () => {
  test('412 px: signed in, the search box, helper line and time zone line fit with no horizontal overflow', async ({ page }, info) => {
    expect(page.viewportSize().width).toBe(412)
    await portalSignIn(page, '')
    await expect(page.locator('p.search-help').first()).toHaveText(HELP)
    await expect(page.locator('p.tz-note')).toBeVisible({ timeout: 30_000 })
    expect(await noOverflow(page), 'no horizontal overflow at 412 px').toBe(true)
    await evidence(page, info, 'phone-dashboard', `${page.viewportSize().width}px`)
  })
})
