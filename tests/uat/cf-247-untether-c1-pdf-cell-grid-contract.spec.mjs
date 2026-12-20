// Guards: UNTETHER-01 C1 op 5 PDF cell grid (COORD-S1 UI-6 B, UI-21 order 4, UI-24 §1 option A; C1 spec §5 PG1 to PG5 and §10; AER v2 PDF_TABLE, Charter §1; AER v1 frozen, Decision 276; ruled-cells-v1; RULE 0 §5)
// pdf.ts gains one additive export, pdfTableCells, that runs pdfTables' own proof once and gives each proven cell's ruled box: pdfTables and the
// container's pdfTablesScoped answer every pinned PDF byte for byte as before; every cell's text is the proven text and re-slices from its box. The
// container operation reads a stored PDF's positioned pages within the page allowance (a longer document is a typed hold), reads it whole, then the
// configured page scope, then that scope with its running footer clipped; holds a page with no text layer; gives no partial table; names header roles
// from the configured map; refuses what it cannot read; and today's reader of the same pages agrees, or the difference is classified.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { PINNED, pinnedPages, fixtureSha, todaysDigests, loadToday, footerDocument, scannedDocument, ruledPage } from '../../cloudflare/reader-burst/test/c1/pdf-cell-corpus.mjs'
import { caseSet, runLedger } from '../../cloudflare/reader-burst/test/c1/pinned-pdf-cell-grid-compare.mjs'

const OPS = 'cloudflare/reader-burst/container/ops'
const KEY = 'test-only-signing-key'  // the gateway's secret in production; a fixed test value here
const GOLDENS = JSON.parse(fs.readFileSync('cloudflare/reader-burst/test/c1/pdf-cell-goldens.json', 'utf8'))
let O, T
test.beforeAll(async () => { O = await loadOps(); T = await loadToday() })
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const SCOPE = { 'all.pdf_page_scope_patterns': ['^schedule[[:space:]]+of'] }
// the evidence handed to the operation in these specs is the pages' JSON; the container hands it the stored PDF's bytes and extracts the same pages
function req(pages, keys = {}, { id = 'x', field = 'aer', input } = {}) {
  const text = JSON.stringify(pages), rules = { field, keys }
  return { op: 'pdf_cell_grid', op_version: 1, job_id: 'job-1', item_id: 'item-' + id, evidence: { evidence_id: 'ev-' + id, sha256: sha(text), content_type: 'application/pdf', text },
    rules, rule_digest: sha(O.contract.canonicalJson(rules)), ...(input ? { input } : {}) }
}
const ctxFor = (pages, maxPages = 50, numPages = pages.length) => ({ build: 'test-build-0005', maxBytes: 1 << 26, maxPages,
  pdfPositioned: async (_b, n) => ({ numPages, pages: pages.slice(0, n) }) })
const answer = async (r, ctx) => O.contract.sign(await O.ops.runOp(r, ctx), KEY)
const run = (pages, keys, o = {}, ctx = ctxFor(pages)) => answer(req(pages, keys, o), ctx)
const reslices = (pages, a) => a.spans.every((s) => T.pdfBoxText(pages.find((p) => p.p === s.page), s.bbox) === s.text)

test('the operation is registered for the table fields with its closed key set; the page scope key is NEW (C1 spec §11) and the role map is op 3\'s', () => {
  const op = O.ops.OPERATIONS.pdf_cell_grid
  expect([op.version, op.field]).toEqual([1, ['intakes', 'fees', 'english', 'aer']])
  expect(Object.fromEntries(op.keys.map((k) => [k.key, [k.kind, k.required]]))).toEqual({ 'all.pdf_page_scope_patterns': ['pattern_list', false], 'all.table_column_roles': ['map', false] })
  expect(fs.readFileSync(`${OPS}/op-pdf-cell-grid.ts`, 'utf8')).toMatch(/"all\.pdf_page_scope_patterns".*\/\/ NEW/)
})

test('pdf.ts is unchanged for its readers: pdfTables and pdfTablesScoped answer every pinned PDF byte for byte as before pdfTableCells was added', () => {
  expect(Object.keys(GOLDENS.digests)).toEqual(PINNED)
  const now = todaysDigests(T)
  for (const n of PINNED) {
    expect(fixtureSha(n), n).toBe(GOLDENS.digests[n].fixture_sha256)
    expect(now[n], n).toEqual(GOLDENS.digests[n])
  }
  const src = fs.readFileSync('supabase/functions/coverage-sweep/pdf.ts', 'utf8')
  expect(src).toContain('export function pdfTables(pages: PdfPage[], opts: PdfTableOptions = {}): PdfResult {')
  expect(src).toContain('export const PDF_METHOD = "ruled-cells-v1";')
  // the cell sink is off outside pdfTableCells, so every other caller reads with no boxes recorded
  expect(src).toMatch(/finally \{ cellSink = null \}/)
  expect(src).toContain('gridRows(pg, g0, body.filter((it) => inGrid(it, g0)), H, cellSink ? allBoxes : undefined)')
})

test('PG1: on every pinned PDF the cells are pdfTables\' proven cells: the same tables, each cell\'s text in the proven text, each box re-sliced to its text', () => {
  let cells = 0
  for (const n of PINNED) {
    const pages = pinnedPages(n), r = T.pdfTables(pages), c = T.pdfTableCells(pages)
    expect([c.status, c.reason, c.method], n).toEqual([r.status, r.reason, r.method])
    expect(c.tables.map((t) => ({ page: t.page, header: t.header, columns: t.columns })), n).toEqual(r.status === 'ok' ? r.tables.map((t) => ({ page: t.page, header: t.header, columns: t.columns })) : [])
    for (const t of c.tables) for (const x of t.cells) {
      cells++
      expect(r.text.includes(x.text), `${n} p${t.page} ${x.row}:${x.col}`).toBe(true)
      expect(T.pdfBoxText(pages.find((p) => p.p === t.page), x.bbox), `${n} p${t.page} ${x.row}:${x.col}`).toBe(x.text)
      expect(x.bbox[0] < x.bbox[2] && x.bbox[1] < x.bbox[3], n).toBe(true)
      expect(x.col < t.columns || ['title', 'span', 'note'].includes(x.role), n).toBe(true)
    }
    // a header row's cells are the header pdfTables names
    for (const t of c.tables) { const h = t.cells.filter((x) => x.role === 'header'); if (h.length) expect(h.map((x) => x.text), n).toEqual(t.header.filter(Boolean)) }
  }
  expect(cells).toBeGreaterThan(2000)
  // a merged note is one cell with its own box, without the "Note: " pdfTables prints
  const notes = T.pdfTableCells(pinnedPages('tafensw_header')).tables.flatMap((t) => t.cells.filter((x) => x.role === 'note'))
  expect(notes.length).toBeGreaterThan(0)
  expect(notes.every((x) => !x.text.startsWith('Note: '))).toBe(true)
})

test('the operation on the pinned PDFs: proven documents give signed cells with true spans; a held document gives NO_MATCH with the prover\'s reason, never a partial table', async () => {
  for (const n of PINNED) {
    const pages = pinnedPages(n), r = T.pdfTables(pages), a = await run(pages, {}, { id: n })
    if (r.status === 'ok') {
      expect(a.ok, n).toBe(true)
      expect(a.result).toMatchObject({ method: 'ruled-cells-v1', read: 'whole', doc_pages: pages.length, read_pages: pages.length, refusals: [] })
      expect(a.result.pages.map((p) => p.n), n).toEqual(pages.map((p) => p.p))
      expect(a.result.pages.flatMap((p) => p.tables).length, n).toBe(r.tables.length)
      expect(a.unbacked_values, n).toEqual([])
      expect(reslices(pages, a), n).toBe(true)
      const byId = new Map(a.spans.map((s) => [s.id, s]))
      for (const p of a.result.pages) for (const t of p.tables) for (const c of t.cells) expect(byId.get(c.span), n).toMatchObject({ kind: 'cell', page: p.n, table: t.id, row: c.row, col: c.col, bbox: c.bbox, text: c.text })
    } else {
      expect(a, n).toMatchObject({ ok: false, refusal: 'NO_MATCH', detail: `${r.status}: ${r.reason}`.slice(0, 300) })
      expect(a.result, n).toBeUndefined()
    }
  }
})

test('PG2: a running footer is clipped on the scoped pages and never becomes a row; without the scope rule the document is read whole and held', async () => {
  const doc = footerDocument()
  const a = await run(doc, SCOPE)
  expect(a.ok).toBe(true)
  expect(a.result.read).toBe('scoped, footer clipped')
  expect(a.result.pages.map((p) => [p.n, p.tables.length])).toEqual([[2, 1], [3, 1], [4, 1]])
  const texts = a.spans.map((s) => s.text)
  expect(texts.some((t) => /Page \d|Note across/.test(t))).toBe(false)
  expect(reslices(doc, a)).toBe(true)
  expect(await run(doc, {})).toMatchObject({ ok: false, refusal: 'NO_MATCH', detail: 'unparsed: page 2: "Note across both columns of the page" crosses a column edge' })
  // a scope rule that selects no page adds nothing: the whole read stands; one that selects every page that draws a table reads those pages
  expect(await run(doc, { 'all.pdf_page_scope_patterns': ['^nothing printed here$'] })).toMatchObject({ ok: false, refusal: 'NO_MATCH' })
  expect((await run(doc, { 'all.pdf_page_scope_patterns': ['.'] })).result.read).toBe('scoped, footer clipped')
})

test('PG3: a table continued on the next page keeps its columns, whether its header repeats or not', async () => {
  const doc = footerDocument().slice(1).map((p) => ({ ...p, items: p.items.filter((i) => !/Note|Page/.test(i.s)), rules: p.rules.filter((r) => r.y !== 140) }))
  const a = await run(doc, {})
  expect(a.result.pages.map((p) => p.tables.map((t) => [t.continued, t.columns, t.header.map((h) => h.text)]))).toEqual([[[false, 2, ['Name', 'Value']]], [[true, 2, ['Name', 'Value']]], [[true, 2, ['Name', 'Value']]]])
  // no header printed on the next page: the rows are read under the header carried from the page before
  const bare = [ruledPage(1), ruledPage(2, { header: ['Gamma', '3'] })]
  const b = await run(bare, {})
  expect(b.result.pages[1].tables[0]).toMatchObject({ continued: true, columns: 2, header: [{ text: 'Name' }, { text: 'Value' }] })
  expect(b.result.pages[1].tables[0].cells.map((c) => [c.role, c.text])).toEqual([['row', 'Gamma'], ['row', '3'], ['row', 'Alpha'], ['row', '1'], ['row', 'Beta'], ['row', '2']])
  // a pinned PDF whose table runs over several pages: every continued table has the width of the table it continues
  const vu = (await run(pinnedPages('vu'), {}, { id: 'vu' })).result.pages.flatMap((p) => p.tables)
  expect(vu.filter((t) => t.continued).length).toBeGreaterThan(0)
  vu.forEach((t, i) => { if (t.continued) expect(t.columns).toBe(vu[i - 1].columns) })
})

test('PG4: pages past the allowance are not read, and the hold says how many were read; PG5: a page with no text layer is held for itself, no OCR', async () => {
  const doc = footerDocument(), asked = []
  const ctx = { ...ctxFor(doc, 2), pdfPositioned: async (_b, n) => { asked.push(n); return { numPages: 4, pages: doc.slice(0, n) } } }
  expect(await answer(req(doc, SCOPE), ctx)).toMatchObject({ ok: false, refusal: 'TRUNCATED', detail: 'pages 4, allowance 2, read 2' })
  expect(asked).toEqual([2])
  expect(await answer(req(doc, SCOPE), ctxFor(doc, 0))).toMatchObject({ ok: false, refusal: 'TRUNCATED', detail: 'no page allowance' })
  const sc = scannedDocument(), a = await run(sc, {})
  expect(a.ok).toBe(true)
  expect(a.result.pages).toMatchObject([{ n: 1, tables: [{ columns: 2 }] }, { n: 2, tables: [], hold: 'NO_MATCH' }])
  // a document of scanned pages only: nothing is proven
  expect(await run([sc[1]], {})).toMatchObject({ ok: false, refusal: 'NO_MATCH', detail: 'no_table: no ruled table', no_text_pages: [2] })
})

test('header roles come from the configured map; a header two roles match is AMBIGUOUS; a mapping\'s column names read a table with no header row (PR-A A3)', async () => {
  const pages = [ruledPage(1)]
  const a = await run(pages, { 'all.table_column_roles': { '^name$': 'label', '^value$': 'amount' } })
  expect(a.result.pages[0].tables[0].header).toEqual([{ text: 'Name', role: 'label', span: 't0.r0.c0' }, { text: 'Value', role: 'amount', span: 't0.r0.c1' }])
  const b = await run(pages, { 'all.table_column_roles': { '^n': 'label', 'e$': 'other' } })
  expect(b.result.refusals).toEqual([{ reason: 'AMBIGUOUS', table: 't0', col: 0, roles: ['label', 'other'] }])
  expect(b.result.pages[0].tables[0].header[0].role).toBeNull()
  const headless = [ruledPage(1, { header: ['Gamma', '3'] })]
  expect(await run(headless, {})).toMatchObject({ ok: true })
  const m = await run(headless, {}, { input: { header_columns: ['Item', 'Count'] } })
  expect(m.result.pages[0].tables[0].header.map((h) => h.text)).toEqual(['Item', 'Count'])
  expect(m.result.pages[0].tables[0].cells.filter((c) => c.role === 'header')).toEqual([])
})

test('refusals: not a PDF, an unreadable PDF, a pattern that does not translate exactly, a bad role map, bad column names, an unknown key, another field', async () => {
  const pages = [ruledPage(1)], r = req(pages, {})
  expect((await answer({ ...r, evidence: { ...r.evidence, content_type: 'text/html' } }, ctxFor(pages))).refusal).toBe('CONTENT_TYPE_UNSUPPORTED')
  expect((await answer(r, { build: 'b', maxBytes: 1 << 26, maxPages: 5 })).refusal).toBe('CONTENT_TYPE_UNSUPPORTED')
  expect(await answer(r, { ...ctxFor(pages), pdfPositioned: async () => { throw Error('Invalid PDF structure') } })).toMatchObject({ ok: false, refusal: 'CONTENT_TYPE_UNSUPPORTED', detail: 'not a readable PDF' })
  expect(await run(pages, { 'all.pdf_page_scope_patterns': ['[[:bogus:]]of'] })).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'all.pdf_page_scope_patterns' })
  expect(await run(pages, { 'all.table_column_roles': { '^name$': '' } })).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'all.table_column_roles' })
  expect(await run(pages, {}, { input: { header_columns: [1, 2] } })).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', detail: 'header_columns' })
  expect((await run(pages, { 'all.made_up': ['x'] })).refusal).toBe('RULE_KEY_UNKNOWN')
  expect((await run(pages, {}, { field: 'links' })).refusal).toBe('RULE_FIELD_MISMATCH')
  // a PostgreSQL class is read exactly, not refused
  expect((await run(footerDocument(), SCOPE)).ok).toBe(true)
})

test('C0: the same request twice gives the same signed bytes; a changed byte fails verification; an answer for another item is refused; hashes and size are checked', async () => {
  const pages = pinnedPages('federation'), r = req(pages, {}, { id: 'federation' }), ctx = ctxFor(pages)
  const a1 = await answer(r, ctx), a2 = await answer(r, ctx)
  expect(JSON.stringify(a1)).toBe(JSON.stringify(a2))
  expect(await O.contract.verify(a1, KEY)).toBe(true)
  const changed = JSON.parse(JSON.stringify(a1)); changed.spans[0].bbox[0] += 1
  expect(await O.contract.verify(changed, KEY)).toBe(false)
  expect((await O.contract.verifyFor(a1, r, KEY)).ok).toBe(true)
  expect(await O.contract.verifyFor(a1, req(pages, {}, { id: 'other' }), KEY)).toMatchObject({ ok: false, reason: 'REQUEST_MISMATCH' })
  expect((await answer({ ...r, evidence: { ...r.evidence, sha256: sha('other') } }, ctx)).refusal).toBe('EVIDENCE_HASH_MISMATCH')
  expect((await answer({ ...r, rule_digest: sha('other') }, ctx)).refusal).toBe('RULE_DIGEST_MISMATCH')
  expect((await O.ops.runOp(r, { ...ctx, maxBytes: 64 })).refusal).toBe('TOO_LARGE')
})

// the code without comments and the rule key names blanked: what is left carries no title word, field word, domain, month or period
const FORBIDDEN = [/academic|entry|requirement|admission|qualification/i, /\btable\s+[a-z]\b/i, /tuition|international|semester|scholarship|country/i,
  /january|february|march|april|june|july|august|september|october|november|december/i, /https?:\/\//, /\.edu\b|university/i]
function catalogueLiterals(source) {
  const code = source.replace(/\/\*[\s\S]*?\*\//g, '').split('\n').map((l) => l.replace(/(^|[^:"'\\])\/\/.*$/, '$1')).join('\n').replace(/"all\.[a-z_.]+"/g, '""').replace(/from "\.\/[a-z-]+\.ts"/g, 'from ""')
  return FORBIDDEN.filter((w) => w.test(code)).map(String)
}
test('C0: no catalogue value in the operation (RULE 0 §5 and §7); it fetches nothing, reads no secret and writes nothing; a planted literal is caught', () => {
  for (const f of ['op-pdf-cell-grid.ts', 'op-pdf.ts']) {
    const src = fs.readFileSync(`${OPS}/${f}`, 'utf8')
    expect(catalogueLiterals(src), f).toEqual([])
    expect(src, f).not.toMatch(/\bfetch\(|Deno\.|process\.env|writeFile|XMLHttpRequest|WebSocket/)
  }
  // the page scope is configuration: today's literal title patterns (entry-pdf-scope.ts entryTablePageScope) are not imported
  expect(fs.readFileSync(`${OPS}/op-pdf-cell-grid.ts`, 'utf8')).not.toMatch(/entryTablePageScope|entryProvenPageRuns/)
  expect(catalogueLiterals('const planted = /academic entry/;\n')).toEqual([String(FORBIDDEN[0])])
  expect(catalogueLiterals('const planted = "Table A";\n')).toEqual([String(FORBIDDEN[1])])
})

test('pinned runner: the case set is checked whole first; dispatched answers decide; today\'s reader agrees or the difference is classified; an unclassified difference fails', async () => {
  const cases = [...PINNED.map((n) => ({ evidence_id: n, sha256: fixtureSha(n), doc_pages: pinnedPages(n).length, pages: pinnedPages(n), field: 'aer', keys: {} })),
    { evidence_id: 'footer', sha256: sha('footer'), doc_pages: 4, pages: footerDocument(), field: 'aer', keys: SCOPE }]
  const set = caseSet(cases)
  expect(set.ok).toBe(true)
  const ok = await runLedger(cases, { O, T, pinned: set.digest })
  expect(ok.status).toBe(0)
  for (const row of ok.rows) {
    expect(Object.keys(row)).toEqual(expect.arrayContaining(['op', 'evidence_id', 'sha256', 'baseline_reader', 'baseline_output_digest', 'c1_output_digest', 'equal', 'class', 'note']))
    expect(row, row.evidence_id).toMatchObject({ backed: true, resliced: true })
    if (row.evidence_id === 'footer') expect(row).toMatchObject({ equal: false, class: 'b', note: 'scope_rule_reads_held_today' })
    else expect(row, row.evidence_id).toMatchObject({ equal: true, class: null, note: null })
  }
  expect(ok.rows.filter((r) => r.cells > 0).map((r) => r.evidence_id)).toEqual([...PINNED.filter((n) => T.pdfTables(pinnedPages(n)).status === 'ok'), 'footer'])
  expect((await runLedger(cases, { O, T, pinned: 'not-the-set' })).status).toBe(2)
  expect((await runLedger([...cases, cases[0]], { O, T })).status).toBe(2)
  expect((await runLedger([{ evidence_id: 'x', pages: [] }], { O, T })).status).toBe(2)
  // the container's own answer, passed by S1-Build, decides; one that disagrees and is not the classified kind fails
  const given = await runLedger([{ ...cases[0], today: { status: 'ok', reason: '', tables: [{ page: 1, header: ['Other'], columns: 1 }] } }], { O, T })
  expect(given.status).toBe(1)
  expect(given.rows[0].note).toMatch(/^unclassified difference/)
  expect((await runLedger([{ ...cases[0], max_pages: 0 }], { O, T })).status).toBe(1)
})

test('the image carries the operation and its import of pdf.ts beside the others; every operation file op-index reaches is on the copy list; the container hands it pdfPages', () => {
  const docker = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')
  expect(fs.readFileSync(`${OPS}/op-index.ts`, 'utf8')).toContain('import * as pdfGrid from "./op-pdf-cell-grid.ts";')
  const seen = new Set(), todo = ['op-index.ts']
  while (todo.length) {
    const f = todo.pop()
    if (seen.has(f)) continue
    seen.add(f)
    for (const m of fs.readFileSync(`${OPS}/${f}`, 'utf8').matchAll(/from "\.\/(op-[a-z-]+\.ts)"/g)) todo.push(m[1])
  }
  for (const f of ['op-pdf-cell-grid.ts', 'op-pdf.ts', 'op-table.ts', 'op-pg-regex.ts']) expect([...seen]).toContain(f)
  for (const f of seen) expect(docker, f).toContain(`container/ops/${f}`)
  // the prover and the footer clipping it imports are already copied byte for byte, and the specs build the same layout
  expect(docker).toMatch(/COPY [^\n]*supabase\/functions\/coverage-sweep\/pdf\.ts[^\n]*supabase\/functions\/coverage-sweep\/entry-pdf-scope\.ts[^\n]*\.\/reader\//)
  expect(fs.readFileSync(`${OPS}/op-pdf.ts`, 'utf8')).toMatch(/from "\.\/pdf\.ts";[\s\S]*from "\.\/entry-pdf-scope\.ts";/)
  const server = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
  expect(server).toContain('return { numPages: doc.numPages, pages: await pdfPages(doc, OPS, n) } };')
  expect(server).toContain('pdf: (b) => getDocumentProxy(b), pdfPositioned });')
})
