// Guards: CF-247 s1791 (COORD-20261207-374; plan claude/s1-currency-validator-plan-2026-12-07.md section 3): the Portal shows the currency validator's counsellor notes from portal_course_notes_v1 in the plan's exact wording, as a caution under the fee, the start dates and the course link in course rows, course details and the proposal sheet; the notes are read only and never enter a search request (P1 to P3, synthetic data only)
// CF-247 s1791. portal/src/lib/courseNotesFormat.js, portal/src/lib/courseNotes.js, portal/src/components/CourseNotes.jsx
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { NOTE_WORDING, noteLine, groupNotes, hasNotes } from '../../portal/src/lib/courseNotesFormat.js'

const read = p => fs.readFileSync(p, 'utf8')
// synthetic course ids and notes only (P1 to P3): no real student or course data
const A = '00000000-0000-4000-8000-0000000000a1'
const B = '00000000-0000-4000-8000-0000000000b2'

test('every counsellor code reads in the plan\'s section 3 wording, word for word', () => {
  const at = (code, extra = {}) => noteLine({ course_id: A, code, year: 2026, reporting_year: 2027, ...extra })?.text
  expect(at('LINK_MISSING')).toBe("We don't have the official course page yet. Check the university website.")
  expect(at('LINK_OLD_YEAR', { year: 2025 })).toBe('The course link opens the 2025 page. Check the 2027 page on the university website.')
  expect(at('LINK_NOT_INTERNATIONAL')).toBe('The course page may open for local students. Choose "International" on the page.')
  expect(at('LINK_BROKEN')).toBe('The course page has moved. Search the university website.')
  expect(at('FEE_PREVIOUS_YEAR')).toBe("This fee is for 2026. The 2027 fee isn't confirmed yet.")
  expect(at('FEE_MISSING')).toBe("The international fee isn't available yet.")
  expect(at('INTAKE_PREVIOUS_YEAR')).toBe("These start dates are for 2026. 2027 dates aren't confirmed yet.")
  expect(at('INTAKE_MISSING')).toBe("Start dates aren't confirmed yet.")
  expect(Object.keys(NOTE_WORDING).sort()).toEqual(['FEE_MISSING', 'FEE_PREVIOUS_YEAR', 'INTAKE_MISSING', 'INTAKE_PREVIOUS_YEAR', 'LINK_BROKEN', 'LINK_MISSING', 'LINK_NOT_INTERNATIONAL', 'LINK_OLD_YEAR'])
})

test('no year is written into the wording (rolling years): the years come from the note', () => {
  const src = read('portal/src/lib/courseNotesFormat.js').replace(/^\s*\/\/.*$/gm, '')
  expect(src).not.toMatch(/\b20[2-9][0-9]\b/)
  expect(noteLine({ code: 'FEE_PREVIOUS_YEAR', year: 2027, reporting_year: 2028 }).text).toBe("This fee is for 2027. The 2028 fee isn't confirmed yet.")
  // a year the wording needs and the note lacks: the read's own message is shown as it is, never a guessed year
  expect(noteLine({ code: 'FEE_PREVIOUS_YEAR', message: "This fee is for 2026. The 2027 fee isn't confirmed yet." }).text).toBe("This fee is for 2026. The 2027 fee isn't confirmed yet.")
  expect(noteLine({ code: 'FEE_PREVIOUS_YEAR' })).toBeNull()
})

test('notes group by course and slot; provider-only and unknown codes are not shown to counsellors', () => {
  const g = groupNotes([
    { course_id: A, code: 'FEE_PREVIOUS_YEAR', year: 2026, reporting_year: 2027 },
    { course_id: A, code: 'INTAKE_MISSING' },
    { course_id: A, code: 'LINK_NOT_INTERNATIONAL' },
    { course_id: A, code: 'LINK_NOT_INTERNATIONAL' },
    { course_id: B, code: 'ENGINE_NOT_UPDATING', message: 'internal' },
    { course_id: B, code: 'SOMETHING_NEW', message: 'internal' },
  ])
  expect(g[A].fee.map(l => l.code)).toEqual(['FEE_PREVIOUS_YEAR'])
  expect(g[A].intake.map(l => l.code)).toEqual(['INTAKE_MISSING'])
  expect(g[A].link.map(l => l.code)).toEqual(['LINK_NOT_INTERNATIONAL'])
  expect(g[B]).toBeUndefined()
  expect(hasNotes(g[A])).toBe(true)
  expect(groupNotes({ notes: [{ course_id: B, code: 'LINK_BROKEN' }] })[B].link).toHaveLength(1)
  expect(groupNotes(null)).toEqual({})
})

test('the caution sits under the fee, the start dates and the course link in rows, cards, details and the proposal sheet', () => {
  const row = read('portal/src/components/CourseRow.jsx')
  expect(row).toContain('<Caution lines={notes.fee} className="small" />')
  expect(row).toContain("const below = [...(notes?.intake || []), ...(notes?.link || [])]")
  for (const f of ['portal/src/screens/Courses.jsx', 'portal/src/screens/Saved.jsx', 'portal/src/screens/EntryRequirements.jsx']) {
    expect(read(f), f).toContain('notes={notesFor(c.course_id)}')
  }
  const cards = read('portal/src/screens/Courses.jsx')
  for (const s of ['notes?.fee', 'notes?.intake', 'notes?.link']) expect(cards).toContain(`<Caution lines={${s}} className="small" />`)
  const d = read('portal/src/components/CourseDetails.jsx')
  for (const s of ['notes?.fee', 'notes?.intake', 'notes?.link']) expect(d).toContain(`<Caution lines={${s}} />`)
  const sheet = read('portal/src/screens/ProposalSheet.jsx')
  for (const s of ['fee', 'intake', 'link']) expect(sheet).toContain(`<Caution lines={notesFor(k.courseId).${s}} />`)
  expect(read('portal/src/styles.css')).toContain('.lr-notes { grid-column:1 / -1')
})

test('the notes are read only, by course id, and never reach a search request (P1 to P3)', () => {
  const hook = read('portal/src/lib/courseNotes.js').replace(/^\s*\/\/.*$/gm, '')
  expect(hook).toContain("const FN = 'portal_course_notes_v1'")
  expect(hook).toContain('rpc(FN, { [argName]: ids })')
  expect(hook).not.toMatch(/\.from\(|supabase|\.insert\(|\.update\(|\.upsert\(/)
  expect(hook).not.toMatch(/student|profile|market/i)
  for (const f of ['portal/src/lib/search.js', 'portal/src/lib/searchCore.js', 'portal/src/lib/searchIndex.js', 'portal/src/workers/searchIndex.worker.js']) {
    expect(read(f), f).not.toMatch(/courseNotes|portal_course_notes|notesFor/)
  }
  // a read that is not live yet shows nothing and breaks nothing
  expect(hook).toContain("if (e.kind !== 'missing') throw e")
  expect(hook).toContain('off = true')
})

const SUPA = 'https://example.supabase.co'
async function portal(page, run, { notesLive = true, courses = 1, maxIds = 200 } = {}) {
  process.env.VITE_SUPABASE_URL = SUPA
  process.env.VITE_SUPABASE_PUBLISHABLE_KEY = 'sb_publishable_synthetic_test_key'
  const path = await import('node:path')
  const { createServer } = await import('vite')
  const srv = await createServer({ root: path.resolve('portal'), configFile: path.join(path.resolve('portal'), 'vite.config.js'), logLevel: 'error', server: { host: '127.0.0.1', port: 0, strictPort: false } })
  await srv.listen()
  const calls = []
  try {
    const b = `http://127.0.0.1:${srv.httpServer.address().port}`
    await page.addInitScript(([key]) => {
      const now = Math.floor(Date.now() / 1000)
      localStorage.setItem(key, JSON.stringify({ access_token: 'synthetic', refresh_token: 'synthetic', token_type: 'bearer', expires_in: 3600, expires_at: now + 3600,
        user: { id: '00000000-0000-4000-8000-000000000001', email: 'counsellor@example.test', aud: 'authenticated', role: 'authenticated', user_metadata: { full_name: 'Synthetic Counsellor' } } }))
    }, ['sb-example-auth-token'])
    const make = i => ({ ...course, course_id: i === 0 ? A : `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`, title: `${course.title} ${i || ''}`.trim() })
    const course = { course_id: A, title: 'Bachelor of Synthetic Studies', provider_name: 'Example Institute (synthetic)', level: 'Bachelor', city: 'SYDNEY', state_code: 'NSW',
      duration_value: 3, duration_unit: 'years', fee: { amount: 38500, currency: 'AUD', basis: 'annual', year: 2026, source: 'provider' }, intakes: [], course_url: 'https://example.test/c' }
    await page.route(`${SUPA}/**`, async (route) => {
      const url = new URL(route.request().url())
      if (url.pathname.includes('/functions/v1/')) return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify({ items: [] }) })
      const m = /\/rest\/v1\/rpc\/([a-z0-9_]+)/.exec(url.pathname)
      const fn = m ? m[1] : ''
      calls.push({ fn, body: route.request().postData() || '' })
      if (fn === 'portal_course_notes_v1') {
        if (!notesLive) return route.fulfill({ status: 404, contentType: 'application/json', body: JSON.stringify({ code: 'PGRST202', message: 'Could not find the function public.portal_course_notes_v1 in the schema cache' }) })
        const ids = JSON.parse(route.request().postData() || '{}').course_ids || []
        if (ids.length > maxIds) return route.fulfill({ status: 400, contentType: 'application/json', body: JSON.stringify({ code: '22023', message: 'INVALID_INPUT: too many courses in one request' }) })
        // the live row shape (S1BUILD-20261207-001): course_id, field, code, message; the message already carries the years
        return route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(ids.flatMap(id => [
          { course_id: id, field: 'fee', code: 'FEE_PREVIOUS_YEAR', message: "This fee is for 2026. The 2027 fee isn't confirmed yet." },
          { course_id: id, field: 'intake', code: 'INTAKE_MISSING', message: "Start dates aren't confirmed yet." },
          { course_id: id, field: 'link', code: 'LINK_NOT_INTERNATIONAL', message: 'The course page may open for local students. Choose "International" on the page.' },
        ])) })
      }
      const reply = {
        admin_read: { authenticated: true, role_rank: 2, role: 'counsellor' },
        portal_settings_v1: { search_function_version: 'v2', priority_source_countries: ['IN'], default_view: 'list', match_pill: false },
        portal_lookups_v1: { destinations: [{ code: 'AU', name: 'Australia', providers: 1 }], markets: [{ code: 'IN', name: 'India' }] },
        portal_saved_list_v1: { items: [], saved_max: 50, compare_max: 4 },
        portal_course_search_v2: { understood: [], unresolved: [], exact: Array.from({ length: courses }, (_, i) => make(i)), exact_total: courses, alternatives: [], alternatives_total: 0, alternative_groups: [], statement: '1 course.', sort: 'best', sorts: ['best'], removed_kinds: [], total: 1 },
        portal_course_detail_v1: { course_id: A, title: course.title, provider: { name: course.provider_name }, primary_fee: { per_year: 38500, currency: 'AUD', year: 2026 }, fees: [], intakes: [], campuses: [], official_url: 'https://example.test/c' },
      }[fn]
      await route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(reply === undefined ? {} : reply) })
    })
    await page.goto(`${b}/#/courses?q=synthetic`)
    await expect(page.locator('p.statement')).toBeVisible({ timeout: 30_000 })
    await run(calls)
  } finally { await srv.close() }
}

test.describe('mocked browser: s1791 counsellor notes', () => {
  test('the list row and Course details show the cautions; only course ids are sent, and never with a search', async ({ page }) => {
    test.setTimeout(120_000)
    await portal(page, async calls => {
      const row = page.locator('.list-row[role="listitem"]').first()
      await expect(row.locator('.lr-cell[data-k="Tuition per year"] .caution')).toHaveText("⚠ This fee is for 2026. The 2027 fee isn't confirmed yet.")
      await expect(row.locator('.lr-notes .caution')).toHaveText(["⚠ Start dates aren't confirmed yet.", '⚠ The course page may open for local students. Choose "International" on the page.'])
      await row.getByRole('button', { name: 'Course details' }).click()
      const d = page.locator('.details')
      await expect(d.locator('.caution[data-note="FEE_PREVIOUS_YEAR"]')).toBeVisible()
      await expect(d.locator('.caution[data-note="INTAKE_MISSING"]')).toBeVisible()
      await expect(d.locator('.caution[data-note="LINK_NOT_INTERNATIONAL"]')).toBeVisible()
      const notes = calls.filter(c => c.fn === 'portal_course_notes_v1')
      expect(notes.length).toBeGreaterThan(0)
      for (const c of notes) expect(Object.keys(JSON.parse(c.body))).toEqual(['course_ids'])
      for (const c of calls.filter(c => /search/.test(c.fn))) expect(c.body).not.toMatch(/confirmed|caution|FEE_PREVIOUS_YEAR|INTAKE_MISSING|LINK_/)
    })
  })

  test('before the read is live the screen shows no caution and no error', async ({ page }) => {
    test.setTimeout(120_000)
    await portal(page, async calls => {
      await expect(page.locator('.list-row[role="listitem"]')).toHaveCount(1)
      await expect.poll(() => calls.filter(c => c.fn === 'portal_course_notes_v1').length).toBe(2)  // course_ids, then p_course_ids once
      await expect(page.locator('.caution')).toHaveCount(0)
      await expect(page.locator('.notice.bad')).toHaveCount(0)
    }, { notesLive: false })
  })

  test('a list over the read\'s per-call limit is read again in halves, so every course still shows its notes', async ({ page }) => {
    test.setTimeout(120_000)
    await portal(page, async calls => {
      await expect(page.locator('.list-row[role="listitem"]')).toHaveCount(3)
      await expect(page.locator('.lr-cell[data-k="Tuition per year"] .caution')).toHaveCount(3)
      const sizes = calls.filter(c => c.fn === 'portal_course_notes_v1').map(c => JSON.parse(c.body).course_ids.length)
      expect(sizes[0]).toBe(3)
      expect(Math.min(...sizes)).toBe(1)                                                 // halved down to what the read takes
    }, { courses: 3, maxIds: 1 })
  })
})
