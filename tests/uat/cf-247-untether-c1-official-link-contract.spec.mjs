// Guards: UNTETHER-01 C1 (COORD-S1 UI-10 order 3; UI-20 option A; RULE 0 §3 GOLD2; PC 06:16 binding; QA-1 11:14) the official course link identity
// operation: one stored copy read in the container with the shared page reader (op-page-text.ts re-exports coverage-sweep page-text.ts, copied into
// the image beside the operations), the GOLD2 basis in order (CRICOS, own course code, exact unique title; a partial title only as a Layer 4 item) and
// today's page checks (security.d74_link_page_refusal_v1, link-goldens.json recorded by the read-only SELECT of link-corpus.mjs goldenSql), read only
// with the link rule keys; no host, code, title or word of a university in the code.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { loadOps, SHARED_READERS } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { REFUSAL_CASES, goldenSql, ME, OTHER, html, FACTS, BASES_ALL } from '../../cloudflare/reader-burst/test/c1/link-corpus.mjs'

const GOLD = JSON.parse(fs.readFileSync('cloudflare/reader-burst/test/c1/link-goldens.json', 'utf8'))
const OPS = 'cloudflare/reader-burst/container/ops'
const KEY = 'test-only-signing-key'  // the gateway's secret in production; a fixed test value here
let O
test.beforeAll(async () => { O = await loadOps() })
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
function req(text, facts, keysOver = {}, type = 'text/html', id = 'x') {
  const rules = { field: 'all', keys: { 'all.official_link_bases': BASES_ALL, ...keysOver } }
  return { op: 'official_link_identity', op_version: 1, job_id: 'job-1', item_id: 'item-' + id, evidence: { evidence_id: 'ev-' + id, sha256: sha(text), content_type: type, text },
    rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: facts }
}
const answer = async (r) => O.contract.sign(await O.ops.runOp(r, { build: 'test-build-0004', maxBytes: 1 << 20, maxPages: 1 }), KEY)

test('the page checks were recorded from today\'s function on exactly these cases, by a read-only SELECT', () => {
  expect(Object.keys(GOLD).sort()).toEqual(REFUSAL_CASES.map((c) => c[0]).sort())
  const q = goldenSql()
  expect(q).toContain('security.d74_link_page_refusal_v1(null, r.j, c.url, c.title, c.txt, c.codes, c.yr)')
  expect(q).not.toMatch(/\b(insert|update|delete)\b|from (pipeline|catalogue)\./i)
})

for (const [id, R, url, title, text, codes, year] of REFUSAL_CASES) test(`page check equals today: ${id}`, () => {
  const got = O.link.pageRefusal({ ...R, international_views: [] }, url, title, text, codes, year)
  expect(got ?? 'NULL').toBe(GOLD[id])
})

test('internationalView: the setting\'s "host|path prefix|query" view of an address, as course_link_international_view_v1 builds it', () => {
  const v = ['www.example.edu|/courses/|audience=intl']
  expect(O.link.internationalView('https://www.example.edu/courses/x', v)).toBe('https://www.example.edu/courses/x?audience=intl')
  expect(O.link.internationalView('https://www.example.edu/courses/x?a=1#f', v)).toBe('https://www.example.edu/courses/x?a=1&audience=intl#f')
  expect(O.link.internationalView('https://www.example.edu/courses/x?audience=dom', v)).toBe('https://www.example.edu/courses/x?audience=dom')  // already chosen
  expect(O.link.internationalView('https://www.example.edu/other/x', v)).toBe('https://www.example.edu/other/x')
  // the query page check lets the international view through (the address is exactly its own international view)
  expect(O.link.pageRefusal({ hosts: ['example.edu'], domestic: [], not_found: [], refuse: [], pref: [], query: [], views: [], year: [], max_codes: 3, head_chars: 0, international_views: v },
    'https://www.example.edu/courses/x?audience=intl', 'T', '', 1, 2027)).toBeNull()
})

const basisOf = async (page, facts, keysOver, type) => (await answer(req(page, facts, keysOver, type))).result
test('GOLD2 order: the course\'s own CRICOS code printed and owned by it alone; a code another course owns, or one shared, stops every basis', async () => {
  const a = await answer(req(html({ body: 'CRICOS code: 012345A. Duration 3 years.' }), FACTS()))
  expect(a.ok).toBe(true)
  expect(a.unbacked_values).toEqual([])
  expect(a.result).toMatchObject({ basis: 'cricos_code', refusal: null, reason: null, quote: '012345A', layer4: false, link_url: FACTS().source_url })
  expect(a.spans).toEqual([expect.objectContaining({ id: 'code0', kind: 'char', text: '012345A' })])
  for (const other of ['054321B', '099999C']) {
    const r = await basisOf(html({ body: `CRICOS code: 012345A. Also see ${other}.` }), FACTS())
    expect(r, other).toMatchObject({ basis: null, reason: 'IDENTITY_UNPROVED' })
  }
  // a printed code the university does not hold at all is no stranger
  expect((await basisOf(html({ body: 'CRICOS code: 012345A and 077777Z.' }), FACTS())).basis).toBe('cricos_code')
  // with cricos_code not enabled, the exact title proves it instead
  expect((await basisOf(html({ body: 'CRICOS code: 012345A.' }), FACTS(), { 'all.official_link_bases': ['exact_title'] })).basis).toBe('exact_title')
})

test('own course code: read from the address path with the university\'s pattern; one course only', async () => {
  const page = html({ title: 'Courses', h1: 'Our courses' })
  const f = (url) => FACTS({ source_url: url, course: { id: ME, codes: [], title: 'x' } })
  expect(await basisOf(page, f('https://example.edu/courses/abc123'))).toMatchObject({ basis: 'adapter_code', quote: '/courses/abc123' })
  expect((await basisOf(page, f('https://example.edu/courses/xyz999'))).basis).toBeNull()      // two courses carry it
  expect((await basisOf(page, f('https://example.edu/courses/qqq000'))).basis).toBeNull()      // nobody carries it
  expect((await basisOf(page, f('https://example.edu/courses/abc123'), { 'all.official_link_bases': ['cricos_code'] })).basis).toBeNull()
})

test('exact unique title: the page title before " | " or a level-1 heading; never a shared or short title; a partial title only for a course with no link, as Layer 4', async () => {
  const f = (over) => FACTS({ course: { id: ME, codes: [], title: 'Bachelor of Example Studies' }, ...over })
  expect(await basisOf(html(), f())).toMatchObject({ basis: 'exact_title', layer4: false })
  expect((await basisOf(html({ title: 'Welcome', h1: 'Bachelor of Example Studies' }), f())).basis).toBe('exact_title')
  expect((await basisOf(html(), f({ title_owners: { bachelorofexamplestudies: null } }))).basis).toBeNull()  // two courses share the title
  expect((await basisOf(html({ title: 'Arts', h1: 'Arts' }), f({ course: { id: ME, codes: [], title: 'Arts' }, title_owners: { arts: ME } }))).basis).toBeNull()  // under 8
  const longer = html({ title: 'Bachelor of Example Studies (Honours) | Example University', h1: 'Bachelor of Example Studies (Honours)' })
  expect(await basisOf(longer, f({ kind: 'no_link' }))).toMatchObject({ basis: 'partial_title', layer4: true, reason: null })
  expect((await basisOf(longer, f({ kind: 'read_page' }))).basis).toBeNull()
  // markdown copies read their # heading as the title (the same reader)
  expect((await basisOf('# Bachelor of Example Studies\n\nStudy with us.', f(), {}, 'text/markdown')).basis).toBe('exact_title')
})

test('the address the link carries: the page\'s own; a fixed address to rebind; a data copy only through the feed template on its own host', async () => {
  const dataCopy = '{"course":"Bachelor of Example Studies","code":"012345A"}'
  const f = (over) => FACTS({ kind: 'no_link', source_url: 'https://example.edu/api/courses/012345A.json', ...over })
  expect((await answer(req(dataCopy, f(), {}, 'text/plain'))).result).toMatchObject({ hold: 'LINK_DATA_COPY_NO_TEMPLATE' })
  const tpl = { 'all.feed_page_template': ['^https://example\\.edu/api/courses/([0-9A-Z]+)\\.json$', 'https://example.edu/courses/\\1'] }
  expect((await answer(req(dataCopy, f(), tpl, 'text/plain'))).result).toMatchObject({ link_url: 'https://example.edu/courses/012345A' })
  const away = { 'all.feed_page_template': ['^https://example\\.edu/api/', 'https://elsewhere.example.org/'] }
  expect((await answer(req(dataCopy, f(), away, 'text/plain'))).result).toMatchObject({ hold: 'LINK_DATA_COPY_NO_TEMPLATE' })
  const rebind = await answer(req(html({ body: 'CRICOS 012345A' }), FACTS({ kind: 'rebind', fixed_url: 'https://example.edu/courses/bachelor-of-example-studies?view=print' })))
  expect(rebind.result).toMatchObject({ link_url: 'https://example.edu/courses/bachelor-of-example-studies?view=print', refusal: 'LINK_QUERY_PAGE', reason: 'LINK_QUERY_PAGE' })
})

test('page checks from the link rule keys win over a proven basis; a reason names the first that fails', async () => {
  const page = html({ body: 'CRICOS code: 012345A.' })
  expect((await basisOf(page, FACTS({ source_url: 'https://elsewhere.example.org/x' }))).reason).toBe('LINK_NOT_OWN_HOST')
  expect((await basisOf(page, FACTS(), { 'all.course_page_preference': ['/study/{year}/'] })).reason).toBe('LINK_NOT_PAGE_OF_RECORD')
  expect((await basisOf(page, FACTS({ source_url: 'https://example.edu/study/2027/x' }), { 'all.course_page_preference': ['/study/{year}/'] })).reason).toBeNull()
  expect((await basisOf(html({ body: 'CRICOS 012345A, 011111A, 022222A, 033333A' }), FACTS())).reason).toBe('LINK_NOT_COURSE_PAGE')
})

test('refusals: missing facts, a PostgreSQL-only pattern, an unknown basis, a PDF', async () => {
  const page = html()
  const noHosts = FACTS(); delete noHosts.hosts
  expect(await answer(req(page, noHosts))).toMatchObject({ ok: false, refusal: 'REQUEST_IDENTITY_MISSING', detail: 'hosts' })
  expect(await answer(req(page, FACTS({ kind: 'guess' })))).toMatchObject({ ok: false, refusal: 'REQUEST_IDENTITY_MISSING', detail: 'kind' })
  expect(await answer(req(page, FACTS({ kind: 'rebind' })))).toMatchObject({ ok: false, refusal: 'REQUEST_IDENTITY_MISSING', detail: 'fixed_url' })
  for (const p of ['[[:alpha:]]+', '\\mcourse\\M', '***=x'])
    expect(await answer(req(page, FACTS(), { 'all.link_refuse_url_patterns': [p] }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'all.link_refuse_url_patterns' })
  expect(await answer(req(page, FACTS(), { 'all.official_link_bases': ['near_title'] }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'all.official_link_bases' })
  expect(await answer(req(page, FACTS(), {}, 'application/pdf'))).toMatchObject({ ok: false, refusal: 'CONTENT_TYPE_UNSUPPORTED' })
})

test('PC 06:16 binding: another job, item, course or address gives another answer, and verifyFor refuses it crossed', async () => {
  const r = req(html({ body: 'CRICOS 012345A' }), FACTS()), a = await answer(r)
  for (const mutate of [(x) => { x.job_id = 'job-2' }, (x) => { x.item_id = 'item-2' }, (x) => { x.input.course.id = OTHER }, (x) => { x.input.source_url += '/other' }]) {
    const r2 = structuredClone(r); mutate(r2)
    expect((await answer(r2)).request.fingerprint).not.toBe(a.request.fingerprint)
    expect(await O.contract.verifyFor(a, r2, KEY)).toMatchObject({ ok: false, reason: 'REQUEST_MISMATCH' })
  }
  expect((await O.contract.verifyFor(a, r, KEY)).ok).toBe(true)
})

test('UI-20 option A: one page reader, shared; the image carries it beside the operations and the specs build the same layout', () => {
  const shim = fs.readFileSync(`${OPS}/op-page-text.ts`, 'utf8')
  expect(shim).toContain('export { PAGE_TEXT_V1, readPageText, type PageText } from "./page-text.ts";')
  expect(fs.readFileSync(`${OPS}/op-official-link.ts`, 'utf8')).toContain('import { DEFAULT_CODES, readPageText } from "./op-page-text.ts";')
  const docker = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')
  for (const f of ['op-page-text.ts', 'op-official-link.ts']) expect(docker).toMatch(new RegExp(`container/ops/${f.replace('.', '\\.')} [^\\n]*\\./reader/\\n`))
  for (const f of SHARED_READERS) expect(docker).toMatch(new RegExp(`COPY [^\\n]*supabase/functions/coverage-sweep/${f.replace('.', '\\.')}[^\\n]* \\./reader/\\n`))
  // the operations folder holds no copy of the reader
  for (const f of SHARED_READERS) expect(fs.existsSync(`${OPS}/${f}`)).toBe(false)
  expect(fs.readFileSync(`${OPS}/op-index.ts`, 'utf8')).toContain('[link.OP]: { version: link.OP_VERSION, field: "all", keys: link.KEYS }')
})

test('C0: no host, code, title or word of a university in the operation; the GOLD2 basis names and the setting names are the only fixed words', () => {
  const src = fs.readFileSync(`${OPS}/op-official-link.ts`, 'utf8').replace(/\/\*[\s\S]*?\*\//g, '').split('\n').map((l) => l.replace(/(^|[^:"'\\])\/\/.*$/, '$1')).join('\n')
    .replace(/"all\.[a-z_]+"/g, '""').replace(/"(cricos_code|adapter_code|exact_title|partial_title)"/g, '""')
    // the structural names: reason codes, today's rule-set field names (d74_link_rules_v1) and the setting and function they mirror
    .replace(/"[A-Z_]+"/g, '""').replace(/\b(international_views|internationalView|domestic)\b/g, '')
  expect(src).not.toMatch(/https?:\/\//)
  expect(src).not.toMatch(/\b(edu|ac\.nz|ac\.uk|com\.au)\b/)
  expect(src).not.toMatch(/international|domestic|cricos|tuition|semester|bachelor|master/i)
  expect(src).not.toMatch(/\[0-9\]\{6\}|\\d\{6\}/)
})

// Guards: UI-6 B C1 proof of the actual operation (QA-1 11:14 evidence gate, applied to the link operation)
test('pinned runner: dispatched answers decide; a refusal, a different basis or a reading reason that differs fails; a dispatcher reason needs no reading reason', async () => {
  const { runLedger, caseSet, pinManifest } = await import('../../cloudflare/reader-burst/test/c1/pinned-link-compare.mjs')
  const page = html({ body: 'CRICOS code: 012345A.' })
  const keys = { 'all.official_link_bases': BASES_ALL }
  const base = { evidence_id: 'ev-1', evidence_sha256: sha(page), text: page, content_type: 'text/html', facts: FACTS(), keys }
  const cases = [{ ...base, today: { url: FACTS().source_url, basis: 'cricos_code', reason: 'ROW_VERIFIED' } },
    { ...base, evidence_id: 'ev-2', facts: FACTS({ source_url: 'https://elsewhere.example.org/x' }), today: { url: 'https://elsewhere.example.org/x', basis: 'cricos_code', reason: 'LINK_NOT_OWN_HOST' } },
    { ...base, evidence_id: 'ev-3', today: { url: FACTS().source_url, basis: 'cricos_code', reason: 'MANUAL_LOCK' } }]
  expect(caseSet(cases).ok).toBe(true)
  const pin = await pinManifest(cases)
  const pinned = async (x) => runLedger(x, { O, pinned: await pinManifest(x) })
  const good = await runLedger(cases, { O, pinned: pin })
  expect(good.rows.map((r) => [r.equal, r.backed])).toEqual([[true, true], [true, true], [true, true]])
  expect(good.status).toBe(0)
  expect((await pinned([{ ...cases[0], today: { ...cases[0].today, basis: 'exact_title' } }])).status).toBe(1)
  expect((await pinned([{ ...cases[1], today: { ...cases[1].today, reason: 'LINK_QUERY_PAGE' } }])).status).toBe(1)
  const refused = await pinned([{ ...cases[0], keys: { 'all.official_link_bases': ['near_title'] } }])
  expect(refused.rows[0]).toMatchObject({ equal: false, dispatched: false, answer: { refusal: 'RULE_VALUE_INVALID' } })
  expect((await runLedger([...cases, cases[0]], { O, pinned: pin })).status).toBe(2)
  expect((await runLedger(cases, { O, pinned: '0'.repeat(64) })).status).toBe(2)
})

// Guards: UI-20 §1 and GOLD2 (S3-Build QA 21 Dec 2026 03:27, adopted): the printed code proves the course only by a positive unique owner match; an
// owner map that does not name the course's own code holds the identity before any weaker basis (own code or title) is tried
test('QA 03:27: no owner, shared, foreign and unique owners of the printed code; only the unique owner proves it, and missing ownership holds', async () => {
  const page = html({ title: 'Another Example Title | Example University', h1: 'Another Example Title', body: 'CRICOS code: 012345A.' })
  const owners = (o) => FACTS({ code_owners: o })
  // QA's replay: the course's own code printed under another title, with an empty map and with the code removed from the map
  for (const o of [{}, { '054321B': OTHER }]) {
    const r = await basisOf(page, owners(o))
    expect(r, JSON.stringify(o)).toMatchObject({ hold: 'OWNERSHIP_FACTS_INCOMPLETE', detail: '012345A' })
    expect(r.basis).toBeUndefined()
  }
  // the hold comes before the weaker bases: the exact title would otherwise prove it
  expect((await basisOf(html({ body: 'CRICOS code: 012345A.' }), owners({}))).hold).toBe('OWNERSHIP_FACTS_INCOMPLETE')
  expect((await basisOf(html({ body: 'No code printed.' }), owners({}), { 'all.official_link_bases': ['exact_title'] })).hold).toBe('OWNERSHIP_FACTS_INCOMPLETE')
  // shared and foreign owners: no positive identity
  for (const o of [{ '012345A': null }, { '012345A': OTHER }]) expect((await basisOf(page, owners(o))), JSON.stringify(o)).toMatchObject({ hold: null, basis: null, reason: 'IDENTITY_UNPROVED' })
  // only the unique owner proves this code
  const a = await answer(req(page, owners({ '012345A': ME })))
  expect(a.result).toMatchObject({ hold: null, basis: 'cricos_code', quote: '012345A' })
  expect(a.spans).toEqual([expect.objectContaining({ id: 'code0', text: '012345A' })])
})

// Guards: GOLD2 (S3-Build QA 21 Dec 2026 06:27, adopted): a printed code whose owner the facts do not give holds the identity before any weaker basis;
// a known foreign code refuses; the course's own owned code wins; only a page printing no code may use a weaker authorised basis
test('QA 06:27: unknown, foreign, owned and no printed code, crossed with the exact-title and own-address fallbacks', async () => {
  const titleOnly = { 'all.official_link_bases': ['cricos_code', 'exact_title'] }
  const addressOnly = { 'all.official_link_bases': ['cricos_code', 'adapter_code'] }
  const atAddress = FACTS({ source_url: 'https://example.edu/courses/ABC123' })
  const want = {
    unknown: { hold: 'OWNERSHIP_FACTS_INCOMPLETE', detail: '098765D' },
    foreign: { hold: null, basis: null, reason: 'IDENTITY_UNPROVED' },
    owned: { hold: null, basis: 'cricos_code', reason: null },
  }
  for (const [what, body] of [['unknown', 'CRICOS 098765D'], ['foreign', 'CRICOS 054321B'], ['owned', 'CRICOS 012345A'], ['none', 'No code printed.']]) {
    const byTitle = await basisOf(html({ body }), FACTS(), titleOnly)
    const byAddress = await basisOf(html({ body }), atAddress, addressOnly)
    if (what === 'none') {
      expect(byTitle, what).toMatchObject({ hold: null, basis: 'exact_title', reason: null })
      expect(byAddress, what).toMatchObject({ hold: null, basis: 'adapter_code', reason: null })
    } else {
      expect(byTitle, `title ${what}`).toMatchObject(want[what])
      expect(byAddress, `address ${what}`).toMatchObject(want[what])
    }
  }
  // the owned code wins beside an unknown one (the code basis never needs the weaker fallback)
  expect(await basisOf(html({ body: 'CRICOS 012345A and 098765D' }), FACTS())).toMatchObject({ hold: null, basis: 'cricos_code' })
  // an unknown code beside a known foreign one: refused, as any page printing another course's code
  expect(await basisOf(html({ body: 'CRICOS 054321B and 098765D' }), FACTS(), titleOnly)).toMatchObject({ basis: null, reason: 'IDENTITY_UNPROVED' })
})

// Guards: COORD-S1 UI-25 §1 option A (Untether-Core C1; RULE 0 §3 GOLD2): a PDF copy is read only on the CRICOS-code and own-code bases; the code comes
// from the PDF's printed text layer and its span is the box of the item that prints it; exact_title and partial_title are unavailable (metadata Title is
// never read); the no-title page check does not apply and every other page check does; a longer document is TRUNCATED, a page with no text layer holds
test('UI-25 option A: a PDF copy proves its own printed code; another course\'s code, a title alone or metadata never proves it; HTML is unchanged', async () => {
  const it = (x, y, s, w = s.length * 5) => ({ x, y, w, h: 10, s })
  const pdfPage = (items, p = 1) => ({ p, width: 600, height: 842, items, rules: [] })
  const ctxFor = (pages, maxPages = 5, numPages = pages.length) => ({ build: 'test-build-0004', maxBytes: 1 << 26, maxPages, pdfPositioned: async (_b, n) => ({ numPages, pages: pages.slice(0, n) }) })
  const pdfReq = (pages, facts = FACTS(), keys = {}) => { const r = req(JSON.stringify(pages), facts, keys, 'application/pdf', 'pdf'); return r }
  const run = async (pages, facts, keys, ctx = ctxFor(pages)) => O.contract.sign(await O.ops.runOp(pdfReq(pages, facts, keys), ctx), KEY)
  const T = FACTS().course.title
  // positive: the course's own code printed on the text layer; the span is the item's box and re-slices to it
  const own = [pdfPage([it(60, 800, T), it(60, 760, 'CRICOS code:'), it(130, 760, '012345A'), it(60, 740, 'Duration 3 years')])]
  const a = await run(own)
  expect(a.ok).toBe(true)
  expect(a.result).toMatchObject({ hold: null, basis: 'cricos_code', reason: null, refusal: null, quote: '012345A', link_url: FACTS().source_url, title: null, copy: 'pdf', layer4: false })
  expect(a.unbacked_values).toEqual([])
  expect(a.spans).toEqual([{ id: 'code0', kind: 'line', stream: 'lines', row: 0, page: 1, bbox: [130, 760, 165, 770], text: '012345A' }])
  // refused: the PDF prints another course's code (with or without the course's own)
  for (const items of [[it(60, 800, T), it(60, 760, 'CRICOS 054321B')], [it(60, 800, T), it(60, 760, 'CRICOS 012345A and 054321B')]])
    expect((await run([pdfPage(items)])).result, JSON.stringify(items)).toMatchObject({ hold: null, basis: null, reason: 'IDENTITY_UNPROVED' })
  // refused: the exact title printed (as the metadata Title would be) and no printed code; title bases are unavailable for a PDF
  const titled = [pdfPage([it(60, 800, T), it(60, 760, 'Duration 3 years')])]
  expect((await run(titled)).result).toMatchObject({ basis: null, reason: 'IDENTITY_UNPROVED' })
  expect((await run(titled, FACTS({ kind: 'no_link' }), { 'all.official_link_bases': ['exact_title'] })).result).toMatchObject({ basis: null, reason: 'IDENTITY_UNPROVED', layer4: false })
  // the own-code basis is read from the address, as for any copy
  const byAddress = await run(titled, FACTS({ source_url: 'https://example.edu/courses/ABC123.pdf' }))
  expect(byAddress.result).toMatchObject({ basis: 'adapter_code', quote: '/courses/ABC123.pdf', reason: null })
  // no title is no refusal for a PDF; the other page checks still apply
  expect((await run(own, FACTS(), { 'all.link_not_found_patterns': ['duration 3 years'] })).result).toMatchObject({ basis: 'cricos_code', reason: 'LINK_NOT_FOUND_PAGE' })
  expect((await run(own, FACTS({ source_url: 'https://other.example/x.pdf' }))).result.reason).toBe('LINK_NOT_OWN_HOST')
  expect((await run(own, FACTS({ max_codes: 0 }))).result.reason).toBe('LINK_NOT_COURSE_PAGE')
  // ownership facts are still required, a longer document is TRUNCATED, a document with no text layer holds, no PDF reader refuses
  expect((await run(own, FACTS({ code_owners: {} }))).result).toMatchObject({ hold: 'OWNERSHIP_FACTS_INCOMPLETE', detail: '012345A' })
  expect(await run(own, FACTS(), {}, ctxFor(own, 1, 3))).toMatchObject({ ok: false, refusal: 'TRUNCATED', detail: 'pages 3, allowance 1, read 1' })
  expect((await run([pdfPage([])])).result).toMatchObject({ hold: 'NO_MATCH', detail: 'no text layer' })
  expect(await answer(pdfReq(own))).toMatchObject({ ok: false, refusal: 'CONTENT_TYPE_UNSUPPORTED', detail: 'no PDF reader in this build' })
  // HTML is unchanged: the same page in HTML gives the answer it gave before the PDF path
  const h = await answer(req(html({ body: 'CRICOS code: 012345A. Duration 3 years.' }), FACTS()))
  expect(h.result).toMatchObject({ basis: 'cricos_code', reason: null, title: T + ' | Example University' })
  expect(h.result).not.toHaveProperty('copy')
  // an HTML copy with no title is still a data copy (no feed template here), as before
  expect((await basisOf(html({ title: '', h1: '', body: 'CRICOS code: 012345A.' }), FACTS())).hold).toBe('LINK_DATA_COPY_NO_TEMPLATE')
})

// Guards: GOLD2 and UI-25 §1 (S3-Build QA 21 Dec 06:27): on a PDF copy too, a printed code the ownership facts do not name holds before the address
// basis; only a PDF printing no code (or only codes the facts name) reaches it, and the course's own code still proves it
test('QA 06:27 PDF: an unknown printed code holds before the address basis; a foreign one refuses; the owned code wins; no code keeps the address positive', async () => {
  const it = (x, y, s, w = s.length * 5) => ({ x, y, w, h: 10, s })
  const pg = (items) => [{ p: 1, width: 600, height: 842, items, rules: [] }]
  const ctx = (pages) => ({ build: 'test-build-0004', maxBytes: 1 << 26, maxPages: 5, pdfPositioned: async (_b, n) => ({ numPages: pages.length, pages: pages.slice(0, n) }) })
  const run = async (pages, facts) => O.contract.sign(await O.ops.runOp(req(JSON.stringify(pages), facts, {}, 'application/pdf', 'pdf'), ctx(pages)), KEY)
  const T = FACTS().course.title, addr = FACTS({ source_url: 'https://example.edu/courses/ABC123.pdf' })
  for (const [printed, want] of [
    ['098765D', { hold: 'OWNERSHIP_FACTS_INCOMPLETE', detail: '098765D', copy: 'pdf' }],
    ['054321B', { hold: null, basis: null, reason: 'IDENTITY_UNPROVED' }],
    ['054321B and 098765D', { hold: null, basis: null, reason: 'IDENTITY_UNPROVED' }],
    ['012345A', { hold: null, basis: 'cricos_code' }],
    ['012345A and 098765D', { hold: null, basis: 'cricos_code' }],
    [null, { hold: null, basis: 'adapter_code', quote: '/courses/ABC123.pdf' }]]) {
    const items = [it(60, 800, T), ...(printed ? [it(60, 760, `CRICOS ${printed}`)] : [it(60, 760, 'Duration 3 years')])]
    expect((await run(pg(items), addr)).result, printed ?? 'no code').toMatchObject(want)
  }
})

// Guards: GOLD2 (S3-Build QA 21 Dec 2026 07:31): a code or title inside an attribute value is not printed on the page, so it proves, holds and refuses
// nothing, whatever the shared reader's text carries; the same page with the whole outer attribute removed reads the same. Printed in the body, the same
// code and title prove as before (positive controls).
test('QA 07:31: a CRICOS code or title only inside an attribute value never proves the course', async () => {
  const away = { title: 'Not the target', h1: 'Not the target' }
  const plain = await basisOf(html({ ...away, body: '<span>Course</span>' }), FACTS())
  expect(plain).toMatchObject({ basis: null, reason: 'IDENTITY_UNPROVED' })
  for (const body of ['<span title="x > CRICOS 012345A">Course</span>', "<span data-x='a > b' title=\"CRICOS 012345A\">Course</span>",
    '<span title="x > CRICOS 054321B">Course</span>', '<span title="x > CRICOS 098765D">Course</span>']) {
    const r = await basisOf(html({ ...away, body }), FACTS())
    expect(r, body).toMatchObject({ hold: null, basis: null, reason: 'IDENTITY_UNPROVED', quote: null })
  }
  // a stranger's or an unowned code inside an attribute no longer stops the course's own printed code
  expect((await basisOf(html({ ...away, body: 'CRICOS 012345A <span title="x > 054321B">Course</span>' }), FACTS())).basis).toBe('cricos_code')
  expect((await basisOf(html({ ...away, body: 'CRICOS 012345A <span title="x > 098765D">Course</span>' }), FACTS())).hold).toBeNull()
  // the exact title inside an attribute is not a printed title
  const titled = html({ title: 'Not the target', h1: '<span title="x > Bachelor of Example Studies">Other</span>', body: 'No code.' })
  expect((await basisOf(titled, FACTS({ course: { id: ME, codes: [], title: 'Bachelor of Example Studies' } }), { 'all.official_link_bases': ['exact_title'] })).basis).toBeNull()
  // positive controls: printed in the body, the code proves; printed as the heading, the title proves
  const r = await answer(req(html({ ...away, body: 'CRICOS <b>012345A</b>' }), FACTS()))
  expect(r.result).toMatchObject({ basis: 'cricos_code', quote: '012345A' })
  expect(r.unbacked_values).toEqual([])
  expect((await basisOf(html({ title: 'Not the target', h1: 'Bachelor of Example Studies &amp; More', body: 'x' }), FACTS({ course: { id: ME, codes: [], title: 'Bachelor of Example Studies & More' }, title_owners: { bachelorofexamplestudiesmore: ME } }), { 'all.official_link_bases': ['exact_title'] })).basis).toBe('exact_title')
})
