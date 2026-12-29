// Untether-Core C1 fee-schedule block: the rolled-back comparison with today's parser (COORD-S1 UI-6 B proof).
// Loads today's supabase/functions/fee-schedule-etl reading functions (cut before Deno.serve; the database, PDF and fetch imports are stubbed, so the
// comparison can write nothing and fetch nothing) and the container operation, reads the same rows with both and returns every difference.
// Today's reader takes its literals from code; the operation takes them from rule keys. EQUIVALENCE_RULES gives the keys the values today's code holds,
// beside the live global rule rows, so an equal read proves the parameterisation and a difference is a behaviour change to classify.
import { readFileSync, writeFileSync, mkdtempSync, mkdirSync, readdirSync, copyFileSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import crypto from 'node:crypto'

const ESBUILD = (root) => resolve(root, 'node_modules/.bin/esbuild')

export async function loadBaseline(root = process.cwd()) {
  const dir = resolve(root, 'supabase/functions/fee-schedule-etl')
  let src = readFileSync(join(dir, 'index.ts'), 'utf8')
  const cut = src.indexOf('Deno.serve(')
  if (cut < 0) throw Error('fee-schedule-etl: Deno.serve not found')
  src = src.slice(0, cut).split('\n').map((l) => {
    if (/^import "jsr:/.test(l)) return ''
    if (/from "npm:@supabase\/supabase-js/.test(l)) return 'const createClient = () => { throw Error("no database in the comparison") };'
    if (/from "npm:unpdf/.test(l)) return 'const getDocumentProxy = () => { throw Error("pdf rows are handed in") };'
    if (/from "\.\.\/coverage-sweep\/firecrawl\.ts"/.test(l)) return 'const fcClient = () => { throw Error("no fetch in the comparison") };'
    return l.replace(/from "\.\/([^"]+)"/, (_, f) => `from ${JSON.stringify(join(dir, f))}`)
  }).join('\n')
  src += '\nexport { parseRows, htmlTextLines };\n' + [['htmlRows', 'html-rows.ts'], ['markdownRows', 'md-rows.ts'], ['scheduleHeaderPrinted', 'header.ts'],
    ['splitBlockRead, splitBlockConfigured', 'split-block.ts']].map(([n, f]) => `export { ${n} } from ${JSON.stringify(join(dir, f))};`).join('\n')
  const t = mkdtempSync(join(tmpdir(), 'c1-baseline-'))
  writeFileSync(join(t, 'fse.ts'), src)
  execFileSync(ESBUILD(root), [join(t, 'fse.ts'), '--bundle', '--format=esm', '--platform=node', `--outfile=${join(t, 'fse.mjs')}`], { stdio: 'pipe' })
  return import(join(t, 'fse.mjs'))
}
export async function loadOps(root = process.cwd()) {
  // the image's own layout (container/Dockerfile): the operations and the shared coverage-sweep readers they import sit side by side in ./reader/
  const t = mkdtempSync(join(tmpdir(), 'c1-ops-')), reader = join(t, 'reader')
  mkdirSync(reader)
  const opsDir = resolve(root, 'cloudflare/reader-burst/container/ops')
  for (const f of readdirSync(opsDir).filter((x) => x.endsWith('.ts'))) copyFileSync(join(opsDir, f), join(reader, f))
  for (const f of SHARED_READERS) copyFileSync(resolve(root, 'supabase/functions/coverage-sweep', f), join(reader, f))
  const mods = {}
  for (const [name, f] of [['ops', 'index'], ['contract', 'contract'], ['fee', 'fee-schedule-block'], ['rows', 'rows'], ['term', 'term-date-join'], ['table', 'table'],
    ['termRow', 'term-row-deadline'], ['central', 'central-deadline'], ['link', 'official-link'], ['accordion', 'accordion'], ['labelled', 'labelled-value'], ['list', 'list'], ['ladder', 'band-ladder'], ['pdfGrid', 'pdf-cell-grid'], ['jsonRows', 'json-rows'], ['countryRows', 'course-country-rows'], ['entryRank', 'course-entry-rank'], ['entryClause', 'entry-clause']]) {
    execFileSync(ESBUILD(root), [join(reader, `op-${f}.ts`), '--bundle', '--format=esm', '--platform=neutral', `--outfile=${join(t, f + '.mjs')}`], { stdio: 'pipe' })
    mods[name] = await import(join(t, f + '.mjs'))
  }
  return mods
}
/** The coverage-sweep readers the operations import (op-page-text.ts, op-pg-regex.ts, op-entry-cells.ts, op-pdf.ts), copied beside them in the image (COORD-S1 UI-20 option A, UI-24 §1). */
export const SHARED_READERS = ['page-text.ts', 'ondemand.ts', 'page-meta.ts', 'd74-proof.ts', 'entry-cells.ts', 'entry.ts', 'pdf.ts', 'entry-pdf-scope.ts']

// The live global fee rule rows (read-only, 20 Dec 2026) and, for the NEW keys, the values today's code holds as literals.
export const LIVE_GLOBAL = {
  'all.cricos_code_patterns': ['^[0-9]{6}[A-Za-z]$', '^[0-9]{7}$'],
  'fees.schedule_amount_cell_patterns': ['^(?:A|AU|AUD)?\\s?\\$\\s?(\\d{1,3}(?:,\\d{3})+|\\d{4,6})(?:\\.00)?(?:\\s*\\/\\s*(?:year|yr|annum))?$'],
  'fees.schedule_amount_range': [12000, 150000],
  'fees.schedule_exclude_title_patterns': ['english for academic|general english|elicos|english language'],
  'fees.period_patterns': ['semester=per[[:space:]]+semester', 'session=per[[:space:]]+session', 'trimester=per[[:space:]]+trimester'],
}
export const NEW_KEYS_FROM_TODAYS_LITERALS = {
  'fees.schedule_range_patterns': ['\\$?\\s?\\d{1,3}(,\\d{3})+(\\.\\d+)?\\s*(-|–|—|to)\\s*\\$?\\s?\\d{1,3}(,\\d{3})+'],
  'fees.schedule_amount_marker_patterns': ['\\$\\s?\\d'],
  'fees.schedule_heading_fee_patterns': ['\\b(tuition|fees?)\\b'],
  'fees.schedule_heading_audience_patterns': ['\\binternational\\b'],
  'fees.schedule_period_heading_patterns': ['year=\\b(annual(?:ly)?|per (?:year|annum|eftsl)|full[- ]time year)\\b', 'semester=\\bper semester\\b',
    'trimester=\\bper trimester\\b', 'session=\\bper session\\b', 'term=\\bper term\\b'],
  'fees.schedule_table_end_patterns': ['\\btable\\s+\\d+\\b', '\\b(?:tuition|fees?)\\b.*\\bper\\s+(?:year|annum|eftsl|semester|trimester|term|session)\\b'],
  'fees.schedule_inline_amount_patterns': ['\\s*\\$?\\s?([0-9]{1,3}(?:,[0-9]{3})+(?:\\.[0-9]{2})?|[0-9]{4,6}(?:\\.[0-9]{2})?)\\b'],
  'fees.schedule_amount_footnote_patterns': ['^((?:A|AU)?\\$?\\s?\\d{1,3}(?:,\\d{3})+)[*^#\\u2020]+$'],
  'fees.schedule_bare_amount_patterns': ['^\\d{1,3}(?:,\\d{3})+$'],
  'fees.schedule_bare_amount_prefix': ['$'],
  // QA-1 07:06: the unit an amount cell prints (today's amount cell pattern admits a per-year suffix)
  'fees.schedule_amount_unit_patterns': ['year=\\/\\s*(?:year|yr|annum)\\s*$'],
}
// UI-9: today's fee code scheme as a fees-scoped row of all.cricos_code_patterns (the global row also admits other forms and stays unchanged)
export const FEES_SCOPED_CODE_PATTERNS = ['^[0-9]{6}[0-9A-Z]$']
export const EQUIVALENCE_RULES = { ...LIVE_GLOBAL, ...NEW_KEYS_FROM_TODAYS_LITERALS }

/** Today's ReadRules (scheduleReadRules) from the same key values. */
export function baselineRules(B, keys) {
  const rx = (v) => (Array.isArray(v) ? v.map((x) => new RegExp(String(x), 'i')) : [])
  const texts = (v) => (Array.isArray(v) ? v.map(String).filter((x) => x.trim()) : [])
  const r = { cells: rx(keys['fees.schedule_amount_cell_patterns']), range: keys['fees.schedule_amount_range'].map(Number), exclude: rx(keys['fees.schedule_exclude_title_patterns']),
    docAudience: rx(keys['fees.schedule_document_audience_patterns']), otherAudience: rx(keys['fees.schedule_other_audience_patterns']), periodPatterns: B.periodPatternMap(keys['fees.period_patterns']) }
  if (texts(keys['fees.schedule_block_fee_patterns']).length) r.splitBlock = { yearPatterns: texts(keys['fees.schedule_block_year_patterns']), audience: r.docAudience,
    feePatterns: texts(keys['fees.schedule_block_fee_patterns']), headingPatterns: rx(keys['fees.schedule_block_heading_patterns']), endPatterns: rx(keys['fees.schedule_block_end_patterns']), range: r.range }
  return r
}

/** Today's read of one stored copy: fee-schedule-etl's dry run (retained_only) from the rows to the codes filter, without its database calls. */
export function baselineRead(B, keys, doc) {
  const rules = baselineRules(B, keys)
  const sc = { ...doc.schedule, ...(doc.schedule.header ? { header: new RegExp(doc.schedule.header, 'i') } : {}), ...(doc.schedule.amount_header ? { amountHeader: doc.schedule.amount_header } : {}),
    ...(doc.schedule.bare_amounts ? { bareAmounts: true } : {}) }
  let pageRows, headingRows
  if (doc.type === 'text/markdown') { pageRows = B.markdownRows(doc.text); if (!pageRows.length) return { ok: false, reason: 'NO_TABLE_ROWS' }; headingRows = doc.text.split(/\r?\n/) }
  else if (doc.type === 'text/html') { const h = B.htmlRows(doc.text, sc.header, !!sc.bareAmounts); if (!h.tablesRead) return { ok: false, reason: 'NO_TABLE_ROWS' }; pageRows = h.rows; headingRows = B.htmlTextLines(doc.text) }
  else { pageRows = doc.rows; headingRows = pageRows }
  const split = B.splitBlockConfigured(rules.splitBlock) ? B.splitBlockRead(pageRows, sc.fee_year, rules.splitBlock) : null
  if (split && !split.context) return { ok: false, reason: 'FEE_SCHEDULE_YEAR_OR_AUDIENCE_UNPROVED' }
  let parsedAll = split ? B.scheduleRules({ rows: split.rows, rejected: split.rejected, held: split.held }, sc) : B.scheduleRules(B.parseRows(pageRows, rules), sc)
  const yearContext = split ? split.context : B.retainedScheduleYearContext(headingRows, sc, rules.docAudience, rules.otherAudience, rules.periodPatterns, sc.amountHeader)
  let scopeHeader = null, table = null
  if (!split && sc.codes?.length && yearContext) {
    const scope = headingRows === pageRows ? B.scheduleTableScope(pageRows, yearContext, sc, rules.otherAudience, B.schedulePeriodRx(sc.fee_period || 'year', rules.periodPatterns)) : { hold: 'format', rows: [], excluded: [] }
    if (scope.hold) return { ok: false, reason: 'FEE_SCHEDULE_TABLE_SCOPE_UNPROVED', detail: scope.hold }
    const inScope = B.scheduleRules(B.parseRows(scope.rows, rules), sc)
    const plain = scope.excluded.filter((x) => !(scope.contradicted || []).includes(x))
    parsedAll = { ...inScope, rows: inScope.rows.filter((r) => !scope.excluded.includes(r.course_cricos)), skipped: { ...inScope.skipped, held_identity: [...(inScope.skipped.held_identity || []),
      ...(plain.length ? [{ codes: plain, reason: 'CODE_NOT_UNIQUE_IN_TABLE' }] : []), ...((scope.contradicted || []).length ? [{ codes: scope.contradicted, reason: 'ROW_AUDIENCE_OR_YEAR_CONTRADICTS_TABLE' }] : [])] } }
    scopeHeader = scope.header || []; table = scope.table
  }
  const amountHeader = sc.amountHeader ? B.scheduleHeaderPrinted(scopeHeader ?? [...headingRows, ...pageRows], sc.amountHeader) : null
  if (!yearContext) return { ok: false, reason: 'FEE_SCHEDULE_YEAR_OR_AUDIENCE_UNPROVED' }
  const only = sc.codes ? new Set(sc.codes) : null
  return { ok: true, year_context: yearContext, table, amount_header: sc.amountHeader ? amountHeader : null,
    rows: (only ? parsedAll.rows.filter((r) => only.has(r.course_cricos)) : parsedAll.rows).map((r) => ({ code: r.course_cricos, title: r.title, amount: r.amount, raw: r.raw })),
    rejected: parsedAll.rejected, skipped: parsedAll.skipped, parked: only ? parsedAll.rows.filter((r) => !only.has(r.course_cricos)).map((r) => r.course_cricos) : [] }
}

/** The container operation's read of the same stored copy (PDF rows are handed in as the row stream). */
export function opRead(fee, rows, keys, doc) {
  const R = fee.compileRules(keys)
  const sc = { fee_year: doc.schedule.fee_year, ...(doc.schedule.fee_period ? { fee_period: doc.schedule.fee_period } : {}), ...(doc.schedule.codes ? { codes: doc.schedule.codes } : {}),
    ...(doc.schedule.amount_header ? { amount_header: doc.schedule.amount_header } : {}) }
  let pageRows, headingRows
  if (doc.type === 'text/markdown') { pageRows = rows.markdownRows(doc.text); if (!pageRows.length) return { ok: false, reason: 'NO_TABLE_ROWS' }; headingRows = doc.text.split(/\r?\n/) }
  else if (doc.type === 'text/html') {
    const k = (n) => (keys[n] || []).map((x) => new RegExp(x))
    const h = rows.htmlRows(doc.text, new RegExp(doc.schedule.header, 'i'), !!doc.schedule.bare_amounts,
      { footnote: k('fees.schedule_amount_footnote_patterns'), bare: k('fees.schedule_bare_amount_patterns'), barePrefix: String((keys['fees.schedule_bare_amount_prefix'] || [''])[0]) })
    if (!h.tablesRead) return { ok: false, reason: 'NO_TABLE_ROWS' }; pageRows = h.rows; headingRows = rows.htmlTextLines(doc.text)
  } else { pageRows = doc.rows; headingRows = pageRows }
  const r = fee.readSchedule(R, pageRows, headingRows, sc, true)
  if (!r.ok) return { ok: false, reason: r.reason, ...(r.detail && r.reason === 'FEE_SCHEDULE_TABLE_SCOPE_UNPROVED' ? { detail: r.detail } : {}) }
  return { ok: true, year_context: r.year_context, table: r.table, amount_header: r.amount_header ?? null,
    rows: r.rows.map((x) => ({ code: x.code, title: x.title, amount: x.amount, raw: x.raw })), rejected: r.rejected.map((x) => x.raw), skipped: r.skipped, parked: r.parked }
}

/** Every difference between the two reads of one document, as JSON paths. */
export function diff(a, b, path = '$') {
  if (JSON.stringify(a) === JSON.stringify(b)) return []
  if (a && b && typeof a === 'object' && typeof b === 'object' && !Array.isArray(a) && !Array.isArray(b)) {
    return [...new Set([...Object.keys(a), ...Object.keys(b)])].flatMap((k) => diff(a[k], b[k], `${path}.${k}`))
  }
  return [{ path, today: a, op: b }]
}

/** A stand-in PDF document whose text items give back exactly these rows (one line per row, its cells left to right), over the given pages. */
export function fakePdf(rows, perPage = 1000) {
  const pages = []
  for (let i = 0; i < rows.length; i += perPage) pages.push(rows.slice(i, i + perPage))
  if (!pages.length) pages.push([])
  return { numPages: pages.length, getPage: async (n) => ({ getTextContent: async () => ({ items: pages[n - 1].flatMap((line, i) =>
    line.split(' | ').map((s, x) => ({ str: s, transform: [1, 0, 0, 1, x * 100, 1000 - i * 10] }))) }) }) }
}
const sha256 = (b) => crypto.createHash('sha256').update(b).digest('hex')
/** The operation's request for a corpus document (job and item named; the registration identity is the document id). */
export function opRequest(contract, keys, doc, id, extra = {}) {
  const text = doc.type === 'application/pdf' ? doc.rows.join('\n') : doc.text
  const rules = { field: 'fees', keys }
  return { op: 'fee_schedule_block', op_version: 1, job_id: 'job-c1', item_id: 'item-' + id,
    evidence: { evidence_id: 'ev-' + id, sha256: sha256(text), content_type: doc.type, text }, rules, rule_digest: sha256(contract.canonicalJson(rules)),
    input: { identity: 'reg-' + id, schedule: doc.schedule, ...extra } }
}

// ---- QA-1 11:14 evidence gate: the operation's final answer decides, never a helper -------------------------------------------------------------------
const flatText = (x) => String(x ?? '').replace(/<[^>]*>/g, ' ').replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&').replace(/\s+/g, ' ').trim()
const numbersIn = (t) => (String(t ?? '').match(/\d[\d,]*(?:\.\d+)?/g) ?? []).map((n) => Number(n.replace(/,/g, '')))
/** Whether a span's text is in the stored copy itself: the PDF row it names, or the document's own text (re-sliced, independently of the operation). */
function inEvidence(source, span) {
  if (!source || !span) return false
  if (Array.isArray(source.rows)) return span.stream === 'rows' && flatText(source.rows[span.row]).includes(flatText(span.text))
  return flatText(source.text).includes(flatText(span.text))
}
/** The kinds of refusal that are a held read of the document (the same outcome as today's reader not reading it), not a failure to run. */
export const DATA_HOLDS = ['NO_MATCH']
/**
 * One pinned pair's qualification (S3-Build QA-1 11:14): the final operation answer (rows: code, amount, period, year; holds; exclusions; source spans)
 * against today's reader. A refusal to run, a row without its proof or spans in the stored copy, an unbacked value, an unregistered key, a helper port
 * that differs from today's code, or any difference from today without a typed class blocks qualification. Classified differences are listed for
 * COORD-S1 and PC: a row today kept that the operation excludes with a typed reason (EXCLUDED:<reason>), and a row today held as differing that the
 * operation keeps after binding the other row away (SCOPE_BEFORE_CONFLICT).
 */
export function qualifyAnswer({ today, answer, legacyDiff = [], unregistered = [], schedule = {}, source = null }) {
  const blocks = [], deltas = []
  if (legacyDiff.length) blocks.push('LEGACY_HELPER_DIFFERS')
  if (unregistered.length) blocks.push('UNREGISTERED_KEYS')
  if (!answer || answer.ok !== true) {
    const held = answer && DATA_HOLDS.includes(answer.refusal) && today && today.ok === false
    if (!held) blocks.push(`C1_REFUSED:${answer?.refusal ?? 'NO_ANSWER'}`)
    return { qualifying: blocks.length === 0, class: held ? 'BOTH_HELD' : 'REFUSED', deltas, blocks, legacy_equal: legacyDiff.length === 0 }
  }
  if (!Array.isArray(answer.unbacked_values) || answer.unbacked_values.length) blocks.push('UNBACKED_VALUES')
  const res = answer.result ?? {}, rows = Array.isArray(res.rows) ? res.rows : [], excluded = Array.isArray(res.excluded) ? res.excluded : []
  const spans = new Map((answer.spans ?? []).map((s) => [s.id, s]))
  const year = Number(schedule.fee_year), period = schedule.fee_period || 'year'
  for (const r of rows) {
    if (r.year !== year || r.period !== period) blocks.push(`ROW_YEAR_OR_PERIOD:${r.code}`)
    if (r.period_source === 'pinned' ? !r.period_proof?.source || !r.period_proof?.digest : r.period_source !== 'printed' || !r.heading_span) blocks.push(`MISSING_PROOF:${r.code}`)
    // S3-Build QA 21 Dec 03:27: a pinned period stands only on the registration's own nonblank period, never on the year default above
    const registered = typeof schedule.fee_period === 'string' ? schedule.fee_period.trim() : ''
    if (r.period_source === 'pinned' && (!registered || r.period !== registered || r.period_proof?.period !== registered)) blocks.push(`PINNED_PERIOD_NOT_REGISTERED:${r.code}`)
    const c = spans.get(r.code_span), a = spans.get(r.span)
    if (!c || !a || !String(c.text).includes(r.code) || !numbersIn(a.text).includes(r.amount)) blocks.push(`SPAN_NOT_BACKED:${r.code}`)
    else if (!inEvidence(source, c) || !inEvidence(source, a)) blocks.push(`SPAN_NOT_IN_EVIDENCE:${r.code}`)
  }
  if (!today || today.ok !== true) { if (rows.length) deltas.push({ code: null, today: today?.reason ?? null, c1: rows.length, class: null }) }
  else {
    const t = new Map(today.rows.map((x) => [x.code, x.amount])), f = new Map(rows.map((x) => [x.code, x.amount]))
    for (const [code, amount] of t) {
      if (!f.has(code)) { const ex = excluded.find((x) => x.code === code); deltas.push({ code, today: amount, c1: null, class: ex?.reason ? `EXCLUDED:${ex.reason}` : null }) }
      else if (f.get(code) !== amount) deltas.push({ code, today: amount, c1: f.get(code), class: null })
    }
    for (const [code, amount] of f) if (!t.has(code)) deltas.push({ code, today: null, c1: amount, class: (today.skipped?.differing_fees ?? []).includes(code) ? 'SCOPE_BEFORE_CONFLICT' : null })
  }
  const unclassified = deltas.filter((d) => !d.class)
  return { qualifying: blocks.length === 0 && unclassified.length === 0, class: unclassified.length ? 'UNCLASSIFIED' : deltas.length ? 'CLASSIFIED' : 'EQUAL',
    deltas, blocks, legacy_equal: legacyDiff.length === 0 }
}
