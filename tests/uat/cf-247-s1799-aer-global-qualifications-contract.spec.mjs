// Guards: CF-247 s1799 (Platform Admin 7 Dec 2026 21:53 via COORD-20261207-413 and -414; s930; s557): when a student's country is chosen, the Course detail blade, the Provider entry matrix and the Layer 4 entry-requirement review also show the provider's global qualifications (IB, Cambridge, Pearson, AP and others) from the signed read public.admin_aer_global_qualifications_v1: each applies, is not yet confirmed for the country, or is greyed out with the reason the provider limits it to other countries; labels come from ref.aer_qualifications; "No global qualifications published" when there are none; read only, any StudySearch role, anon refused, no consumer API change.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { test, expect } from '@playwright/test'
import { createServer } from 'vite'
import { groupRows, minimumText, subjectsText } from '../../src/lib/global-qualifications.js'

const M = fs.readFileSync('supabase/migrations/20261213237000_cf247_s1799_aer_global_qualifications_read.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const src = f => fs.readFileSync(`src/${f}`, 'utf8')
const root = fileURLToPath(new URL('../fixtures/global-quals/', import.meta.url))
const repo = fileURLToPath(new URL('../../', import.meta.url))
const provider = '00000000-0000-0000-0000-0000000000a1'

const read = country => ({
  provider_id: provider, provider_name: 'Example University', country, country_name: country === 'IN' ? 'India' : 'Nepal', course_id: null,
  course_rows_elsewhere: 0, counts: { yes: 1, no: 1, unconfirmed: 1, listed: 0 },
  rows: [
    { id: 'r1', code: 'IB_DP', label: 'International Baccalaureate Diploma', level: 'Undergraduate', min_grade: '24 points', status: 'active', applies: 'yes',
      subject_minimums: [{ subject: 'English', min_grade: '4' }], source_url: 'https://example.edu/entry', quote: 'IB 24 points' },
    { id: 'r2', code: 'CAIE_AL', label: 'Cambridge International AS & A Level', level: 'Undergraduate', min_grade: null, no_printed_minimum: true,
      status: 'proposed', applies: 'unconfirmed', reason: "Which countries this applies to is not yet read from the provider's page.", subject_minimums: [] },
    { id: 'r3', code: 'AP', label: 'Advanced Placement examinations', level: 'Undergraduate', min_grade: '3 in 3 subjects', status: 'active', applies: 'no',
      applicable_countries: ['US', 'CA'], reason: 'The provider lists this qualification only for US, CA.', subject_minimums: [], source_url: 'javascript:alert(1)' },
  ],
  countries: [{ code: 'IN', name: 'India' }, { code: 'NP', name: 'Nepal' }],
})

let server
let base

test.beforeAll(async () => {
  server = await createServer({
    root, logLevel: 'silent', configFile: false,
    // its own dependency cache: the shared node_modules/.vite belongs to the app's dev server, which other specs import from directly
    cacheDir: fs.mkdtempSync(path.join(os.tmpdir(), 'vite-s1799-')),
    define: {
      'import.meta.env.VITE_SUPABASE_URL': JSON.stringify('https://example.supabase.co'),
      'import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY': JSON.stringify('sb_publishable_coursefinder_test'),
    },
    esbuild: { jsx: 'automatic' },
    server: { host: '127.0.0.1', port: 0, hmr: false, fs: { allow: [repo] } },
  })
  await server.listen()
  base = `http://127.0.0.1:${server.httpServer.address().port}`
})

test.afterAll(async () => { await server?.close() })

async function mock(page, answer) {
  const calls = []
  await page.route('https://example.supabase.co/**', route => {
    const url = new URL(route.request().url())
    if (url.pathname.startsWith('/auth/v1/')) return route.fulfill({ json: {} })
    const body = route.request().postDataJSON()
    calls.push({ name: url.pathname.split('/').at(-1), body })
    return typeof answer === 'function' ? route.fulfill(answer(body)) : route.fulfill({ json: answer })
  })
  return calls
}

test('the read: signed, read only, any StudySearch role, anon refused, nothing dropped (G3 untouched)', () => {
  expect(body).toContain('stable security definer')
  expect(body).toContain("set search_path to ''")
  expect(body).toContain("if auth.uid() is null or v_rank < 1 then")
  expect(body).toContain("raise exception 'assigned StudySearch role required' using errcode = '42501';")
  expect(body).toContain('revoke all on function public.admin_aer_global_qualifications_v1(uuid, text, uuid) from public, anon;')
  expect(body).toContain('grant execute on function public.admin_aer_global_qualifications_v1(uuid, text, uuid) to authenticated;')
  expect(body).not.toMatch(/\b(update|delete from|truncate|drop)\b/i)
  expect(body).not.toMatch(/insert into (?!pipeline\.component_register)/)
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/website_|zoho_|\bapi\./)
})

test('the read: applies yes for global or all, the country list decides when it is set, unresolved is not yet confirmed; labels from the reference table', () => {
  expect(body).toContain("when cardinality(coalesce(r.applicable_countries, '{}'::text[])) > 0 then")
  expect(body).toContain("case when v_cc is null then 'listed' when v_cc = any (r.applicable_countries) then 'yes' else 'no' end")
  expect(body).toContain("when lower(coalesce(r.applicability, '')) in ('global', 'all') then 'yes'")
  expect(body).toContain("else 'unconfirmed'")
  expect(body).toContain("left join ref.aer_qualifications a on a.code = r.qualification_code")
  expect(body).toContain("coalesce(q.ref_name, q.qualification_label, q.qualification_code)")
  expect(body).toContain("r.status in ('active', 'proposed')")
  expect(body).toContain("when 'no' then 'The provider lists this qualification only for ' || array_to_string(q.countries, ', ') || '.'")
  // s930: the country list is the live rows, never a list in code; no cut by limit
  expect(body).toContain("from catalogue.provider_entry_matrix m where m.status = 'active' and m.country_code ~ '^[A-Z]{2}$'")
  expect(body).not.toMatch(/\blimit\b/i)
})

test('display rules: minimum as words, subjects on one line, applying rows first', () => {
  expect(minimumText({ min_grade: '24 points' })).toBe('24 points')
  expect(minimumText({ min_value: 65, scale: 'percentage' })).toBe('65 (percentage)')
  expect(minimumText({ no_printed_minimum: true })).toBe('No minimum published')
  expect(minimumText({})).toBe('Case by case')
  expect(subjectsText([{ subject: 'English', min_grade: '4' }, { subject: 'Maths' }])).toBe('English 4, Maths')
  const g = groupRows(read('IN').rows)
  expect([g.yes.length, g.unconfirmed.length, g.no.length]).toEqual([1, 1, 1])
})

test('the three screens show the block when a student country is chosen', () => {
  const blade = src('CorrelatedBlade.jsx')
  expect(blade).toContain("{cc&&<GlobalQualifications providerId={providerId} courseId={courseId} country={cc}/>}")
  expect(blade).toContain("rpc('admin_aer_global_qualifications_v1',{p_provider:providerId,p_country:null,p_course:courseId||null})")
  const matrix = src('AerWorkspace.jsx')
  expect(matrix).toContain('{f.country&&(f.provider_id?<GlobalQualifications providerId={f.provider_id} country={f.country}/>')
  const l4 = src('Layer4Focus.jsx')
  expect(l4).toContain("{kind==='aer_review'&&sourceCountry&&(curItem.provider_id||providerId)&&<GlobalQualifications providerId={curItem.provider_id||providerId} country={sourceCountry}/>}")
})

test('India: applying rows first, not-yet-confirmed in amber, other-country rows greyed with the reason; only http links drawn', async ({ page }) => {
  const calls = await mock(page, body => ({ json: read(body.p_country) }))
  await page.goto(`${base}/?provider=${provider}&country=IN`)
  const block = page.locator('[data-global-quals="IN"]')
  await expect(block.getByRole('heading')).toContainText('Global qualifications for a student from India')
  const rows = block.locator('li')
  await expect(rows).toHaveCount(3)
  await expect(rows.nth(0)).toHaveAttribute('data-gq-applies', 'yes')
  await expect(rows.nth(0)).toContainText('International Baccalaureate Diploma')
  await expect(rows.nth(0)).toContainText('24 points')
  await expect(rows.nth(0)).toContainText('Subjects: English 4')
  await expect(rows.nth(0).getByRole('link', { name: 'Source' })).toHaveAttribute('rel', 'noopener noreferrer')
  await expect(rows.nth(1)).toHaveAttribute('data-gq-applies', 'unconfirmed')
  await expect(rows.nth(1)).toContainText('No minimum published')
  await expect(rows.nth(1)).toContainText('Not yet confirmed for this country')
  await expect(rows.nth(1)).toContainText('Waiting in Layer 4')
  await expect(rows.nth(2)).toHaveAttribute('data-gq-applies', 'no')
  await expect(rows.nth(2)).toHaveClass(/gq-off/)
  await expect(rows.nth(2)).toContainText('The provider lists this qualification only for US, CA.')
  await expect(rows.nth(2).getByRole('link')).toHaveCount(0)
  expect(calls.at(-1)).toEqual({ name: 'admin_aer_global_qualifications_v1', body: { p_provider: provider, p_country: 'IN', p_course: null } })
})

test('a provider with no global rows says so; a failed read says so', async ({ page }) => {
  await mock(page, body => ({ json: { ...read(body.p_country), rows: [], counts: {} } }))
  await page.goto(`${base}/?provider=${provider}&country=NP`)
  await expect(page.getByText('No global qualifications published.')).toBeVisible()
  await page.unroute('https://example.supabase.co/**')
  await mock(page, () => ({ status: 500, json: { code: 'XX000', message: 'boom' } }))
  await page.goto(`${base}/?provider=${provider}&country=IN`)
  await expect(page.getByText('Could not read the global qualifications.')).toBeVisible()
})

test('@responsive the block fits a phone screen', async ({ page }) => {
  expect(page.viewportSize()?.width ?? 0).toBeLessThan(500)
  await mock(page, body => ({ json: read(body.p_country) }))
  await page.goto(`${base}/?provider=${provider}&country=IN`)
  await expect(page.locator('[data-global-quals="IN"] li')).toHaveCount(3)
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)).toBe(true)
})
