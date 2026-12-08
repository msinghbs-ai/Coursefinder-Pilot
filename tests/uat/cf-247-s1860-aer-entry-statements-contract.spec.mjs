// Guards: CF-247 s1860 (S1-Build S1BUILD-20261208-045 for COORD-20261208-472 item 3; S1ADMINUI-20261208-026; s1799; s1847; s1803): the signed read public.admin_aer_global_qualifications_v1 also returns, for an open course and a student's country, security.course_entry_statement_v1 (the answer the English measure and the Portal read) and the university's own statements for that country (pathway not offered, with its study levels and whether they cover the course; no minimum published), active and proposed only; the Global qualifications block on the Course detail blade, Provider entry matrix and Layer 4 entry review shows the course's answer first with its quote and source, then the other statements, greyed with the reason when held or not covering the course; read only, any StudySearch role, anon refused, nothing dropped, no consumer API change.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { test, expect } from '@playwright/test'
import { createServer } from 'vite'
import { levelsText, splitStatements, statementNote } from '../../src/lib/global-qualifications.js'

const M = fs.readFileSync('supabase/migrations/20261213293600_cf247_s1860_aer_entry_statements_read.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const src = f => fs.readFileSync(`src/${f}`, 'utf8')
const root = fileURLToPath(new URL('../fixtures/global-quals/', import.meta.url))
const repo = fileURLToPath(new URL('../../', import.meta.url))
const provider = '00000000-0000-0000-0000-0000000000b1'
const course = '00000000-0000-0000-0000-0000000000c1'

const scopeIN = { id: 's1', kind: 'pathway_not_offered', status: 'active', country_code: 'IN', label: 'Not offered to students from India',
  levels: ['diploma', 'advanced_diploma'], level_labels: ['Diploma', 'Advanced Diploma'], covers_course: true,
  quote: 'COUNTRY: India | Higher Education Diploma Entry: Diploma pathway is not available.',
  source_url: 'https://www.example.edu/country-guide.pdf', held: [] }
const noMin = { id: 'e1', kind: 'no_minimum_published', status: 'proposed', country_code: null, label: 'No minimum published by the university',
  levels: [], level_labels: [], covers_course: null, quote: 'There is no minimum ATAR.', source_url: 'javascript:alert(1)', held: ['own_page'] }

const read = (over = {}) => ({
  provider_id: provider, provider_name: 'Example University', country: 'IN', country_name: 'India', course_id: course,
  course_rows_elsewhere: null, counts: {}, rows: [], countries: [{ code: 'IN', name: 'India' }],
  course_statement: { kind: 'pathway_not_offered', label: 'Not offered to students from India', quote: scopeIN.quote,
    source_url: scopeIN.source_url, evidence_id: 'ev1', statement_id: 's1', country_code: 'IN' },
  statements: [scopeIN, noMin],
  ...over,
})

let server
let base

test.beforeAll(async () => {
  server = await createServer({
    root, logLevel: 'silent', configFile: false,
    cacheDir: fs.mkdtempSync(path.join(os.tmpdir(), 'vite-s1860-')),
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
    calls.push({ name: url.pathname.split('/').at(-1), body: route.request().postDataJSON() })
    return route.fulfill({ json: typeof answer === 'function' ? answer() : answer })
  })
  return calls
}

test('the read: same signature and sign-in rule, replaces s1799 by its md5, read only, nothing dropped (G3 untouched)', () => {
  expect(M).toMatch(/^-- Replaces: public\.admin_aer_global_qualifications_v1\(uuid, text, uuid\) \(s1799, prosrc md5 b546495290d2a954f417e0aacf7d69ad\)/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).toContain('create or replace function public.admin_aer_global_qualifications_v1(p_provider uuid, p_country text default null, p_course uuid default null)')
  expect(body).toContain('stable security definer')
  expect(body).toContain("set search_path to ''")
  expect(body).toContain('if auth.uid() is null or v_rank < 1 then')
  expect(body).toContain('revoke all on function public.admin_aer_global_qualifications_v1(uuid, text, uuid) from public, anon;')
  expect(body).toContain('grant execute on function public.admin_aer_global_qualifications_v1(uuid, text, uuid) to authenticated;')
  expect(body).not.toMatch(/\b(update|delete from|truncate|drop|insert into)\b/i)
  expect(body).not.toMatch(/\blimit\b/i)
  expect(body).not.toMatch(/website_|zoho_|\bapi\./)
})

test('the read: the course answer is the s1847 function; statements come from the two statement tables, active and proposed only', () => {
  expect(body).toContain("'course_statement', case when p_course is not null and v_cc is not null then security.course_entry_statement_v1(p_course, v_cc) end")
  expect(body).toContain('from catalogue.provider_entry_scope_statements s')
  expect(body).toContain("where v_cc is not null and s.provider_id = p_provider and s.country_code = v_cc and s.status in ('active', 'proposed')")
  expect(body).toContain("'covers_course', case when p_course is null then null else coalesce(v_level = any (s.level_codes), false) end")
  expect(body).toContain('from catalogue.provider_entry_statements e')
  expect(body).toContain("where e.provider_id = p_provider and e.status in ('active', 'proposed')")
  expect(body).toContain("'label', 'Not offered to students from ' || coalesce(co.name, s.country_code)")
  // the s1799 parts are kept
  expect(body).toContain("when lower(coalesce(r.applicability, '')) in ('global', 'all') then 'yes'")
  expect(body).toContain("from catalogue.provider_entry_matrix m where m.status = 'active' and m.country_code ~ '^[A-Z]{2}$'")
})

test('display rules: levels as words, the course answer not repeated, held and not-covering statements explained', () => {
  expect(levelsText(scopeIN)).toBe('Diploma, Advanced Diploma')
  expect(levelsText({ levels: ['diploma'] })).toBe('diploma')
  const s = splitStatements(read())
  expect(s.course.statement_id).toBe('s1')
  expect(s.list.map(x => x.id)).toEqual(['e1'])
  expect(splitStatements({ statements: [scopeIN] }).list).toHaveLength(1)
  expect(statementNote(noMin)).toBe('Held, not yet active: own page')
  expect(statementNote({ ...scopeIN, covers_course: false })).toBe("Does not cover this course's study level")
  expect(statementNote(scopeIN)).toBe('')
})

test('the block still renders on the three screens (s1799 wiring kept)', () => {
  expect(src('CorrelatedBlade.jsx')).toContain('{cc&&<GlobalQualifications providerId={providerId} courseId={courseId} country={cc}/>}')
  expect(src('AerWorkspace.jsx')).toContain('<GlobalQualifications providerId={f.provider_id} country={f.country}/>')
  expect(src('Layer4Focus.jsx')).toContain('<GlobalQualifications providerId={curItem.provider_id||providerId} country={sourceCountry}/>')
})

test('a course the university does not offer to India: the answer first with quote and source; held statement greyed; no "none published" line', async ({ page }) => {
  const calls = await mock(page, read())
  await page.goto(`${base}/?provider=${provider}&country=IN&course=${course}`)
  const block = page.locator('[data-global-quals="IN"]')
  const answer = block.locator('[data-gq-course-statement="pathway_not_offered"]')
  await expect(answer).toContainText('Not offered to students from India')
  await expect(answer).toContainText('Diploma pathway is not available.')
  await expect(answer.getByRole('link', { name: 'Source' })).toHaveAttribute('href', 'https://www.example.edu/country-guide.pdf')
  const others = block.locator('[data-gq-statements] li')
  await expect(others).toHaveCount(1)
  await expect(others.first()).toHaveAttribute('data-gq-statement', 'no_minimum_published')
  await expect(others.first()).toHaveClass(/gq-off/)
  await expect(others.first()).toContainText('Held, not yet active: own page')
  await expect(others.first().getByRole('link')).toHaveCount(0)
  await expect(block.getByText('No global qualifications published.')).toHaveCount(0)
  expect(calls.at(-1)).toEqual({ name: 'admin_aer_global_qualifications_v1', body: { p_provider: provider, p_country: 'IN', p_course: course } })
})

test('a course the statement does not cover: no answer, the statement greyed with its levels; the none line stays', async ({ page }) => {
  await mock(page, read({ course_statement: null, statements: [{ ...scopeIN, covers_course: false }] }))
  await page.goto(`${base}/?provider=${provider}&country=IN&course=${course}`)
  const block = page.locator('[data-global-quals="IN"]')
  await expect(block.locator('[data-gq-course-statement]')).toHaveCount(0)
  const row = block.locator('[data-gq-statements] li').first()
  await expect(row).toContainText('Not offered to students from India · Diploma, Advanced Diploma')
  await expect(row).toContainText("Does not cover this course's study level")
  await expect(row).toHaveClass(/gq-off/)
  await expect(block.getByText('No global qualifications published.')).toBeVisible()
})

test('@responsive the statements fit a phone screen', async ({ page }) => {
  expect(page.viewportSize()?.width ?? 0).toBeLessThan(500)
  await mock(page, read())
  await page.goto(`${base}/?provider=${provider}&country=IN&course=${course}`)
  await expect(page.locator('[data-gq-course-statement]')).toBeVisible()
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)).toBe(true)
})
