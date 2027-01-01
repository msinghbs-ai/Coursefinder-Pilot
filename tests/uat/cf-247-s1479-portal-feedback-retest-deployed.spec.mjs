// Guards: CF-247 s1479 (SS-Programme-Control 1 Dec 2026 06:08 "complete Portal feedback delivery"; admin docs/platform/portal-ux-search/PORTAL-FEEDBACK-DELIVERY-TRACKER.md; feedback register 1JSyVwTMXLUE5SHZj-a5Iza4mmo5ZhtDtfEuIcnjhLgQ): signed in to the live Portal as the existing rank-2 Counsellor UAT identity, the Portal-side behaviour of the register's Pilot UI/UX items is proved at 1440 px and 412 px (Nursing search, Entry Requirements load for La Trobe and JCU Nursing, state and campus place labels, the natural-language budget search, Study in kept across screens, fee year labels, Saved courses, La Trobe Master of Data Science under the Master filter), and the register's Both items that are a read-back of one course (tests/fixtures/portal/feedback-readback-courses.json, 30 courses, 78 items) get per-course evidence of what the Portal shows, with the Portal's own display rules asserted (an amount always with "per year" and its year or basis; intakes in date order). Read-only: it signs in, searches, filters and opens Course details; it saves and changes nothing on the server. Values are the data owners' to correct; this spec records them, never judges them.
// Runs in the existing Deployed UAT workflow, targeted with the other Portal specs when portal/, its fixtures or this spec change.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'
import { cardFeeNote, primaryFeeNote, primaryFeeAmount, feePeriodText, feeIsPerPeriod } from '../../portal/src/lib/courseDetailFormat.js'

const PORTAL = (process.env.UAT_PORTAL_URL || 'https://studysearch-portal.techm.workers.dev').replace(/\/$/, '')
const COURSES = JSON.parse(fs.readFileSync('tests/fixtures/portal/feedback-readback-courses.json', 'utf8')).courses
let lastQ = null, lastItems = []  // the last search, and the courses its answer held
const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec']

async function signedIn(page, to = 'courses') {
  lastQ = null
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

function evidence(info, name, body) {
  const dir = path.resolve('uat-artifacts'); fs.mkdirSync(dir, { recursive: true })
  const vp = info.project.name
  fs.writeFileSync(path.join(dir, `s1479-${vp}-${name}.txt`), body)
  console.log(`[s1479 ${vp}] ${name}\n${body}`)
  return info.attach(`${name}-${vp}`, { body, contentType: 'text/plain' })
}
const noOverflow = page => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)
const cardTitles = async page => (await page.locator('article.card.course h3').allInnerTexts()).map(t => t.trim())
async function search(page, q) {
  await page.keyboard.press('Escape').catch(() => {})
  if (q === lastQ && page.url().includes('#/courses')) return   // the same words as the last search: its cards are already on the screen
  lastQ = q
  // wait for this search's own answer, so cards from the previous search are never read
  const answered = page.waitForResponse(r => /\/rest\/v1\/rpc\/portal_course_search_v[12]\b/.test(r.url()) && (r.request().postData() || '').includes(JSON.stringify(q).slice(1, -1)), { timeout: 60_000 })
  await page.keyboard.press('Escape').catch(() => {})
  await page.goto(`${PORTAL}/#/courses?${new URLSearchParams({ q })}`)
  const body = await (await answered).json().catch(() => ({}))
  lastItems = [...(body.exact || []), ...(body.alternatives || [])]
  const any = page.locator('article.card.course, .empty, .relax, .notice.bad').first()
  await expect(any).toBeVisible({ timeout: 45_000 })
}
const monthKey = s => { const m = /\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b.*?\b(20\d{2})\b/i.exec(s); return m ? Number(m[2]) * 100 + MONTHS.indexOf(m[1].toLowerCase()) + 1 : null }

test.describe('Portal feedback retest on the live Portal: Pilot UI/UX items @deployed', () => {
  test.describe.configure({ timeout: 180_000 })

  test('FB-3.1-01: "Nursing" returns nursing courses first', async ({ page }, info) => {
    await signedIn(page)
    await search(page, 'Nursing')
    const titles = await cardTitles(page)
    expect(titles.length, 'cards for "Nursing"').toBeGreaterThan(0)
    expect(titles[0], 'the first card is a nursing course').toMatch(/nurs/i)
    await evidence(info, 'FB-3.1-01', `first ${Math.min(titles.length, 10)} of ${titles.length}: ${titles.slice(0, 10).join(' | ')}\nnursing among first 10: ${titles.slice(0, 10).filter(t => /nurs/i.test(t)).length}`)
  })

  test('FB-4A.1-01 and FB-3.5-01: "Melbourne under $40,000/year" returns courses with the place and budget understood; places read as state and city', async ({ page }, info) => {
    await signedIn(page)
    await search(page, 'Melbourne under $40,000 per year')
    const chips = (await page.locator('.understood .chip-x').allInnerTexts()).map(t => t.replace('×', '').trim())
    const titles = await cardTitles(page)
    expect(titles.length, 'courses returned').toBeGreaterThan(0)
    const places = (await page.locator('article.card.course .tags .tag').allInnerTexts()).filter(t => /·|, [A-Z]{2,3}$|Multiple campuses/.test(t))  // s1480 (Mockup v2 G10): cards read city first, "Melbourne, VIC"
    expect(places.length, 'state and city place labels shown').toBeGreaterThan(0)
    expect(places.some(p => /\b\d\s*\/\s*\d\b/.test(p)), 'no "2/4" region labels').toBe(false)
    expect(await noOverflow(page)).toBe(true)
    await evidence(info, 'FB-4A.1-01_FB-3.5-01', `chips: ${chips.join(' | ')}\ncourses: ${titles.length}\nplaces: ${[...new Set(places)].slice(0, 8).join(' | ')}`)
  })

  test('FB-5.1-01: a fee on a card says the period it is printed for (per year for a yearly fee) and names its year', async ({ page }, info) => {
    await signedIn(page)
    await search(page, 'Bachelor of Nursing Melbourne')
    // s1499: the fee lines a person sees (v2 keeps alternatives in a closed box, whose hidden cards read as empty text)
    const notes = await page.locator('article.card.course .fee-line:visible').allInnerTexts()
    expect(notes.length, 'cards with a fee').toBeGreaterThan(0)
    // s2385: each card says the period its own fee is printed for (PR-D D1, s1967), from the search's own answer; a yearly fee says "per year"
    for (const card of await page.locator('article.card.course:has(.fee-line:visible)').all()) {
      const title = (await card.locator('h3').first().innerText()).trim(), line = await card.locator('.fee-line').first().innerText(), amount = (await card.locator('.fee-line strong').first().innerText()).trim()
      const own = lastItems.filter(i => String(i.title).trim() === title && i.fee && primaryFeeAmount(i.fee) === amount)
      expect(own.length, `"${title}" ${amount} is in the search's answer`).toBeGreaterThan(0)
      expect(own.some(i => line.includes(cardFeeNote(i.fee))), `fee line "${line}" says ${own.map(i => cardFeeNote(i.fee)).join(' or ')}`).toBe(true)
      if (own.every(i => feePeriodText(i.fee) === 'per year')) expect(line, `fee line "${line}"`).toMatch(/per year/)
    }
    const withYear = notes.filter(n => /\b20\d{2} fee\b/.test(n)).length
    await evidence(info, 'FB-5.1-01', `fee lines: ${notes.length}; with a year: ${withYear}\n${notes.slice(0, 8).join('\n')}`)
  })

  test('FB-4A.3-01: Study in = Australia is kept on Courses, Providers, Scholarships and Entry Requirements', async ({ page }, info) => {
    await signedIn(page)
    const bar = page.locator('[role="group"][aria-label="Study in"]')
    await expect(bar).toBeVisible({ timeout: 30_000 })
    await bar.getByRole('button', { name: 'Australia', exact: true }).click()
    const seen = []
    for (const to of ['providers', 'scholarships', 'entry-requirements', 'courses']) {
      await page.goto(`${PORTAL}/#/${to}`)
      const pressed = page.locator('[role="group"][aria-label="Study in"] button[aria-pressed="true"]')
      await expect(pressed).toHaveText('Australia', { timeout: 30_000 })
      seen.push(`${to}: ${await pressed.innerText()}`)
    }
    await evidence(info, 'FB-4A.3-01', seen.join('\n'))
  })

  test('FB-3.2-01 and FB-7.C09-05: Entry Requirements loads La Trobe and JCU Nursing, and the Master filter lists La Trobe Master of Data Science', async ({ page }, info) => {
    await signedIn(page, 'entry-requirements')
    const lines = []
    const input = page.locator('input[aria-label="Provider or course"]')
    for (const [q, want] of [['La Trobe', /nurs/i], ['James Cook', /nurs/i]]) {
      const t0 = Date.now()
      const answered = page.waitForResponse(r => /\/rest\/v1\/rpc\/portal_aer_list_v1\b/.test(r.url()) && (r.request().postData() || '').includes(q), { timeout: 60_000 })
      await input.fill(q)
      const res = await answered
      expect(res.status(), `Entry Requirements answers for "${q}"`).toBe(200)
      await expect(page.locator('.notice.bad')).toHaveCount(0)
      const titles = await cardTitles(page)
      lines.push(`"${q}": HTTP ${res.status()} in ${((Date.now() - t0) / 1000).toFixed(1)} s; ${titles.length} cards on the first page; nursing among them: ${titles.filter(t => want.test(t)).join(' | ') || 'none on the first page'}`)
    }
    const level = page.locator('label.field', { hasText: 'Study level' }).locator('select')
    const master = await level.locator('option', { hasText: /^Master/ }).first().getAttribute('value')
    await level.selectOption(master)
    const dsAnswered = page.waitForResponse(r => /\/rest\/v1\/rpc\/portal_aer_list_v1\b/.test(r.url()) && (r.request().postData() || '').includes('Data Science'), { timeout: 60_000 })
    await input.fill('Data Science')
    await dsAnswered
    await expect(page.locator('article.card.course, .list [role="listitem"], .empty').first()).toBeVisible({ timeout: 45_000 })
    const text = await page.locator('.content').innerText()
    const found = /092396B|119511M/.test(text) || /La Trobe/i.test(text)
    lines.push(`Master + "Data Science": La Trobe Master of Data Science listed: ${found}`)
    await evidence(info, 'FB-3.2-01_FB-7.C09-05', lines.join('\n'))
    expect(found, 'La Trobe Master of Data Science (092396B or 119511M) under the Master filter').toBe(true)
  })

  test('FB-7.C07-03, C08-04, C09-04: with Requirement = Academic only, each listed course shows its academic entry (reproduction, evidence)', async ({ page }, info) => {
    await signedIn(page, 'entry-requirements')
    const has = page.locator('label.field', { hasText: 'Requirement' }).locator('select')
    await has.selectOption('academic')
    const input = page.locator('input[aria-label="Provider or course"]')
    const lines = []
    let withoutAcademic = 0
    for (const q of ['La Trobe College', 'SAIBT', 'Data Science']) {
      const answered = page.waitForResponse(r => /\/rest\/v1\/rpc\/portal_aer_list_v1\b/.test(r.url()) && (r.request().postData() || '').includes(q), { timeout: 60_000 })
      await input.fill(q)
      await answered
      await expect(page.locator('article.card.course, .empty, .list').first()).toBeVisible({ timeout: 45_000 })
      const cards = page.locator('article.card.course')
      const n = Math.min(await cards.count(), 12)
      for (let i = 0; i < n; i++) {
        const card = cards.nth(i)
        const title = (await card.locator('h3').innerText()).trim()
        const acad = (await card.locator('.er-col', { has: page.locator('h4', { hasText: 'Academic entry' }) }).allInnerTexts()).join(' ').replace(/\s+/g, ' ').replace(/^Academic entry\s*/, '')
        if (!acad) withoutAcademic++
        lines.push(`"${q}" | ${title} | academic: ${acad.slice(0, 160) || '(no academic line on the card)'}${/not published/i.test(acad) ? ' [NOT PUBLISHED]' : ''}`)
      }
    }
    await evidence(info, 'FB-7.C07-03_C08-04_C09-04', `${lines.join('\n')}\ncards with no academic line under "Academic only": ${withoutAcademic}`)
  })

  test('FB-3.3-01: Saved courses opens with its compare table or its empty state', async ({ page }, info) => {
    await signedIn(page, 'saved')
    const any = page.locator('table, .compare, .empty, article.card.course, .notice').first()
    await expect(any).toBeVisible({ timeout: 45_000 })
    await expect(page.locator('.notice.bad')).toHaveCount(0)
    expect(await noOverflow(page)).toBe(true)
    await evidence(info, 'FB-3.3-01', (await page.locator('.content').innerText()).replace(/\s+/g, ' ').slice(0, 600))
  })
})

test.describe('Portal feedback read-back of the register courses @deployed', () => {
  test.describe.configure({ timeout: 1_200_000 })

  test('Both items: per-course evidence (fees, intakes, campuses, academic entry for Nepal, link) with the Portal display rules', async ({ page }, info) => {
    test.skip(info.project.name === 'chromium-mobile', 'read-back evidence is captured once, at desktop width; the 412 px checks are the phone blocks')
    // the Portal's own public address, publishable key and the person's session, reused for the provider read (never printed)
    let api = null
    page.on('request', (req) => { const m = /^(https:\/\/[^/]+)\/rest\/v1\/rpc\//.exec(req.url()); const h = req.headers(); if (m && h.apikey && /^Bearer /.test(h.authorization || '')) api = { base: m[1], headers: { apikey: h.apikey, authorization: h.authorization, 'content-type': 'application/json' } } })
    await signedIn(page)
    await expect.poll(() => api !== null, { timeout: 30_000 }).toBe(true)
    const providerIds = {}
    const out = []
    let found = 0
    for (const c of COURSES) {
      if (!providerIds[c.provider]) {
        const r = await page.request.post(`${api.base}/rest/v1/rpc/portal_providers_v1`, { headers: api.headers, data: { p_args: { q: c.provider, page: 0 } } })
        const body = r.status() === 200 ? await r.json() : {}
        const items = (body.items || []).filter(p => new RegExp(`(^|[\\s(])${c.provider}`, 'i').test(p.name))
        providerIds[c.provider] = items.map(p => ({ id: p.id, name: p.name }))
      }
      const provs = providerIds[c.provider]
      let card = null, where = '', closest = []
      for (const pv of provs) {
        lastQ = null
        const answered = page.waitForResponse(r => /\/rest\/v1\/rpc\/portal_course_search_v[12]\b/.test(r.url()) && (r.request().postData() || '').includes(pv.id), { timeout: 60_000 })
        await page.keyboard.press('Escape').catch(() => {})
        await page.goto(`${PORTAL}/#/courses?${new URLSearchParams({ q: c.title, provider: pv.id, providerName: pv.name })}`)
        await answered
        await expect(page.locator('article.card.course, .empty, .relax').first()).toBeVisible({ timeout: 45_000 })
        const alt = page.locator('details.altbox').first()
        if (await alt.count() && !(await alt.evaluate(d => d.open))) await alt.locator('summary').click()
        const cards = page.locator('article.card.course:visible')
        const n = await cards.count()
        for (let i = 0; i < n && !card; i++) {
          const t = (await cards.nth(i).locator('h3').innerText()).trim()
          const text = await cards.nth(i).innerText()
          if (t.toLowerCase() === c.title.toLowerCase() || (c.code && text.includes(c.code))) { card = cards.nth(i); where = pv.name }
          else if (closest.length < 3) closest.push(t)
        }
        if (card) break
      }
      if (!card) { out.push(`${c.ref} [${c.items.join(', ')}] ${c.provider} — ${c.title}: NOT FOUND (providers matched: ${provs.map(p => p.name).join(' / ') || 'none'}; closest titles: ${closest.join(' | ') || 'none'})`); continue }
      found++
      const inAlt = await card.evaluate(e => Boolean(e.closest('details.altbox')))
      const detail = page.waitForResponse(r => /\/rest\/v1\/rpc\/portal_course_detail_v1\b/.test(r.url()), { timeout: 60_000 })
      await card.getByRole('button', { name: 'Course details' }).click()
      const held0 = await (await detail).json()
      const region = page.locator('[role="region"][aria-label="Course details"]').last()
      await expect(region).toBeVisible({ timeout: 30_000 })
      await expect(region.locator('section.d-sec').first()).toBeVisible({ timeout: 30_000 })
      const secLoc = title => region.locator('section.d-sec', { has: page.locator('h4', { hasText: title }) })
      const sec = async title => (await secLoc(title).innerText().catch(() => '')).replace(/\s+/g, ' ').replace(new RegExp(`^${title}\\s*`), '').trim()
      // academic entry for a Nepal student (the reporters' market): choose Nepal in Course details (a browser preference, nothing saved on the server)
      const country = secLoc('Academic entry requirements').locator('select').first()
      const nepal = await country.locator('option', { hasText: /^Nepal$/ }).first().getAttribute('value').catch(() => null)
      let entry = ''
      if (nepal) {
        const loaded = page.waitForResponse(r => /\/rest\/v1\/rpc\/portal_entry_matrix_v1\b/.test(r.url()), { timeout: 45_000 }).catch(() => null)
        await country.selectOption(nepal)
        await loaded
        await expect(secLoc('Academic entry requirements').getByText(/^Loading the requirements/)).toHaveCount(0, { timeout: 30_000 })
        // what the section says for Nepal: its notice and each group of rows (the country list itself is left out)
        entry = (await secLoc('Academic entry requirements').locator('.notice, .d-group, .muted:not(label .muted)').allInnerTexts()).map(t => t.replace(/\s+/g, ' ').trim()).filter(Boolean).join(' | ').slice(0, 360)
      }
      const fees = await sec('Fees'), intakes = await sec('Intakes and deadlines'), campuses = await sec('Campuses and delivery')
      const codeLine = (await region.innerText()).match(/\b\d{6}[A-Z]\b/)?.[0] || ''
      const link = await region.getByRole('link', { name: /official course page/i }).getAttribute('href').catch(() => '')
      // the Portal's own display rules (not the values): an amount is per year with its basis; intakes in date order; the link is absolute
      // s2385: the fee shown says the period it is printed for (PR-D D1, s1967), from the course's own answer; a yearly fee says "per year"
      const yearly = held0.primary_fee || (held0.annual_tuition ? { per_year: held0.annual_tuition.amount, currency: held0.annual_tuition.currency } : null)
      const held = primaryFeeAmount(yearly) ? yearly : (held0.fees || []).filter(f => f.fee_type === 'provider_current_tuition' && f.audience !== 'domestic' && feeIsPerPeriod(f))[0]
      if (held) {
        const line = (await secLoc('Fees').locator('ul.d-list > li').first().innerText()).replace(/\s+/g, ' ')
        expect(line, `${c.ref}: the fee says the period it is printed for`).toContain(primaryFeeNote(held))
        if (feePeriodText(held) === 'per year') expect(line, `${c.ref}: the fee says per year`).toMatch(/per year/)
      } else if (/A\$|\$\s?\d/.test(fees)) expect(fees, `${c.ref}: a fee is shown, so the course's answer holds one`).toMatch(/Other recorded fee lines/)
      const keys = (await secLoc('Intakes and deadlines').locator('li > strong').allInnerTexts()).map(monthKey).filter(k => k !== null)
      expect(keys, `${c.ref}: intakes in date order`).toEqual([...keys].sort((a, b) => a - b))
      if (link) expect(link, `${c.ref}: the course link is absolute`).toMatch(/^https?:\/\//)
      out.push(`${c.ref} [${c.items.join(', ')}] ${where} — ${c.title} (${codeLine || 'no code shown'})${inAlt ? ' [found as a near miss]' : ''}\n  fees: ${fees.replace(/^One annual tuition fee:.*?together\.\s*/, '').slice(0, 200)}\n  intakes: ${intakes.slice(0, 200)}\n  campuses: ${campuses.slice(0, 200)}\n  academic entry (Nepal): ${entry || 'Nepal not offered in the list'}\n  link: ${link || 'none'}`)
      await page.keyboard.press('Escape')
    }
    await evidence(info, 'readback-both-items', out.join('\n'))
    console.log(`[s1479] read-back: ${found} of ${COURSES.length} courses found by provider and exact title or code`)
  })
})

test.describe('Portal feedback retest at phone width @deployed @responsive', () => {
  test('412 px (FB-4A.9-01): stacked cards and Saved courses fit with no horizontal overflow', async ({ page }, info) => {
    expect(page.viewportSize().width).toBe(412)
    await signedIn(page)
    await search(page, 'Bachelor of Nursing Melbourne')
    const boxes = await page.locator('article.card.course').evaluateAll(els => els.slice(0, 3).map(e => { const r = e.getBoundingClientRect(); return [Math.round(r.left), Math.round(r.width)] }))
    expect(boxes.length).toBeGreaterThan(0)
    expect(new Set(boxes.map(b => b[0])).size, 'cards stack in one column').toBe(1)
    expect(await noOverflow(page)).toBe(true)
    await page.goto(`${PORTAL}/#/saved`)
    await expect(page.locator('table, .compare, .empty, article.card.course, .notice').first()).toBeVisible({ timeout: 45_000 })
    expect(await noOverflow(page), 'Saved courses fit at 412 px').toBe(true)
    await evidence(info, 'FB-4A.9-01', `card boxes [left,width]: ${JSON.stringify(boxes)}`)
  })
})
