// Untether-Core C1 band ladder: the comparison on pinned stored evidence (C1 spec §8 and §10; QA-1 fixture family 8). Run by S1-Build.
// Today's readers run here on the same stored bytes (band-ladder-corpus.mjs):
//   - English: each table row is read by the quoted-table-row branch of security.engine_english_policy_observation_v1 (observationRow, its lines
//     rendered as pipe lines from today's grid, entry-html-table.ts htmlTableGrid, or the Markdown lines as stored). S1-Build may pass the database
//     function's own answer per row instead: case.today_rows = { "<table>:<row>": {overall, min_each, bands} | null } (table and row as C1 counts them).
//   - Boards: today's grid (htmlTableGrid, or the Markdown cells) and entry-cells.ts entryCellMinimum on every cell after the first column.
// For each stored page S1-Build saves a local case file (kept out of the repository: it holds a university's page) with: evidence_id, the stored
// text, its content type, the field (english or aer), the keys, and optionally today_rows, then
//   node cloudflare/reader-burst/test/c1/pinned-band-ladder-compare.mjs cases.json > ledger.jsonl   (C1_LADDER_CASESET=<digest> pins the set)
// The case set is checked whole first (exit 2, NOT_RUN, when it is incomplete, duplicated or not the pinned one). Each case is decided by the
// dispatched answer: an operation refusal fails it; unbacked_values must be empty; every cell span must re-slice from the stored page. A difference
// from today is a failure unless it is one of the classified kinds (programme phase 4, class b: the new result is kept, a live change goes to Layer 4):
//   two_cell_row_today_unread, number_with_words_today_unread, range_refused_here_held_downstream_today, pattern_refused_here_held_downstream_today.
import fs from 'node:fs'
import crypto from 'node:crypto'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'
import { loadToday, observationRow } from './band-ladder-corpus.mjs'

const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const canon = (v) => Array.isArray(v) ? '[' + v.map(canon).join(',') + ']' : v && typeof v === 'object' ? '{' + Object.keys(v).sort().map((k) => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}' : JSON.stringify(v ?? null)
const NEED = ['evidence_id', 'text', 'content_type', 'field', 'keys']
const KEY = 'compare-only-signing-key'

export function caseSet(cases) {
  if (!Array.isArray(cases) || !cases.length) return { ok: false, reason: 'no cases' }
  const bad = cases.map((c, i) => [i, NEED.filter((k) => c?.[k] === undefined)]).filter(([, m]) => m.length)
  if (bad.length) return { ok: false, reason: 'incomplete', incomplete: bad }
  const ids = cases.map((c) => c.evidence_id)
  const dup = ids.filter((k, i) => ids.indexOf(k) !== i)
  if (dup.length) return { ok: false, reason: 'duplicated', duplicated: dup }
  return { ok: true, count: cases.length, digest: sha(canon(cases.map((c) => [c.evidence_id, sha(c.text), c.field, canon(c.keys), canon(c.today_rows ?? null)]).sort((a, b) => (canon(a) < canon(b) ? -1 : 1)))) }
}

function request(O, c) {
  const rules = { field: c.field, keys: c.keys }
  return { op: 'band_ladder', op_version: 1, job_id: 'compare', item_id: c.evidence_id, evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: c.content_type, text: c.text },
    rules, rule_digest: sha(O.contract.canonicalJson(rules)) }
}
/** Today's grids of the page: one string grid per table, as today's readers see them (HTML through htmlTableGrid, Markdown as stored). */
function todayGrids(T, c) {
  if (c.content_type === 'text/html') return [...c.text.matchAll(/<table\b[\s\S]*?<\/table>/gi)].map((m) => T.htmlTableGrid(m[0]).grid)
  const out = [], lines = c.text.split(/\r?\n/)
  for (let i = 0; i < lines.length; i++) {
    if (!lines[i].trim().startsWith('|')) continue
    const block = []
    while (i < lines.length && lines[i].trim().startsWith('|')) { if (!/^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?$/.test(lines[i].trim())) block.push(lines[i].trim().replace(/^\|/, '').replace(/\|$/, '').split('|').map((x) => x.trim())); i++ }
    if (block.length) out.push(block)
  }
  return out
}
/** C1's cell spans re-sliced: the operation's own table reading of the stored page gives the same cell text at each span. */
function resliced(O, c, a) {
  const tables = c.content_type === 'text/html' ? O.table.htmlTables(c.text) : O.table.markdownTables(c.text)
  return a.spans.every((s) => {
    if (s.stream === 'table') { const t = tables.find((x) => x.id === s.table); const cell = t && (s.row === 0 ? t.header[s.col] : t.rows.find((r) => r[0]?.row === s.row)?.[s.col]); return cell?.text === s.text }
    const t = tables.find((x) => x.lineOf?.includes(s.row)); if (!t) return false
    const k = t.lineOf.indexOf(s.row), cell = k === 0 ? t.header[s.col] : t.rows[k - 1]?.[s.col]
    return cell?.text === s.text
  })
}

function englishRow(O, T, c, a) {
  const grids = todayGrids(T, c), found = [], diffs = []
  grids.forEach((g, ti) => {
    const lines = g.map((r) => '| ' + r.join(' | ') + ' |')
    for (let ri = 1; ri < g.length; ri++) {
      const given = c.today_rows?.[`t${ti}:${ri}`]
      const today = given !== undefined ? given : observationRow(lines, ri, c.keys, T.pgRegex)
      const mine = a.result.ladders.find((l) => l.table === `t${ti}` && l.row === ri) ?? null
      const refused = (a.result.refusals || []).find((x) => x.table === `t${ti}` && x.row === ri) ?? null
      const c1 = mine ? { overall: mine.overall, min_each: mine.every_band, bands: Object.fromEntries(Object.entries(mine.bands).filter(([, v]) => v !== null)) } : null
      found.push({ table: ti, row: ri, today, c1, refused: refused?.reason ?? null })
      if (canon(today) === canon(c1)) continue
      const cells = g[ri].filter((x) => x !== '').length, words = g[ri].slice(1).some((x) => /^[0-9]+(?:[.][0-9]+)?\D/.test(x))
      const note = !today && c1 && cells < 3 ? 'two_cell_row_today_unread'
        : !today && c1 && words ? 'number_with_words_today_unread'
        : today && !c1 && refused?.reason === 'VALUE_OUT_OF_RANGE' ? 'range_refused_here_held_downstream_today'
        : today && !c1 && ['NON_ACADEMIC', 'EXCLUDED'].includes(refused?.reason) ? 'pattern_refused_here_held_downstream_today' : null
      diffs.push({ table: ti, row: ri, note })
    }
  })
  return { reader: 'security.engine_english_policy_observation_v1 (quoted table row)', found, diffs }
}
function boardRow(T, c, a) {
  T.entryMinimumsUse(c.keys['aer.minimum_patterns'], c.keys['aer.grade_scale_patterns'] ?? null)
  const found = [], diffs = []
  todayGrids(T, c).forEach((g, ti) => {
    for (let ri = 1; ri < g.length; ri++) for (let col = 1; col < g[0].length; col++) {
      const cell = g[ri][col] ?? '', m = cell && g[0][col] && g[ri][0] ? T.entryCellMinimum(cell) : null
      const today = m ? { board: g[0][col], label: g[ri][0], grade: m.grade, value: m.value, scale: m.scale } : null
      const b = a.result.boards.find((x) => x.table === `t${ti}` && x.row === ri && x.column === col)
      const c1 = b ? { board: b.board_as_printed, label: b.row_label, grade: b.minimum_as_printed, value: b.value, scale: b.scale } : null
      found.push({ table: ti, row: ri, column: col, today, c1 })
      if (canon(today) !== canon(c1)) diffs.push({ table: ti, row: ri, column: col, note: null })
    }
  })
  return { reader: 'entry-html-table.ts htmlTableGrid + entry-cells.ts entryCellMinimum', found, diffs }
}

export async function runLedger(cases, { O, T, pinned } = {}) {
  const set = caseSet(cases)
  if (!set.ok) return { status: 2, reason: 'NOT_RUN', set, rows: [] }
  if (pinned && set.digest !== pinned) return { status: 2, reason: 'NOT_RUN', set: { ok: false, reason: 'not the pinned set', digest: set.digest }, rows: [] }
  const rows = []
  for (const c of cases) {
    const a = await O.contract.sign(await O.ops.runOp(request(O, c), { build: 'compare', maxBytes: 1 << 24, maxPages: 1 }), KEY)
    const base = { op: 'band_ladder', evidence_id: c.evidence_id, sha256: sha(c.text) }
    if (!a.ok) { rows.push({ ...base, baseline_reader: null, baseline_output_digest: null, c1_output_digest: sha(canon(a)), equal: false, class: null, note: a.refusal, backed: false, resliced: false }); continue }
    const r = c.field === 'aer' ? boardRow(T, c, a) : englishRow(O, T, c, a)
    const unclassified = r.diffs.filter((d) => !d.note)
    const notes = [...new Set(r.diffs.map((d) => d.note).filter(Boolean))]
    rows.push({ ...base, baseline_reader: r.reader, baseline_output_digest: sha(canon(r.found.map((x) => x.today))), c1_output_digest: sha(canon(r.found.map((x) => x.c1))),
      equal: r.diffs.length === 0, class: r.diffs.length && !unclassified.length ? 'b' : null,
      note: unclassified.length ? `unclassified difference at ${unclassified.map((d) => `t${d.table}:${d.row}${d.column ? ':' + d.column : ''}`).join(', ')}` : notes.length ? notes.join(', ') : null,
      backed: Array.isArray(a.unbacked_values) && a.unbacked_values.length === 0, resliced: resliced(O, c, a), rows_compared: r.found.length })
  }
  const failed = rows.some((r) => !(r.backed && r.resliced) || (!r.equal && r.class === null))
  return { status: failed ? 1 : 0, set, rows }
}

if (import.meta.url === pathToFileURL(process.argv[1] || '').href) {
  const cases = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'))
  const out = await runLedger(cases, { O: await loadOps(), T: await loadToday(), pinned: process.env.C1_LADDER_CASESET || undefined })
  if (out.status === 2) console.error(JSON.stringify(out.set))
  for (const r of out.rows) console.log(JSON.stringify(r))
  process.exit(out.status)
}
