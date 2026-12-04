// Guards: CF-247 s1592 (overnight brief WP2 and WP3; Platform Admin D26, D21, D27): page-meta-v1 reads a stored page's title, h1, codes and same-host
// links with offsets and says when no code is printed; description-v1 returns the page's own overview passage word for word with offsets and an
// explicit status (the SS-Pilot-Descriptions package's 13 cases). Both are read-only container routes: no fetch, no writes, no AI.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const pm = await import(pathToFileURL('supabase/functions/coverage-sweep/page-meta.ts').href)
const dv = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand-description.ts').href)
const { readDescription, prepareWithHeadings, boilerplate, titleSimilarity } = dv

test('page-meta-v1: title, h1, codes and same-host links with offsets; no code is explicit', () => {
  const raw = '<html><head><title>Bachelor of Commerce | Example U</title><script>var x="123456Z"</script></head><body><h1>Bachelor of Commerce</h1>' +
    '<p>CRICOS code: 012345A</p><a href="/programs/bcom-honours">Honours</a><a href="https://other.example.org/x">Elsewhere</a><a href="https://www.example.edu/fees#top">Fees</a></body></html>'
  const r = pm.readPageMeta(raw, 'https://www.example.edu/programs/bcom')
  expect(r.title.text).toBe('Bachelor of Commerce | Example U')
  expect(raw.slice(r.h1[0].offset, r.h1[0].offset + 4)).toBe('<h1>')
  expect(r.codes.map((c) => c.code)).toEqual(['012345A'])
  expect(raw.slice(r.codes[0].offset, r.codes[0].offset + 7)).toBe('012345A')
  expect(r.links.map((l) => l.href)).toEqual(['https://www.example.edu/programs/bcom-honours', 'https://www.example.edu/fees'])
  expect(pm.readPageMeta('<html><title>Admissions</title><body>Apply</body></html>', 'https://www.example.edu/').codes_status).toBe('no_code')
  const ca = pm.readPageMeta('<p>Program code: BCOM-HON</p>', 'https://carleton.example.ca/x', { patterns: { codes: [{ kind: 'program', re: 'Program code:\\s*([A-Z]{2,6}(?:-[A-Z]{2,4})?)' }] } })
  expect(ca.codes[0]).toMatchObject({ code: 'BCOM-HON', kind: 'program' })
  expect(pm.readPageMeta('<p>x</p>', 'https://a.example/', { patterns: { codes: [{ kind: 'x', re: '(unclosed' }] } }).codes_status).toBe('bad_pattern')
})

// s1603 (h): the open "Why …?" heading is no longer a default; Adelaide's mapping names it
const ADEL_MAP = { start: ['^why .{3,120}\\?$'] }
const ADEL = `<html><head><title>Bachelor of Teaching (Early Childhood Education) | Example University</title>
<meta name="description" content="Study early childhood teaching at Example University."></head><body>
<nav><a>Home</a><a>Study</a></nav><main>
<h1>Bachelor of Teaching (Early Childhood Education)</h1>
<h2>Entry requirements</h2><p>Selection rank 70.</p>
<h2>Why Bachelor of Teaching (Early Childhood Education)?</h2>
<p>This degree prepares you to teach children from birth to eight years in early learning settings and schools.</p>
<p>You will complete supervised placements in centres and classrooms across your studies.</p>
<p>Annual tuition fees for international students are $36,500.</p>
<p>Apply now</p>
<p>Graduates can seek accreditation as early childhood teachers with the relevant authority.</p>
<h2>Key features</h2><p>Small classes.</p></main><footer>CRICOS Provider 00123M</footer></body></html>`

test('page-meta-v1 (s1597): numbers inside an SVG drawing, a tag attribute or a decimal are never codes', () => {
  const raw = '<html><body><svg viewBox="0 0 2 2"><path d="M0.292787 0.305288Z" fill="black"></path></svg><a data-x="123456A" href="/a">x</a><p>Total 1.305288Z and CRICOS 098765B</p></body></html>'
  const r = pm.readPageMeta(raw, 'https://www.example.edu/x')
  expect(r.codes.map((c) => c.code)).toEqual(['098765B'])
  expect(raw.slice(r.codes[0].offset, r.codes[0].offset + 7)).toBe('098765B')
  expect(pm.readPageMeta('<svg><path d="M0.305288Z"/></svg><p>Admissions</p>', 'https://a.example/').codes_status).toBe('no_code')
})

test('description-v1: reads the overview section, drops the fee sentence and the call to action, stops at the next heading', async () => {
  const r = await readDescription(ADEL, { start: ['^Why .+\\?$'] }, { title: 'Bachelor of Teaching (Early Childhood Education)' })
  expect(r.status).toBe('read')
  expect(r.heading).toBe('Why Bachelor of Teaching (Early Childhood Education)?')
  expect(r.next_heading).toBe('Key features')
  expect(r.sentences.length).toBe(3)
  expect(/\$|fee/i.test(r.passage)).toBe(false)
  expect(r.dropped.some((d) => d.why === 'refused_topic')).toBe(true)
  expect(r.dropped.some((d) => d.why === 'call_to_action')).toBe(true)
  expect(r.passage_sha256).toMatch(/^[0-9a-f]{64}$/)
})

test('description-v1: sentence offsets point at the exact words in the prepared text', async () => {
  const r = await readDescription(ADEL, ADEL_MAP, { title: 'Bachelor of Teaching (Early Childhood Education)' })
  const { text } = prepareWithHeadings(ADEL)
  for (const s of r.sentences) expect(text.slice(s.start, s.end)).toBe(s.text)
})

test("description-v1: a 'Course not found' page is never read, even with a meta description", async () => {
  const p = `<html><head><title>Course not found | UTS</title><meta name="description" content="Find a course at UTS and start your journey today with us."></head><body><h1>Course not found</h1><p>The course you are looking for may have been discontinued.</p></body></html>`
  expect((await readDescription(p, {}, { title: 'Bachelor of Science' })).status).toBe('not_course_page')
})

test("description-v1: falls back to the page's own meta description when no overview heading exists", async () => {
  const p = `<html><head><title>Master of Data Science</title><meta name="description" content="The Master of Data Science develops skills in statistics, machine learning and data engineering for complex problems."></head><body><h1>Master of Data Science</h1><h2>Structure</h2><p>Units.</p></body></html>`
  const r = await readDescription(p, {}, { title: 'Master of Data Science' })
  expect(r.status).toBe('read_meta')
  expect(r.source).toBe('meta')
})

test('description-v1: a page for another course is refused unless its own code is printed', async () => {
  const p = ADEL.replace(/Bachelor of Teaching \(Early Childhood Education\)/g, 'Master of Engineering (Civil)')
  expect((await readDescription(p, ADEL_MAP, { title: 'Bachelor of Nursing' })).status).toBe('identity_fail')
  const withCode = p.replace('Small classes.', 'CRICOS code 012345A')
  expect((await readDescription(withCode, ADEL_MAP, { title: 'Bachelor of Nursing', codes: ['012345A'] })).status).toBe('read')
})

test('description-v1: a first sentence longer than the maximum is held as too_long, never cut', async () => {
  const long = 'This course ' + 'covers many areas of practice '.repeat(60) + 'in depth.'
  const p = `<html><head><title>Bachelor of Arts</title></head><body><h1>Bachelor of Arts</h1><h2>Overview</h2><p>${long}</p><h2>Careers</h2></body></html>`
  expect((await readDescription(p, { max_chars: 400 }, { title: 'Bachelor of Arts' })).status).toBe('too_long')
})

test('description-v1: markdown captures work too', async () => {
  const md = `# Graduate Certificate in Cyber Security\n\n## Overview\n\nThis graduate certificate introduces network defence, secure software and incident response.\n\nYou will study in small online cohorts with industry practitioners.\n\n## Entry requirements\n\nA bachelor degree.`
  const r = await readDescription(md, {}, { title: 'Graduate Certificate in Cyber Security' })
  expect(r.status).toBe('read'); expect(r.sentences.length).toBe(2); expect(r.next_heading).toBe('Entry requirements')
})

test('description-v1: too short sections are reported, not admitted', async () => {
  const p = `<html><head><title>Diploma of Arts</title></head><body><h1>Diploma of Arts</h1><h2>Overview</h2><p>A one-year diploma.</p><h2>Units</h2></body></html>`
  const r = await readDescription(p, { fallback: 'none' }, { title: 'Diploma of Arts' })
  expect(['too_short', 'no_section']).toContain(r.status)
})

test('description-v1: a broken mapping pattern is reported as bad_pattern, never a crash', async () => {
  expect((await readDescription(ADEL, { start: ['(unclosed'] }, {})).status).toBe('bad_pattern')
})

test("description-v1: provider About page: identity by the provider's name", async () => {
  const p = `<html><head><title>About us</title></head><body><h1>About us</h1><h2>Overview</h2><p>Example University is a public university founded in 1965 with campuses in two cities.</p><p>It teaches across health, business, engineering and the arts.</p></body></html>`
  expect((await readDescription(p, { kind: 'provider' }, { provider_names: ['Example University'] })).status).toBe('read')
  expect((await readDescription(p, { kind: 'provider' }, { provider_names: ['Other Institute'] })).status).toBe('identity_fail')
})

test('description-v1: boilerplate is the same passage on more than two courses of one university; title similarity ignores filler words', () => {
  const s = boilerplate([{ provider_id: 'u', passage_sha256: 'a' }, { provider_id: 'u', passage_sha256: 'a' }, { provider_id: 'u', passage_sha256: 'a' }, { provider_id: 'u', passage_sha256: 'b' }])
  expect([...s]).toEqual(['a'])
  expect(titleSimilarity('Bachelor of Nursing', 'Bachelor of Nursing | Example University')).toBe(0.8)  // s1603 (g): symmetric
})

test('description-v1: lead fallback for an About page with no section headings (Avondale-like)', async () => {
  const p = `<html><head><title>Your uni</title></head><body><h1>Your uni</h1><p>Example College is an independent higher education institution founded in 1897 in New South Wales.</p><p>It offers degrees in education, nursing, business and theology on two campuses.</p><p>Explore our history</p></body></html>`
  const r = await readDescription(p, { kind: 'provider', fallback: 'lead' }, { provider_names: ['Example College'] })
  expect(r.status).toBe('read'); expect(r.sentences.length).toBe(2)
  expect((await readDescription(p, { kind: 'provider' }, { provider_names: ['Example College'] })).status).toBe('no_section')
})

test('both routes reach the container through the gateway and the submit; nothing fetched or written by the readers', () => {
  const SV = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
  const GW = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
  const DF = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')
  expect(SV).toContain('url.pathname === "/page-meta-v1"')
  expect(SV).toContain('url.pathname === "/description-v1"')
  expect(GW).toContain('m.route === "page_meta_v1"')
  expect(GW).toContain('m.route === "description_v1"')
  expect(DF).toContain('supabase/functions/coverage-sweep/page-meta.ts supabase/functions/coverage-sweep/ondemand-description.ts ./reader/')
  for (const f of ['supabase/functions/coverage-sweep/page-meta.ts', 'supabase/functions/coverage-sweep/ondemand-description.ts']) expect(fs.readFileSync(f, 'utf8')).not.toMatch(/fetch\(/)
  const M = fs.readFileSync('supabase/migrations/20261213058000_cf247_s1592_page_meta_description_routes.sql', 'utf8')
  expect(M).toContain("'entry_tables_v1', 'page_meta_v1', 'description_v1')")
  expect(M).toContain("'ctx_by_evidence'")
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(GW).toContain('m.settings?.test_fault?.drop_first_acks')
  expect(GW).toMatch(/d\.tries === 0 && d\.idx < Math\.min\(5,/)
  expect(M).toContain("like 's1-fault%'")
})
