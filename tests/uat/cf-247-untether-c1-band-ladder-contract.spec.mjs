// Guards: UNTETHER-01 C1 op 8 band ladder and board columns (COORD-S1 UI-6 B, UI-21 order 5, UI-22 §3, UI-23 §3; C1 spec §8 BL1 to BL5 and §10; QA-1 fixture family 8; AER v1 frozen, Decision 276; RULE 0 §5)
// the band ladder operation reads proven structure only (tables, read as op 3 reads them): an English ladder row takes its roles from the configured
// header lines (english.observation_table_headers, as security.engine_english_policy_observation_v1 maps them) and its test from english.tests; a
// minimum for every band is read from the row's words (english.observation_minimum_patterns); a value outside its test's range refuses that test and
// keeps the rest; a non-academic or excluded row is refused; a board table gives one minimum per board and row through the image's own
// entry-cells.ts; prose gives NO_MATCH; spans re-slice from the stored page; and today's readers of the same tables agree, or the difference is classified.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { AER, CASES, RULES, loadToday } from '../../cloudflare/reader-burst/test/c1/band-ladder-corpus.mjs'
import { caseSet, runLedger } from '../../cloudflare/reader-burst/test/c1/pinned-band-ladder-compare.mjs'

const OPS = 'cloudflare/reader-burst/container/ops'
const KEY = 'test-only-signing-key'  // the gateway's secret in production; a fixed test value here
let O, T
test.beforeAll(async () => { O = await loadOps(); T = await loadToday() })
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
function req(text, keys, { type = 'text/html', id = 'x', field = 'english' } = {}) {
  const rules = { field, keys }
  return { op: 'band_ladder', op_version: 1, job_id: 'job-1', item_id: 'item-' + id, evidence: { evidence_id: 'ev-' + id, sha256: sha(text), content_type: type, text },
    rules, rule_digest: sha(O.contract.canonicalJson(rules)) }
}
const answer = async (r) => O.contract.sign(await O.ops.runOp(r, { build: 'test-build-0008', maxBytes: 1 << 20, maxPages: 1 }), KEY)
const C = (id) => CASES.find((c) => c[0] === id)
const of = async (id, keys) => { const c = C(id); return answer(req(c[1], keys ?? (c[3] === 'aer' ? AER : RULES), { type: c[2], id, field: c[3] })) }
const BANDS = (n) => ({ listening: n, reading: n, writing: n, speaking: n })

// the register's keys this operation reads (pipeline.reader_rule_keys, read-only 21 Dec 2026): field, key and value kind; none is new
const REGISTERED = {
  'english.observation_table_headers': 'text_list', 'english.tests': 'text_list', 'english.observation_minimum_patterns': 'pattern_list',
  'english.non_academic_patterns': 'regex_list', 'english.exclude_patterns': 'regex_list',
  'english.mention_patterns_ielts': 'regex_list', 'english.mention_patterns_pte': 'regex_list', 'english.mention_patterns_toefl_ibt': 'regex_list',
  'english.mention_patterns_oet': 'regex_list', 'english.mention_patterns_celpip': 'regex_list', 'english.mention_patterns_cambridge': 'regex_list',
  'english.overall_range': 'number_pair', 'english.pte_range': 'number_pair', 'english.toefl_ibt_range': 'number_pair', 'english.toefl_ibt_band_range': 'number_pair',
  'english.oet_range': 'number_pair', 'aer.minimum_patterns': 'text_list', 'aer.grade_scale_patterns': 'text_list',
}
test('the operation is registered for english and aer with its closed key set: every key is in the live register with its value kind; none is new', () => {
  const op = O.ops.OPERATIONS.band_ladder
  expect([op.version, op.field]).toEqual([1, ['english', 'aer']])
  expect(Object.fromEntries(op.keys.map((k) => [k.key, k.kind]))).toEqual(REGISTERED)
  expect(op.keys.every((k) => k.required === false)).toBe(true)  // each field's own required keys are refused as missing in the operation
  expect(fs.readFileSync(`${OPS}/op-band-ladder.ts`, 'utf8')).not.toMatch(/\/\/ NEW/)
})

test('a ladder table in HTML and Markdown: each test\'s row with its overall and bands, the test as configured, its range checked', async () => {
  for (const id of ['ladder-html', 'ladder-md']) {
    const a = await of(id)
    expect(a.ok, id).toBe(true)
    expect(a.result.ladders.map((l) => [l.test, l.test_code, l.overall, l.bands, l.every_band, l.range]), id).toEqual([
      ['Alpha Test', 'ielts', 6.5, BANDS(6), null, 'checked'], ['Beta Test', 'pte', 58, BANDS(50), null, 'checked']])
    expect(a.result.refusals, id).toEqual([])
  }
  // the bands are the configured roles: a min_each column is the minimum for every band; a role no line names is not read
  const keys = { ...RULES, 'english.observation_table_headers': ['overall=^overall$', 'min_each=^each$'] }
  const t = '<table><tr><th>Test</th><th>Overall</th><th>Each</th></tr><tr><td>Alpha Test Academic</td><td>7.0</td><td>6.5</td></tr></table>'
  expect((await answer(req(t, keys))).result.ladders.map((l) => [l.overall, l.bands, l.every_band])).toEqual([[7, {}, 6.5]])
  // no mention pattern names the test: the ladder is read with its range not configured
  const { ['english.mention_patterns_pte']: _p, ...noBeta } = RULES
  expect((await of('ladder-html', noBeta)).result.ladders.map((l) => [l.test_code, l.range])).toEqual([['ielts', 'checked'], [null, 'not_configured']])
})

test('BL1: "Overall 6.5, no band below 6.0" gives overall 6.5 and every_band 6.0, each with its span', async () => {
  const l = (await of('every-band')).result.ladders
  expect(l.map((x) => [x.overall, x.every_band])).toEqual([[6.5, 6]])
  expect(l[0].spans).toMatchObject({ overall: 't0.r1.c1', every_band: 't0.r1.c1', test: 't0.r1.c0' })
  // two different minimums in one row are refused, never chosen
  const two = '<table><tr><th>Test</th><th>Overall</th></tr><tr><td>Alpha Test Academic, no band below 5.5</td><td>6.5, no band below 6.0</td></tr></table>'
  expect((await answer(req(two, RULES))).result).toMatchObject({ ladders: [], refusals: [{ reason: 'AMBIGUOUS', role: 'every_band' }] })
})

test('BL2: a value outside its test\'s range refuses that test and keeps the rest', async () => {
  const r = (await of('out-of-range')).result
  expect(r.ladders.map((l) => l.test)).toEqual(['Beta Test'])
  expect(r.refusals).toEqual([{ reason: 'VALUE_OUT_OF_RANGE', table: 't0', row: 1, test: 'Alpha Test', role: 'overall', value: 9.5, range: [4, 9], span: 't0.r1.c1' }])
  // the range is configuration: widened, the same row is read
  expect((await of('out-of-range', { ...RULES, 'english.overall_range': [4, 10] })).result.ladders.map((l) => l.test)).toEqual(['Alpha Test', 'Beta Test'])
})

test('BL3: a non-academic or excluded row is refused by its pattern; the academic row is kept', async () => {
  const r = (await of('non-academic')).result
  expect(r.ladders.map((l) => [l.test, l.overall])).toEqual([['Alpha Test', 6.5]])
  expect(r.refusals).toEqual([{ reason: 'NON_ACADEMIC', table: 't0', row: 1, span: 't0.r1.c0' }])
  expect((await of('non-academic', { ...RULES, 'english.non_academic_patterns': [], 'english.exclude_patterns': ['general training'] })).result.refusals.map((x) => x.reason)).toEqual(['EXCLUDED'])
  expect((await of('non-academic', { ...RULES, 'english.non_academic_patterns': [] })).result.ladders).toHaveLength(2)
})

test('BL4: each column is one board; a row gives one minimum per board with its cell span; a missing cell or one printing no minimum gives none', async () => {
  const b = (await of('boards-html')).result.boards
  expect(b.map((x) => [x.row_label, x.board_as_printed, x.minimum_as_printed, x.value, x.scale, x.span])).toEqual([
    ['Course A', 'Board One', 'A minimum score of 30 points', 30, 'points', 't0.r1.c1'], ['Course A', 'Board Two', '75%', 75, 'percentage', 't0.r1.c2'],
    ['Course B', 'Board Two', 'an average of 80%', 80, 'percentage', 't0.r2.c2'], ['Course B', 'Board Three', 'GPA of 3.0', 3, 'gpa', 't0.r2.c3']])
  expect((await of('boards-md')).result.boards.map((x) => [x.row_label, x.board_as_printed, x.value, x.scale])).toEqual([['Course A', 'Board One', 30, 'points'], ['Course A', 'Board Two', 75, 'percentage'], ['Course B', 'Board Two', 3, 'gpa']])
})

test('BL5 and the other rows: prose gives NO_MATCH; a role cell that is not a number refuses its row; two tests in one label are ambiguous; merged and hidden cells are read', async () => {
  expect((await of('prose')).result).toEqual({ hold: 'NO_MATCH', ladders: [], boards: [], refusals: [] })
  const n = (await of('not-a-number')).result
  expect([n.ladders.map((l) => l.test), n.refusals.map((x) => [x.reason, x.role])]).toEqual([['Beta Test'], [['VALUE_NOT_A_NUMBER', 'overall']]])
  expect((await of('two-tests')).result).toMatchObject({ ladders: [], refusals: [{ reason: 'AMBIGUOUS' }] })
  const m = await of('merged-hidden')
  expect(m.result.ladders.map((l) => [l.test, l.overall])).toEqual([['Alpha Test', 6.5], ['Alpha Test', 7]])
  expect(m.spans.find((s) => s.id === 't0.r2.c0')).toMatchObject({ source: { row: 1, col: 0 } })
  expect(m.spans.find((s) => s.id === 't0.r2.c1')).toMatchObject({ hidden: true })
})

test('spans re-slice from the stored page to their cells; every value points to a span; unbacked_values is empty', async () => {
  for (const [id, text, type, field] of CASES) {
    const a = await answer(req(text, field === 'aer' ? AER : RULES, { type, id, field }))
    expect(a.ok, id).toBe(true)
    expect(a.unbacked_values, id).toEqual([])
    const tables = type === 'text/html' ? O.table.htmlTables(text) : O.table.markdownTables(text)
    const cellAt = (s) => {
      if (s.stream === 'table') { const t = tables.find((x) => x.id === s.table); return s.row === 0 ? t.header[s.col] : t.rows.find((r) => r[0].row === s.row)[s.col] }
      const t = tables.find((x) => x.lineOf.includes(s.row)), k = t.lineOf.indexOf(s.row); return k === 0 ? t.header[s.col] : t.rows[k - 1][s.col]
    }
    for (const s of a.spans) expect(cellAt(s).text, `${id} ${s.id}`).toBe(s.text)
    const byId = new Map(a.spans.map((s) => [s.id, s]))
    for (const l of a.result.ladders) for (const [role, sp] of Object.entries(l.spans)) {
      expect(byId.has(sp), `${id} ${role}`).toBe(true)
      const v = role === 'test' ? null : role === 'overall' ? l.overall : role === 'every_band' ? l.every_band : l.bands[role]
      if (v !== null) expect(byId.get(sp).text, `${id} ${role}`).toContain(String(v).replace(/^(\d+)$/, '$1'))
    }
    for (const b of a.result.boards) { expect(byId.get(b.span).text.slice(...b.at).trim(), id).toBe(b.minimum_as_printed); expect(byId.get(b.board_span).text, id).toBe(b.board_as_printed) }
  }
})

test('refusals: a PDF, a field\'s missing key, a pattern that does not translate exactly, a bad AER pattern, a reversed range, an unknown key, another field', async () => {
  const t = C('ladder-html')[1], bt = C('boards-html')[1]
  expect((await answer(req(t, RULES, { type: 'application/pdf' }))).refusal).toBe('CONTENT_TYPE_UNSUPPORTED')
  const { ['english.observation_table_headers']: _h, ...noHeads } = RULES
  expect(await answer(req(t, noHeads))).toMatchObject({ ok: false, refusal: 'RULE_KEY_MISSING', key: 'english.observation_table_headers' })
  const { ['english.tests']: _t, ...noTests } = RULES
  expect(await answer(req(t, noTests))).toMatchObject({ ok: false, refusal: 'RULE_KEY_MISSING', key: 'english.tests' })
  expect(await answer(req(t, { ...RULES, 'english.observation_minimum_patterns': ['[[:bogus:]] {n}'] }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'english.observation_minimum_patterns' })
  expect(await answer(req(t, { ...RULES, 'english.overall_range': [9, 4] }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'english.overall_range' })
  expect(await answer(req(bt, {}, { field: 'aer' }))).toMatchObject({ ok: false, refusal: 'RULE_KEY_MISSING', key: 'aer.minimum_patterns' })
  expect(await answer(req(bt, { ...AER, 'aer.minimum_patterns': ['nonsense'] }, { field: 'aer' }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'aer.minimum_patterns' })
  expect((await answer(req(t, { ...RULES, 'english.made_up': ['x'] }))).refusal).toBe('RULE_KEY_UNKNOWN')
  expect((await answer(req(t, RULES, { field: 'fees' }))).refusal).toBe('RULE_FIELD_MISMATCH')
  // a PostgreSQL word boundary in a mention pattern is read exactly (\m and \M), not refused
  expect((await answer(req(t, { ...RULES, 'english.mention_patterns_ielts': ['\\mAlpha\\M'] }))).ok).toBe(true)
})

test('C0: the same request twice gives the same signed bytes; a changed byte fails verification; an answer for another item is refused', async () => {
  const r = req(C('ladder-html')[1], RULES)
  const a1 = await answer(r), a2 = await answer(r)
  expect(JSON.stringify(a1)).toBe(JSON.stringify(a2))
  expect(await O.contract.verify(a1, KEY)).toBe(true)
  const changed = JSON.parse(JSON.stringify(a1)); changed.result.ladders[0].overall = 7
  expect(await O.contract.verify(changed, KEY)).toBe(false)
  expect((await O.contract.verifyFor(a1, r, KEY)).ok).toBe(true)
  expect(await O.contract.verifyFor(a1, req(C('ladder-html')[1], RULES, { id: 'other' }), KEY)).toMatchObject({ ok: false, reason: 'REQUEST_MISMATCH' })
  expect((await answer({ ...r, evidence: { ...r.evidence, sha256: sha('other') } })).refusal).toBe('EVIDENCE_HASH_MISMATCH')
  expect((await answer({ ...r, rule_digest: sha('other') })).refusal).toBe('RULE_DIGEST_MISMATCH')
  expect((await O.ops.runOp(r, { build: 'test-build-0008', maxBytes: 64, maxPages: 1 })).refusal).toBe('TOO_LARGE')
})

// the code without comments, the rule key names and the field names blanked: what is left carries no band, test, board, grade form or domain word
const FORBIDDEN = [/listening|reading|writing|speaking/i, /ielts|toefl|\bpte\b|\boet\b|celpip|cambridge|duolingo/i, /general training|pathway/i, /\bgpa\b|percent|points?\b|a[- ]level/i,
  /tuition|international|semester|scholarship/i, /january|february|march|april|june|july|august|september|october|november|december/i, /https?:\/\//, /\.edu\b|university/i]
function catalogueLiterals(source) {
  const code = source.replace(/\/\*[\s\S]*?\*\//g, '').split('\n').map((l) => l.replace(/(^|[^:"'\\])\/\/.*$/, '$1')).join('\n')
    .replace(/"(?:english|aer|intakes|fees|all|input)\.[a-z_.]+"/g, '""').replace(/export const FIELDS = [^\n]*/, '')
  return FORBIDDEN.filter((w) => w.test(code)).map(String)
}
test('C0: no catalogue value in the operation (RULE 0 §5 and §7); it fetches nothing, reads no secret and writes nothing; a planted literal is caught', () => {
  for (const f of ['op-band-ladder.ts', 'op-entry-cells.ts']) {
    const src = fs.readFileSync(`${OPS}/${f}`, 'utf8')
    expect(catalogueLiterals(src), f).toEqual([])
    expect(src, f).not.toMatch(/\bfetch\(|Deno\.|process\.env|writeFile|XMLHttpRequest|WebSocket/)
  }
  expect(catalogueLiterals('const planted = ["listening"];\n')).toEqual([String(FORBIDDEN[0])])
  expect(catalogueLiterals('const planted = "ielts";\n')).toEqual([String(FORBIDDEN[1])])
})

test('pinned runner: the case set is checked whole first; dispatched answers decide; today\'s readers agree or the difference is classified; an unclassified difference or a refusal fails', async () => {
  const cases = CASES.map(([id, text, type, field]) => ({ evidence_id: id, text, content_type: type, field, keys: field === 'aer' ? AER : RULES }))
  const set = caseSet(cases)
  expect(set.ok).toBe(true)
  const ok = await runLedger(cases, { O, T, pinned: set.digest })
  expect(ok.status).toBe(0)
  expect(ok.rows).toHaveLength(CASES.length)
  const classified = { 'every-band': 'two_cell_row_today_unread', 'out-of-range': 'range_refused_here_held_downstream_today', 'non-academic': 'pattern_refused_here_held_downstream_today' }
  for (const row of ok.rows) {
    expect(Object.keys(row)).toEqual(expect.arrayContaining(['op', 'evidence_id', 'sha256', 'baseline_reader', 'baseline_output_digest', 'c1_output_digest', 'equal', 'class', 'note']))
    expect(row, row.evidence_id).toMatchObject({ backed: true, resliced: true })
    if (classified[row.evidence_id]) expect(row).toMatchObject({ equal: false, class: 'b', note: classified[row.evidence_id] })
    else expect(row, row.evidence_id).toMatchObject({ equal: true, class: null, note: null })
  }
  // the readers were really compared: rows and board cells
  expect(ok.rows.find((r) => r.evidence_id === 'ladder-html').rows_compared).toBe(2)
  expect(ok.rows.find((r) => r.evidence_id === 'boards-html').rows_compared).toBe(9)
  expect((await runLedger(cases, { O, T, pinned: 'not-the-set' })).status).toBe(2)
  expect((await runLedger([...cases, cases[0]], { O, T })).status).toBe(2)
  expect((await runLedger([{ evidence_id: 'x', text: 'y' }], { O, T })).status).toBe(2)
  const refused = await runLedger([{ ...cases[0], content_type: 'application/pdf' }], { O, T })
  expect(refused.status).toBe(1)
  expect(refused.rows[0]).toMatchObject({ equal: false, note: 'CONTENT_TYPE_UNSUPPORTED' })
  // the database function's own answer, passed by S1-Build, decides; one that disagrees and is not a classified kind fails
  const given = await runLedger([{ ...cases[0], today_rows: { 't0:1': { overall: 7, min_each: null, bands: BANDS(6) } } }], { O, T })
  expect(given.status).toBe(1)
  expect(given.rows[0].note).toBe('unclassified difference at t0:1')
  const boardOff = await runLedger([cases.find((c) => c.evidence_id === 'boards-html')], { O, T: { ...T, entryCellMinimum: (x) => (T.entryCellMinimum(x) ? { ...T.entryCellMinimum(x), value: -1 } : null) } })
  expect(boardOff.status).toBe(1)
  // a board cell difference names its shape (which parts differ, or which reader alone has the cell), never a value (release 185 §1)
  expect(boardOff.rows[0].note).toMatch(/^unclassified difference at t\d+:\d+:\d+\[value\]/)
  expect(boardOff.rows[0].note).not.toMatch(/-1/)
})

test('the image carries the operation and its import of entry-cells.ts beside the others; every operation file op-index reaches is on the copy list', () => {
  const docker = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')
  expect(fs.readFileSync(`${OPS}/op-index.ts`, 'utf8')).toContain('import * as ladder from "./op-band-ladder.ts";')
  const seen = new Set(), todo = ['op-index.ts']
  while (todo.length) {
    const f = todo.pop()
    if (seen.has(f)) continue
    seen.add(f)
    for (const m of fs.readFileSync(`${OPS}/${f}`, 'utf8').matchAll(/from "\.\/(op-[a-z-]+\.ts)"/g)) todo.push(m[1])
  }
  for (const f of ['op-band-ladder.ts', 'op-entry-cells.ts', 'op-table.ts', 'op-pg-regex.ts']) expect([...seen]).toContain(f)
  for (const f of seen) expect(docker, f).toContain(`container/ops/${f}`)
  // the shared reader it imports is already copied byte for byte (s1590), and the specs build the same layout
  expect(docker).toMatch(/COPY [^\n]*supabase\/functions\/coverage-sweep\/entry-cells\.ts[^\n]*\.\/reader\//)
  expect(fs.readFileSync(`${OPS}/op-entry-cells.ts`, 'utf8')).toContain('from "./entry-cells.ts"')
})

// Guards: C1 BL1 and BL2 (S3-Build QA 21 Dec 2026 03:27, adopted): two columns of one role with different values refuse that test's row as AMBIGUOUS with
// both spans, in either order, for the overall and for a band; a heading that matches two distinct roles names neither; an unrelated valid test is kept
test('QA 03:27: conflicting values for one role refuse the row with both spans in both orders; a two-role heading is never chosen lexically', async () => {
  const table = (head, rows) => `<table><tr>${head.map((h) => `<th>${h}</th>`).join('')}</tr>${rows.map((r) => `<tr>${r.map((c) => `<td>${c}</td>`).join('')}</tr>`).join('')}</table>`
  const run = (head, rows, keys = RULES) => answer(req(`<html><body>${table(head, rows)}</body></html>`, keys))
  for (const [head, a, b] of [[['Test', 'Overall', 'Total'], '6.5', '7.5'], [['Test', 'Overall', 'Total'], '7.5', '6.5'], [['Test', 'Total', 'Overall'], '6.5', '7.5']]) {
    const r = await run(head, [['Alpha Test', a, b], ['Beta Test', '65', '65']])
    expect(r.result.ladders.map((l) => [l.test, l.overall]), head.join()).toEqual([['Beta Test', 65]])
    const x = r.result.refusals.find((z) => z.test === 'Alpha Test')
    expect(x).toMatchObject({ reason: 'AMBIGUOUS', role: 'overall' })
    expect(x.spans.map((id) => r.spans.find((s) => s.id === id)?.text)).toEqual([a, b])
  }
  // the same for a band: two Reading columns that differ
  const keys = { ...RULES, 'english.observation_table_headers': [...RULES['english.observation_table_headers'], 'reading=^reading score$'] }
  for (const [a, b] of [['6.0', '6.5'], ['6.5', '6.0']]) {
    const r = await run(['Test', 'Overall', 'Reading', 'Reading score'], [['Alpha Test', '7.0', a, b], ['Beta Test', '65', '58', '58']], keys)
    expect(r.result.refusals.find((z) => z.test === 'Alpha Test')).toMatchObject({ reason: 'AMBIGUOUS', role: 'reading' })
    expect(r.result.ladders.map((l) => [l.test, l.overall, l.bands.reading])).toEqual([['Beta Test', 65, 58]])
  }
  // equal values in two columns of one role are no conflict
  expect((await run(['Test', 'Overall', 'Total'], [['Alpha Test', '6.5', '6.5']])).result.ladders.map((l) => l.overall)).toEqual([6.5])
  // a heading matching two distinct roles: its cells refuse the row (both roles named), never the lexically first role
  const two = { ...RULES, 'english.observation_table_headers': [...RULES['english.observation_table_headers'], 'writing=^overall$'] }
  const t = await run(['Test', 'Overall', 'Reading'], [['Alpha Test', '6.5', '6.0']], two)
  expect(t.result.ladders).toEqual([])
  expect(t.result.refusals).toEqual([expect.objectContaining({ reason: 'AMBIGUOUS', test: 'Alpha Test', roles: ['overall', 'writing'] })])
})

// Guards: TB1, BL4 and UI-28 (S3-Build QA 21 Dec 2026 07:31): only a cell's real rowspan or colspan carries it into another board's column.
// data-colspan, data-rowspan or "colspan=2" inside a title never fill the empty Nepal cell; GCE and NCUK stay separate boards; a second row is read on
// its own. A real colspan does carry the cell, with its source coordinates (positive control).
test('QA 07:31: an empty board cell stays empty unless a real span covers it; board names, values and cell spans exact', async () => {
  const head = '<tr><th>Group</th><th>India</th><th>Nepal</th><th>GCE</th><th>NCUK</th></tr>'
  const g4 = '<tr><td>Group 4</td><td>70%</td><td>65%</td><td>80%</td><td>72%</td></tr>'
  const page = (g3) => `<html><body><h2>Entry</h2><table>${head}<tr><td>Group 3</td>${g3}<td>75%</td><td>71%</td></tr>${g4}</table></body></html>`
  const boards = async (html) => { const a = await answer(req(html, AER, { field: 'aer' })); expect(a.ok).toBe(true); return a }
  const view = (a) => a.result.boards.map((x) => [x.row_label, x.board_as_printed, x.value, x.span])
  const want = [['Group 3', 'India', 88, 't0.r1.c1'], ['Group 3', 'GCE', 75, 't0.r1.c3'], ['Group 3', 'NCUK', 71, 't0.r1.c4'],
    ['Group 4', 'India', 70, 't0.r2.c1'], ['Group 4', 'Nepal', 65, 't0.r2.c2'], ['Group 4', 'GCE', 80, 't0.r2.c3'], ['Group 4', 'NCUK', 72, 't0.r2.c4']]
  for (const fake of ['<td data-colspan="2">88%</td><td></td>', '<td title="colspan=2">88%</td><td></td>', '<td data-rowspan="2" title="x > colspan=2">88%</td><td></td>']) {
    const a = await boards(page(fake))
    expect(view(a), fake).toEqual(want)
    expect(view(a), fake).toEqual(view(await boards(page('<td>88%</td><td></td>'))))
    expect(a.spans.filter((s) => s.source), fake).toEqual([])
  }
  // a real colspan covers Nepal and names its source cell
  const real = await boards(page('<td colspan="2">88%</td>'))
  expect(view(real).filter((x) => x[0] === 'Group 3')).toEqual([['Group 3', 'India', 88, 't0.r1.c1'], ['Group 3', 'Nepal', 88, 't0.r1.c2'], ['Group 3', 'GCE', 75, 't0.r1.c3'], ['Group 3', 'NCUK', 71, 't0.r1.c4']])
  expect(real.spans.find((s) => s.id === 't0.r1.c2').source).toEqual({ row: 1, col: 1 })
})

// Guards: BL4 and release 95 §5 (S3-Build QA 21 Dec 2026 07:31, AE-9): a bare number in a board column is read only when the university's configured
// minimum patterns name that form (configuration, never code): without such a rule it is omitted (a gap), with one it is read with its cell span; the
// empty Nepal cell stays empty and GCE and NCUK stay separate either way. The rule value here is a test value, not a catalogue value.
test('QA 07:31: a bare board-column number needs a configured minimum pattern; an empty cell never gets one', async () => {
  const html = '<html><body><table><tr><th>Group</th><th>CBSE</th><th>Nepal</th><th>GCE</th><th>NCUK</th></tr><tr><td>Group 3</td><td>16</td><td></td><td>75%</td><td>71%</td></tr></table></body></html>'
  const view = (a) => a.result.boards.map((x) => [x.board_as_printed, x.value, x.scale, x.span])
  const without = await answer(req(html, AER, { field: 'aer' }))
  expect(view(without)).toEqual([['GCE', 75, 'percentage', 't0.r1.c3'], ['NCUK', 71, 'percentage', 't0.r1.c4']])
  const configured = { ...AER, 'aer.minimum_patterns': [...AER['aer.minimum_patterns'], 'aggregate=^\\s*(\\d{1,2})\\s*$'] }
  const withRule = await answer(req(html, configured, { field: 'aer' }))
  expect(view(withRule)).toEqual([['CBSE', 16, 'aggregate', 't0.r1.c1'], ['GCE', 75, 'percentage', 't0.r1.c3'], ['NCUK', 71, 'percentage', 't0.r1.c4']])
  expect(withRule.unbacked_values).toEqual([])
})
