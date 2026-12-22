// Untether-Core C1 PDF cell grid (op 5): the pinned PDFs and today's reader of them, loaded exactly as they are checked in.
// The pinned set is the positioned pages of the stored entry PDFs already pinned for the AER programme (tests/fixtures/entry-matrix/pdf, README: each
// extracted with the worker's own pdfPages from a PDF whose SHA-256 the README records). Today's reader is coverage-sweep/pdf.ts pdfTables and the
// container's pdfTablesScoped (server.ts, the s1253 scope retry), cut from server.ts as it stands, so the comparison reads the same function.
// The goldens (pdf-cell-goldens.json) are the SHA-256 of today's pdfTables and pdfTablesScoped answers on every pinned PDF, taken from pdf.ts before
// pdfTableCells was added (COORD-S1 UI-24 §1): the guard spec requires both answers unchanged, byte for byte.
import { execFileSync } from 'node:child_process'
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import zlib from 'node:zlib'
import crypto from 'node:crypto'

const ESBUILD = (root) => resolve(root, 'node_modules/.bin/esbuild')
export const FIXTURE_DIR = 'tests/fixtures/entry-matrix/pdf'
/** The pinned PDFs (positioned pages), by fixture name. */
export const PINNED = ['adelaide', 'auckland_ai', 'auckland_jz', 'canterbury_p29_31', 'curtin', 'federation', 'mq_ug', 'sydney', 'tafensw_header', 'unsw', 'uq', 'vu', 'wsu']
export const pinnedPages = (name, root = process.cwd()) => JSON.parse(zlib.gunzipSync(readFileSync(resolve(root, FIXTURE_DIR, `${name}.json.gz`)))).pages
export const fixtureSha = (name, root = process.cwd()) => crypto.createHash('sha256').update(readFileSync(resolve(root, FIXTURE_DIR, `${name}.json.gz`))).digest('hex')
export const digest = (v) => crypto.createHash('sha256').update(JSON.stringify(v)).digest('hex')

/** pdf.ts (pdfTables, pdfTableCells, pdfBoxText), entry-pdf-scope.ts and the container's pdfTablesScoped, cut from server.ts unchanged. */
export async function loadToday(root = process.cwd()) {
  const t = mkdtempSync(join(tmpdir(), 'c1-pdf-today-'))
  const cs = resolve(root, 'supabase/functions/coverage-sweep')
  const server = readFileSync(resolve(root, 'cloudflare/reader-burst/container/server.ts'), 'utf8')
  const at = server.indexOf('function pdfTablesScoped(')
  const end = server.indexOf('\n}\n', at)
  if (at < 0 || end < 0) throw Error('server.ts: pdfTablesScoped not found')
  const pdfTs = join(cs, 'pdf.ts')
  const names = readFileSync(pdfTs, 'utf8').match(/^export (?:async )?function (\w+)/gm).map((l) => l.split(/\s+/).pop().replace(/\W.*$/, ''))
  writeFileSync(join(t, 'today.ts'), [
    `import { pdfTables, type PdfTableOptions, type pdfPages } from ${JSON.stringify(pdfTs)};`,
    `import { clipRunningFooter, entryTablePageScope } from ${JSON.stringify(join(cs, 'entry-pdf-scope.ts'))};`,
    `export { ${[...new Set(names)].join(', ')}, PDF_METHOD } from ${JSON.stringify(pdfTs)};`,
    `export { clipRunningFooter, entryTablePageScope };`,
    'export ' + server.slice(at, end + 2)].join('\n'))
  execFileSync(ESBUILD(root), [join(t, 'today.ts'), '--bundle', '--format=esm', '--platform=neutral', `--outfile=${join(t, 'today.mjs')}`], { stdio: 'pipe' })
  return import(join(t, 'today.mjs'))
}

/** Today's answers on every pinned PDF, as digests: pdfTables and pdfTablesScoped (its pages and its answer). */
export function todaysDigests(T, root = process.cwd()) {
  const out = {}
  for (const n of PINNED) {
    const pages = pinnedPages(n, root)
    const s = T.pdfTablesScoped(pages)
    out[n] = { fixture_sha256: fixtureSha(n, root), pdfTables: digest(T.pdfTables(pages)), pdfTablesScoped: digest({ pages: s.pages.map((p) => p.p), t: s.t }) }
  }
  return out
}

// node cloudflare/reader-burst/test/c1/pdf-cell-corpus.mjs --goldens: writes pdf-cell-goldens.json from pdf.ts as it stands (run once, before the export)
if (process.argv[1] && resolve(process.argv[1]) === resolve(new URL(import.meta.url).pathname) && process.argv.includes('--goldens')) {
  const T = await loadToday()
  const pdfSha = crypto.createHash('sha256').update(readFileSync('supabase/functions/coverage-sweep/pdf.ts')).digest('hex')
  writeFileSync(new URL('./pdf-cell-goldens.json', import.meta.url), JSON.stringify({ taken_from: { 'supabase/functions/coverage-sweep/pdf.ts': pdfSha }, digests: todaysDigests(T) }, null, 1) + '\n')
  console.log('goldens written from pdf.ts', pdfSha)
}

// Invented pages (no university's words): positioned items and drawn rules as pdfPages gives them, in page coordinates (y up).
const item = (x, y, s, w = 6 * s.length) => ({ x, y, w, h: 10, s })
const hrule = (y, a = 50, b = 550) => ({ o: 'h', y, a, b })
const vrule = (x, a, b) => ({ o: 'v', x, a, b })
/** One page with a ruled two-column table (a header and two rows) whose top rule is at `top`, a title line, and what `extra` adds. */
export function ruledPage(p, { title = 'Schedule of Things', top = 420, rows = [['Alpha', '1'], ['Beta', '2']], header = ['Name', 'Value'], extra = {} } = {}) {
  const ys = [top, top - 20, ...rows.map((_, i) => top - 40 - 20 * i)]
  const items = [item(60, 800, title), ...[header, ...rows].flatMap((r, i) => [item(60, ys[i] - 15, r[0]), item(310, ys[i] - 15, r[1])]), ...(extra.items || [])]
  // each row rule is drawn cell by cell, as table PDFs draw them: the column edges are the segments' ends
  const rules = [...ys.flatMap((y) => [hrule(y, 50, 300), hrule(y, 300, 550)]), ...[50, 300, 550].map((x) => vrule(x, ys[ys.length - 1], top)), ...(extra.rules || [])]
  return { p, width: 600, height: 842, items, rules }
}
/**
 * PG2: a cover page, then three pages each with its table, a note between the table and a running footer rule drawn at the same place on every page.
 * Read whole, the note falls inside the grid the footer rule closes and crosses a column edge, so the document is held; the scope rule selects the three
 * table pages; read scoped it is still held; with the running footer clipped (clipRunningFooter) the note is free text and each table is proven.
 */
export function footerDocument() {
  const cover = { p: 1, width: 600, height: 842, items: [item(60, 800, 'Cover page'), item(60, 700, 'Some words of introduction')], rules: [] }
  const page = (p) => ruledPage(p, { extra: { items: [item(60, 250, 'Note across both columns of the page', 480), item(280, 125, `Page ${p}`)], rules: [hrule(140)] } })
  return [cover, page(2), page(3), page(4)]
}
/** PG5: a page with no text layer (a scanned page: an image, no items) beside a ruled page. */
export function scannedDocument() { return [ruledPage(1), { p: 2, width: 600, height: 842, items: [], rules: [] }] }
