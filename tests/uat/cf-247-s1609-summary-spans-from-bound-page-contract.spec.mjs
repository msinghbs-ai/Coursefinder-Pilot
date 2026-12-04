// Guards: CF-247 s1609 (Platform Admin 4 Dec 2026 18:16 (1)): description_summary_v1 cuts its spans from the course's whole bound stored page exactly as the legacy writer did (courseTextPage with enrich.page_chars, cdescSpans with enrich.course_description_min_quote_chars); prompt, model, gateway and checks unchanged; no new prompt
// CF-247 s1609. cloudflare/reader-burst/src/summary.ts, cloudflare/reader-burst/src/index.ts, supabase/migrations/20261213072000_cf247_s1609_summary_spans_from_bound_page.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const sm = await import(pathToFileURL('cloudflare/reader-burst/src/summary.ts').href)
const ct = await import(pathToFileURL('supabase/functions/coverage-sweep/course-text.ts').href)
const RB = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const M = fs.readFileSync('supabase/migrations/20261213072000_cf247_s1609_summary_spans_from_bound_page.sql', 'utf8')

const html = `<html><head><title>Bachelor of Nursing</title></head><body><nav>Home Study Research</nav><main>
<h1>Bachelor of Nursing</h1>
<p>The Bachelor of Nursing prepares you to work as a registered nurse in hospitals and community settings.</p>
<p>You will study anatomy, pharmacology and mental health nursing across three years.</p>
<p>Clinical placements run in every year of the degree, in metropolitan and rural health services.</p>
<p>Graduates are eligible to apply for registration with the Nursing and Midwifery Board of Australia.</p>
${'<p>Further detail about the course structure, units and study plans is listed in the handbook for each year of entry.</p>'.repeat(12)}
</main><footer>Copyright footer text</footer></body></html>`
const item = { course_id: 'c-1', title: 'Bachelor of Nursing', provider: 'Example University', code: '012345A',
  passage: 'The Bachelor of Nursing prepares you to work as a registered nurse in hospitals and community settings.' }
const reply = (answer) => async () => new Response(JSON.stringify({ model: 'qwen/qwen3-30b-a3b-instruct-2507', choices: [{ message: { content: JSON.stringify(answer) } }], usage: { prompt_tokens: 1800, completion_tokens: 150 }, cost: 0.0004 }), { status: 200 })

test('the spans are the legacy writer\'s: courseTextPage of the whole stored page, then cdescSpans with the shortest-quote setting', async () => {
  const text = sm.courseTextPage(html, 24000)
  expect(sm.courseTextPage).toBe(ct.courseTextPage)
  let sent = null
  const call = async (body) => { sent = body; return reply({ course_id: 'c-1', status: 'candidate', prompt_version: 'cdesc-source-grounded-v4', unverified_claims: [],
    description: 'Nursing students study anatomy, pharmacology and mental health care and complete clinical placements in each year in city and rural services. Graduates can seek registration as nurses.',
    claims: [{ text: 'anatomy, pharmacology and mental health nursing', evidence_ids: ['s2'] }, { text: 'placements every year metropolitan rural', evidence_ids: ['s3'] }, { text: 'Graduates can seek registration as nurses', evidence_ids: ['s4'] }] })() }
  const r = await sm.summarise(item, sm.SUMMARY_MODEL, call, { text, minChars: 20 })
  const user = JSON.parse(sent.messages.find((x) => x.role === 'user').content)
  const sentSpans = user.CITED_OFFICIAL_SOURCE_SPANS.map((x) => x.exact_text)
  expect(sentSpans).toEqual(ct.cdescSpans(text, 20).map((x) => x.exact_text))
  expect(sentSpans.join(' ')).toContain('Clinical placements run in every year')
  expect(sentSpans.join(' ')).not.toContain('Copyright footer text')
  expect(sentSpans.length).toBeGreaterThan(ct.cdescSpans(item.passage, 20).length)
  expect(r.output.span_source).toBe('bound_page')
  expect(r.output.sentences.every((s) => s.on_page)).toBe(true)
  expect(sent.model).toBe('qwen/qwen3-30b-a3b-instruct-2507')
  expect(sent.messages[0].content).toContain('cdesc-source-grounded-v4')
})

test('an empty page is a failure with its reason; a job without page settings keeps the passage', async () => {
  expect((await sm.summarise(item, sm.SUMMARY_MODEL, reply({}), { text: '   ', minChars: 20 }))).toMatchObject({ ok: false, reason: 'EMPTY_PAGE' })
  let sent = null
  await sm.summarise(item, sm.SUMMARY_MODEL, async (b) => { sent = b; return reply({ course_id: 'c-1', status: 'insufficient_verified_course_facts', description: '', claims: [], unverified_claims: [], prompt_version: 'cdesc-source-grounded-v4' })() })
  expect(JSON.parse(sent.messages.find((x) => x.role === 'user').content).CITED_OFFICIAL_SOURCE_SPANS.map((x) => x.exact_text)).toEqual(ct.cdescSpans(item.passage).map((x) => x.exact_text))
})

test('the gateway reads the bound stored page through the item\'s signed address (gzip unzipped) with the job\'s page settings', () => {
  expect(RB).toContain('const sp = m.settings?.summary_page;')
  expect(RB).toContain('page = { text: courseTextPage(raw, Number(sp.page_chars)), minChars: Number(sp.min_quote_chars) };')
  expect(RB).toContain('buf[0] === 0x1f && buf[1] === 0x8b')
  expect(RB.indexOf('const sp = m.settings?.summary_page;')).toBeLessThan(RB.indexOf('const r = await summarise(s, SUMMARY_MODEL'))
})

test('the submit hands the existing settings (no number written in); the live definition is checked first; nothing dropped', () => {
  expect(M).toContain("<> '315014a1e963da8295d1b4f4d000bb72'")
  expect(M).toContain("security.pipeline_num_v1('enrich.page_chars', 24000)")
  expect(M).toContain("security.pipeline_num_v1('enrich.course_description_min_quote_chars', 20)")
  expect(M).not.toMatch(/^\s*(drop|delete|truncate|alter table)\b/im)
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
})
