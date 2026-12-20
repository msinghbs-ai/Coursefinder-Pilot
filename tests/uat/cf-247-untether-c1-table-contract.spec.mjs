// Guards: UNTETHER-01 C1 (COORD-S1 UI-6 B order 3, release 57 column-role map, release 60 offshore deadline column) operation 3: the container's table operation names columns only by all.table_column_roles, chooses one table (block-bound by an anchor, or the only one with the roles; never the first of equals), keeps merged, repeated and hidden cells as specified, gives every header and data cell its own span, binds the signed answer to the exact request, and reads HTML grids exactly as today's htmlTableGrid
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { S3_TABLE, TERM_BLOCKS_MD, OFFSHORE_ROLES, generateHtml } from '../../cloudflare/reader-burst/test/c1/table-corpus.mjs'

const OPS = 'cloudflare/reader-burst/container/ops'
const KEY = 'test-only-signing-key'
const BUILD = 'test-build-0003'
let O, today
test.beforeAll(async () => {
  O = await loadOps()
  const t = mkdtempSync(join(tmpdir(), 'c1-table-baseline-'))
  execFileSync(resolve('node_modules/.bin/esbuild'), [resolve('supabase/functions/coverage-sweep/entry-html-table.ts'), '--bundle', '--format=esm', '--platform=neutral', `--outfile=${join(t, 'grid.mjs')}`], { stdio: 'pipe' })
  today = await import(join(t, 'grid.mjs'))
})
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const hmac = (m) => crypto.createHmac('sha256', KEY).update(m).digest('hex')
function req({ html, md, roles, required, anchor, row_labels, label_role, peers, block_end, field = 'intakes', id = 'x' }) {
  const text = html ?? md
  const rules = { field, keys: { 'all.table_column_roles': roles } }
  return { op: 'table', op_version: 1, job_id: 'job-1', item_id: 'item-' + id, evidence: { evidence_id: 'ev-' + id, sha256: sha(text), content_type: html ? 'text/html' : 'text/markdown', text },
    rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: { identity: 'scope-' + id, required_roles: required, ...(anchor ? { anchor } : {}), ...(peers ? { peers } : {}), ...(block_end ? { block_end } : {}), ...(row_labels ? { row_labels, label_role } : {}) } }
}
const answer = async (r) => O.contract.sign(await O.ops.runOp(r, { build: BUILD, maxBytes: 1 << 20, maxPages: 1 }), KEY)
const verified = (a) => { const { signature, ...rest } = a; return signature === hmac('ss-reader-op-result-v1\n' + O.contract.canonicalJson(rest)) }
const byRole = (a, role) => a.result.rows.map((row) => row.find((c) => c.role === role)?.text)

// ---- S3-Build QA-1 C1 draft (registerC1), table case, adopted as written ------------------------------------------------------------------------------
const cases = [['table', 'reordered-columns', [['A', 12], ['B', 24]], 'two-equal-tables']]
const PINNED = {
  'reordered-columns': { spans: [
    { id: 't0.h0', kind: 'cell', stream: 'table', table: 't0', row: 0, col: 0, text: 'Value' }, { id: 't0.h1', kind: 'cell', stream: 'table', table: 't0', row: 0, col: 1, text: 'Name' },
    { id: 't0.r1c0', kind: 'cell', stream: 'table', table: 't0', row: 1, col: 0, text: '12' }, { id: 't0.r1c1', kind: 'cell', stream: 'table', table: 't0', row: 1, col: 1, text: 'A' },
    { id: 't0.r2c0', kind: 'cell', stream: 'table', table: 't0', row: 2, col: 0, text: '24' }, { id: 't0.r2c1', kind: 'cell', stream: 'table', table: 't0', row: 2, col: 1, text: 'B' }] },
  'two-equal-tables': { spans: [], negativeOracle: { values: [], refusals: [['table', 'AMBIGUOUS']] } },
}
async function runPinned(op, fixture) {
  const f = S3_TABLE[fixture]
  const sideEffects = [], realFetch = globalThis.fetch, realWrite = fs.writeFileSync
  globalThis.fetch = (...a) => { sideEffects.push(['fetch', String(a[0])]); throw Error('no network') }
  fs.writeFileSync = (...a) => { sideEffects.push(['write', String(a[0])]); throw Error('no writes') }
  try {
    const mk = (over = {}) => req({ html: f.html, roles: f.roles, required: f.required, id: fixture, ...over })
    const r = mk(), a = await answer(r)
    const signedBytes = Buffer.from(O.contract.canonicalJson(a)), replayBytes = Buffer.from(O.contract.canonicalJson(await answer(r)))
    const pinnedBinding = { op, evidenceDigest: r.evidence.sha256, ruleDigest: r.rule_digest, build: BUILD }
    const actualBinding = { op: a.op, evidenceDigest: a.evidence_sha256, ruleDigest: a.rule_digest, build: a.build }
    const probes = []
    { const x = mk(); x.evidence.text = x.evidence.text.replace('12', '13'); if ((await answer(x)).refusal === 'EVIDENCE_HASH_MISMATCH') probes.push('changed-evidence') }
    { const x = mk(); x.rules.keys['all.table_column_roles'] = { '^Name$': 'value' }; if ((await answer(x)).refusal === 'RULE_DIGEST_MISMATCH') probes.push('changed-rules') }
    { const m = structuredClone(a); m.result.hold = m.result.hold ? null : 'AMBIGUOUS'; if (!verified(m)) probes.push('changed-result') }
    { const m = structuredClone(a); m.spans = m.spans.length ? m.spans.map((s) => ({ ...s, col: s.col + 1 })) : [{ id: 'x', kind: 'cell', row: 0, col: 0, text: '' }]; if (!verified(m)) probes.push('changed-span') }
    { const m = structuredClone(a); m.build = 'another-build'; if (!verified(m) && m.build !== pinnedBinding.build) probes.push('wrong-build') }
    { const x = mk(); x.rules.keys['all.not_a_registered_key'] = ['x']; x.rule_digest = sha(O.contract.canonicalJson(x.rules)); if ((await answer(x)).refusal === 'RULE_KEY_UNKNOWN') probes.push('unknown-key') }
    { const x = mk(); delete x.rules.keys['all.table_column_roles']; x.rule_digest = sha(O.contract.canonicalJson(x.rules)); if ((await answer(x)).refusal === 'RULE_KEY_MISSING') probes.push('missing-key') }
    const invalidInputsAccepted = []
    const redigest = (x) => { x.rule_digest = sha(O.contract.canonicalJson(x.rules)) }
    for (const [name, mutate] of [['op-version', (x) => { x.op_version = 2 }], ['content-type', (x) => { x.evidence.content_type = 'application/pdf' }],
      ['roles-not-a-map', (x) => { x.rules.keys['all.table_column_roles'] = ['^Name$']; redigest(x) }], ['bad-pattern', (x) => { x.rules.keys['all.table_column_roles'] = { '(': 'label' }; redigest(x) }],
      ['empty-role', (x) => { x.rules.keys['all.table_column_roles'] = { '^Name$': ' ' }; redigest(x) }], ['no-required-roles', (x) => { x.input.required_roles = [] }],
      ['no-identity', (x) => { delete x.input.identity }], ['no-item', (x) => { delete x.item_id }], ['wrong-field', (x) => { x.rules.field = 'website'; redigest(x) }]]) {
      const x = mk(); mutate(x)
      const y = await answer(x)
      if (y.ok && y.result?.hold === null) invalidInputsAccepted.push(name)
    }
    const grid = (O.table.htmlTables(f.html).find((t) => t.id === a.result?.table))
    const cells = grid ? [grid.header, ...grid.rows] : []
    return { pinnedBinding, actualBinding, signedBytes, replayBytes, signatureVerified: verified(a), sideEffects, probes, invalidInputsAccepted,
      pinnedSpans: PINNED[fixture].spans, actualSpans: a.spans ?? [],
      unbackedValues: [...(a.unbacked_values ?? []), ...(a.spans ?? []).filter((s) => cells[s.row]?.[s.col]?.text !== s.text).map((s) => s.id)],
      values: a.result?.hold === null ? a.result.rows.map((row) => [row.find((c) => c.role === 'label').text, Number(row.find((c) => c.role === 'value').text)]) : [],
      refusals: a.result?.hold ? [['table', a.result.hold]] : [],
      negativeOracle: PINNED[fixture].negativeOracle ?? { values: [], refusals: [] } }
  } finally { globalThis.fetch = realFetch; fs.writeFileSync = realWrite }
}
function registerC1(test, expect, runPinned) {
  for (const [op, good, expected, negative] of cases) {
    test(op + ' preserves binding and refuses unsupported values', async () => {
      for (const name of [good, negative]) {
        const x = await runPinned(op, name)
        expect(x.pinnedBinding.op).toBe(op)
        expect(x.pinnedBinding.evidenceDigest).toBeTruthy()
        expect(x.pinnedBinding.ruleDigest).toBeTruthy()
        expect(x.pinnedBinding.build).toBeTruthy()
        expect(x.signedBytes.length).toBeGreaterThan(0)
        if (name === good) expect(x.pinnedSpans.length).toBeGreaterThan(0)
        expect(x.signatureVerified).toBe(true)
        expect(x.actualBinding).toStrictEqual(x.pinnedBinding)
        expect(x.actualSpans).toStrictEqual(x.pinnedSpans)
        expect(x.unbackedValues).toEqual([])
        expect(x.sideEffects).toEqual([])
        expect(x.replayBytes).toStrictEqual(x.signedBytes)
        expect(x.probes).toStrictEqual(['changed-evidence', 'changed-rules', 'changed-result', 'changed-span', 'wrong-build', 'unknown-key', 'missing-key'])
        expect(x.invalidInputsAccepted).toEqual([])
        expect(x.values).toStrictEqual(name === good ? expected : x.negativeOracle.values)
        expect(x.refusals).toStrictEqual(name === good ? [] : x.negativeOracle.refusals)
      }
    })
  }
}
registerC1(test, expect, runPinned)

// ---- release 60: an offshore column read by configuration, block by block -------------------------------------------------------------------------
const anchors = ['- Term A 2027 application and offer key dates', '- **Term B 2027 application and offer key dates**', '- **Term C 2027 application and offer key dates**']
test('release 60: each term block\'s own table gives its offshore column as role "deadline"; the onshore column carries no role and is never read as one', async () => {
  const want = [['Sunday, 15 November 2026', 'Monday, 15 February 2027'], ['Thursday, 25 February 2027', 'Monday, 31 May 2027'], ['Thursday, 10 June 2027', 'Monday, 13 September 2027']]
  const lines = TERM_BLOCKS_MD.split('\n')
  for (const [i, anchor] of anchors.entries()) {
    const a = await answer(req({ md: TERM_BLOCKS_MD, roles: OFFSHORE_ROLES, required: ['label', 'deadline'], anchor, peers: anchors, row_labels: ['Application closing date', 'Term start'], label_role: 'label', id: 'b' + i }))
    expect(a.result.hold).toBeNull()
    expect(a.result.table).toBe('t' + i)
    expect(byRole(a, 'deadline')).toEqual(want[i])
    expect(a.result.header.map((h) => [h.text, h.role])).toEqual([['Key dates', 'label'], ['Offshore', 'deadline'], ['Onshore', null]])
    for (const row of a.result.rows) expect(row.filter((c) => c.role === 'deadline').length).toBe(1)
    // every span re-slices from the page's own Markdown line and column
    for (const s of a.spans) {
      if (s.id === 'anchor') { expect(lines[s.row]).toBe(anchor); continue }
      expect(lines[s.row].split('|').slice(1, -1).map((x) => x.replace(/\*\*/g, '').trim())[s.col]).toBe(s.text)
    }
    expect(a.unbacked_values).toEqual([])
  }
})
// ---- S3-Build QA-1 11:14: a deadline belongs to its own block and column (draft adopted as written, then extended) ---------------------------------
// Guards: UI-6 B C1 table, release 60, a deadline belongs to its own block and column
for (const [name, md] of [
  ['missing B table', TERM_BLOCKS_MD.split('\n').filter((_, i) => i < 11 || i > 14).join('\n')],
  ['short B row', TERM_BLOCKS_MD.replace('Thursday, 25 February 2027 | ', '')],
]) test(name, async () => {
  const a = await answer(req({ md, roles: OFFSHORE_ROLES, required: ['label', 'deadline'],
    anchor: anchors[1], peers: anchors, row_labels: ['Application closing date'], label_role: 'label' }))
  expect(a.result.hold).toEqual(expect.any(String))
  expect(a.result.rows).toEqual([])
})
const termHtml = (blocks) => '<html><body>' + blocks.map(([h, table]) => `<p>${h}</p>${table ?? ''}`).join('') + '</body></html>'
const htmlTable = (rows) => '<table><tr><th>Key dates</th><th>Offshore</th><th>Onshore</th></tr>' + rows.map((r) => '<tr>' + r.map((c) => `<td>${c}</td>`).join('') + '</tr>').join('') + '</table>'
const HTML_PEERS = ['Term A 2027 application and offer key dates', 'Term B 2027 application and offer key dates', 'Term C 2027 application and offer key dates']
const HTML_ROWS = [[['Application closing date', 'Sunday, 15 November 2026', 'Thursday, 14 January 2027']], [['Application closing date', 'Thursday, 25 February 2027', 'Thursday, 29 April 2027']],
  [['Application closing date', 'Thursday, 10 June 2027', 'Thursday, 12 August 2027']]]
test('QA-1 11:14: with its peer headings the block ends at the next peer: a missing B table or a short B row holds in Markdown and HTML; B, A and C stay correct', async () => {
  const q = { roles: OFFSHORE_ROLES, required: ['label', 'deadline'], row_labels: ['Application closing date'], label_role: 'label' }
  const deadline = (a) => a.result.rows[0]?.find((c) => c.role === 'deadline')?.text
  // Markdown: the controls, then B's table gone (the next table is C's: never read), then B's offshore cell gone (the onshore date never shifts)
  for (const [i, want] of [[0, 'Sunday, 15 November 2026'], [1, 'Thursday, 25 February 2027'], [2, 'Thursday, 10 June 2027']]) {
    const a = await answer(req({ ...q, md: TERM_BLOCKS_MD, anchor: anchors[i], peers: anchors }))
    expect([a.result.hold, deadline(a)]).toEqual([null, want])
  }
  const noB = await answer(req({ ...q, md: TERM_BLOCKS_MD.split('\n').filter((_, i) => i < 11 || i > 14).join('\n'), anchor: anchors[1], peers: anchors }))
  expect(noB.result).toMatchObject({ hold: 'NO_TABLE_IN_BLOCK', rows: [] })
  const shortB = await answer(req({ ...q, md: TERM_BLOCKS_MD.replace('Thursday, 25 February 2027 | ', ''), anchor: anchors[1], peers: anchors }))
  expect(shortB.result).toMatchObject({ hold: 'ROW_WIDTH_NOT_HEADER_WIDTH', rows: [] })
  // an explicitly empty offshore cell stays in place: the row keeps its width and the deadline is the empty cell, never the onshore date
  const emptyB = await answer(req({ ...q, md: TERM_BLOCKS_MD.replace('Thursday, 25 February 2027', ''), anchor: anchors[1], peers: anchors }))
  expect([emptyB.result.hold, deadline(emptyB)]).toEqual([null, ''])
  // HTML: sibling headings, the same three cases, and a three-column header over two cells
  const full = termHtml(HTML_PEERS.map((h, i) => [h, htmlTable(HTML_ROWS[i])]))
  for (const [i, want] of [[0, 'Sunday, 15 November 2026'], [1, 'Thursday, 25 February 2027'], [2, 'Thursday, 10 June 2027']]) {
    const a = await answer(req({ ...q, html: full, anchor: HTML_PEERS[i], peers: HTML_PEERS }))
    expect([a.result.hold, deadline(a)]).toEqual([null, want])
  }
  const htmlNoB = termHtml([[HTML_PEERS[0], htmlTable(HTML_ROWS[0])], [HTML_PEERS[1], null], [HTML_PEERS[2], htmlTable(HTML_ROWS[2])]])
  expect((await answer(req({ ...q, html: htmlNoB, anchor: HTML_PEERS[1], peers: HTML_PEERS }))).result).toMatchObject({ hold: 'NO_TABLE_IN_BLOCK', rows: [] })
  const htmlShort = termHtml([[HTML_PEERS[0], htmlTable(HTML_ROWS[0])], [HTML_PEERS[1], htmlTable([['Application closing date', 'Thursday, 29 April 2027']])], [HTML_PEERS[2], htmlTable(HTML_ROWS[2])]])
  expect((await answer(req({ ...q, html: htmlShort, anchor: HTML_PEERS[1], peers: HTML_PEERS }))).result).toMatchObject({ hold: 'ROW_WIDTH_NOT_HEADER_WIDTH', rows: [] })
})
test('QA-1 11:14, release 82: an anchored block must be proved: no peers or end is refused; an anchor not among the peers, a peer printed twice or out of order, or an end before the anchor all hold', async () => {
  const q = { md: TERM_BLOCKS_MD, roles: OFFSHORE_ROLES, required: ['label', 'deadline'], anchor: anchors[1] }
  // COORD-S1 release 82 §3: the request itself must carry the bound; an anchored request with neither peers nor an end is refused before reading
  expect(await answer(req(q))).toMatchObject({ ok: false, refusal: 'REQUEST_IDENTITY_MISSING', detail: 'an anchored table needs peers or block_end' })
  expect((await answer(req({ ...q, peers: [anchors[0], anchors[2]] }))).result.hold).toBe('ANCHOR_NOT_A_PEER')
  expect((await answer(req({ ...q, peers: [anchors[0], anchors[2], anchors[1]] }))).result.hold).toBe('PEERS_OUT_OF_ORDER')
  expect((await answer(req({ ...q, peers: [...anchors, '- Term D 2027 application and offer key dates'] }))).result).toMatchObject({ hold: 'PEER_NOT_PRINTED' })
  expect((await answer(req({ ...q, md: TERM_BLOCKS_MD.replace('# Example key dates', anchors[2]), peers: anchors }))).result.hold).toBe('PEER_NOT_UNIQUE')
  expect((await answer(req({ ...q, block_end: anchors[0] }))).result.hold).toBe('BLOCK_END_BEFORE_ANCHOR')
  // a verified end handed in with the request works like the next peer
  const a = await answer(req({ ...q, block_end: anchors[2], row_labels: ['Application closing date'], label_role: 'label' }))
  expect(a.result.rows[0].find((c) => c.role === 'deadline').text).toBe('Thursday, 25 February 2027')
  expect((await answer(req({ ...q, md: TERM_BLOCKS_MD.split('\n').filter((_, i) => i < 11 || i > 14).join('\n'), block_end: anchors[2] }))).result.hold).toBe('NO_TABLE_IN_BLOCK')
})
test('release 60: without an anchor the three equal tables are AMBIGUOUS, never "the first"; an anchor printed twice, a row label printed twice, a missing or doubled offshore column all hold', async () => {
  const base = { md: TERM_BLOCKS_MD, roles: OFFSHORE_ROLES, required: ['label', 'deadline'], peers: anchors }
  expect((await answer(req(base))).result).toMatchObject({ hold: 'AMBIGUOUS', rows: [], candidates: ['t0', 't1', 't2'] })
  const twice = TERM_BLOCKS_MD.replace('- **Term C 2027 application and offer key dates**', anchors[1])
  expect((await answer(req({ ...base, md: twice, anchor: anchors[1] }))).result.hold).toBe('ANCHOR_NOT_UNIQUE')
  const dupRow = TERM_BLOCKS_MD.replace('| Term start | Monday, 31 May 2027 | Monday, 31 May 2027 |', '| Application closing date | Friday, 26 February 2027 | Friday, 30 April 2027 |')
  expect((await answer(req({ ...base, md: dupRow, anchor: anchors[1], row_labels: ['Application closing date'], label_role: 'label' }))).result).toMatchObject({ hold: 'ROW_LABEL_NOT_UNIQUE' })
  const noOffshore = TERM_BLOCKS_MD.replace('| Key dates | Offshore | Onshore |\n| --- | --- | --- |\n| Application closing date | Thursday, 25 February', '| Key dates | Overseas | Onshore |\n| --- | --- | --- |\n| Application closing date | Thursday, 25 February')
  expect((await answer(req({ ...base, md: noOffshore, anchor: anchors[1] }))).result).toMatchObject({ hold: 'NEAREST_TABLE_LACKS_ROLES', detail: 'role deadline missing' })
  const doubled = TERM_BLOCKS_MD.replace('| Key dates | Offshore | Onshore |\n| --- | --- | --- |\n| Application closing date | Thursday, 25 February', '| Key dates | Offshore | Offshore |\n| --- | --- | --- |\n| Application closing date | Thursday, 25 February')
  expect((await answer(req({ ...base, md: doubled, anchor: anchors[1] }))).result).toMatchObject({ hold: 'NEAREST_TABLE_LACKS_ROLES', detail: 'role deadline on 2 columns' })
  // a header cell two roles claim is never given either
  const a = await answer(req({ ...base, roles: { ...OFFSHORE_ROLES, 'shore': 'start' }, anchor: anchors[1] }))
  expect(a.result).toMatchObject({ hold: 'NEAREST_TABLE_LACKS_ROLES', detail: 'header cell with two roles' })
})
test('TB1, TB3, TB4: merged cells keep their text and name their source cell; a repeated header row is not data; hidden cells are read and flagged', async () => {
  const html = '<table><tr><th>Name</th><th>Value</th><th>Note</th></tr><tr><td rowspan="2">A</td><td colspan="2">12</td></tr><tr><td>24</td><td>x</td></tr>' +
    '<tr><th>Name</th><th>Value</th><th>Note</th></tr><tr><td hidden>B</td><td style="display:none">36</td><td>y</td></tr></table>'
  const a = await answer(req({ html, roles: { '^Name$': 'label', '^Value$': 'value' }, required: ['label', 'value'] }))
  const cells = a.result.rows.map((r) => r.map((c) => c.text))
  expect(cells).toEqual([['A', '12', '12'], ['A', '24', 'x'], ['B', '36', 'y']])
  const span = (id) => a.spans.find((s) => s.id === id)
  expect(span(a.result.rows[0][2].span).source).toEqual({ row: 1, col: 1 })
  expect(span(a.result.rows[1][0].span).source).toEqual({ row: 1, col: 0 })
  expect([span(a.result.rows[2][0].span).hidden, span(a.result.rows[2][1].span).hidden, span(a.result.rows[2][2].span).hidden]).toEqual([true, true, undefined])
})
test('PC 06:16 binding: another job, item, anchor or scope gives another answer, and verifyFor refuses it crossed', async () => {
  const r = req({ md: TERM_BLOCKS_MD, roles: OFFSHORE_ROLES, required: ['label', 'deadline'], anchor: anchors[0], peers: anchors, id: 'bind' }), a = await answer(r)
  expect(await O.contract.verifyFor(a, r, KEY, BUILD)).toEqual({ ok: true })
  for (const mutate of [(x) => { x.job_id = 'job-2' }, (x) => { x.item_id = 'item-2' }, (x) => { x.input.anchor = anchors[2] }, (x) => { x.input.identity = 'scope-2' }]) {
    const other = structuredClone(r); mutate(other)
    expect((await O.contract.verifyFor(a, other, KEY)).ok).toBe(false)
  }
})
test('C0: no header word, role name, label or language in the operation code; a planted one is caught', () => {
  const FORBIDDEN = [/offshore/i, /onshore/i, /deadline/i, /closing/i, /\bterm\b/i, /semester/i, /january|february|march|april|june|july|august|september|october|november|december/i, /international/i]
  const scan = (src) => { const code = src.replace(/\/\*[\s\S]*?\*\//g, '').split('\n').map((l) => l.replace(/(^|[^:"'\\])\/\/.*$/, '$1')).join('\n').replace(/"(?:all)\.[a-z_.]+"/g, '""'); return FORBIDDEN.filter((w) => w.test(code)).map(String) }
  expect(scan(fs.readFileSync(`${OPS}/op-table.ts`, 'utf8'))).toEqual([])
  expect(scan(fs.readFileSync(`${OPS}/op-table.ts`, 'utf8') + '\nconst planted = "Offshore";\n').length).toBe(1)
  expect(O.ops.OPERATIONS.table.keys.map((k) => [k.key, k.kind])).toEqual([['all.table_column_roles', 'map']])
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toMatch(/container\/ops\/op-table\.ts [^\n]*\.\/reader\/\n/)
})
test('equivalence: every generated HTML table reads as the same grid today\'s htmlTableGrid reads (300 tables, merged, empty, unclosed and hidden cells)', () => {
  const differences = []
  let cellsCompared = 0
  for (const d of generateHtml()) {
    const mine = O.table.htmlTables(d.html)
    const theirs = [...d.html.matchAll(/<table\b[\s\S]*?<\/table>/gi)].map((m) => today.htmlTableGrid(m[0]).grid).filter((g) => g.length)
    const mineText = mine.map((t) => [t.header, ...t.rows].map((r) => r.map((c) => c.text)))
    cellsCompared += mineText.flat(2).length
    if (JSON.stringify(mineText) !== JSON.stringify(theirs)) differences.push({ id: d.id, mine: mineText, today: theirs })
  }
  expect(differences).toEqual([])
  expect(cellsCompared).toBeGreaterThan(1500)
})

// Guards: COORD-S1 release 82 §3: the trusted caller's builders send the registration's period proof with its defined digest, and refuse an anchored
// table request without peer headings or a block end before it is sent
test('release 82: the request builders carry the period proof and the block bound', async () => {
  const src = fs.readFileSync('cloudflare/reader-burst/container/ops/op-request.ts', 'utf8')
  expect(src).toContain('period_proof: { source: "registration", period, digest: await periodProofDigest("registration", identity, schedule.fee_year, period) }')
  expect(src).toContain('throw Error("REQUEST_IDENTITY_MISSING: an anchored table needs peers or block_end")')
  expect(fs.readFileSync('cloudflare/reader-burst/test/c1/pinned-fee-compare.ts', 'utf8')).toContain('input: await feeScheduleInput(registration, schedule) }')
})

// Guards: release 82 §3 and GOLD2 (S3-Build QA 21 Dec 2026 03:27, adopted): the trusted caller's builder makes a period proof only from the
// registration's own nonblank period; omitted, blank or whitespace gives no proof (never a year), and the operation's verifier refuses a year proof there
test('QA 03:27: the fee request builder makes no period proof without a registered period, and each explicit period proves only itself', async () => {
  const t = mkdtempSync(join(tmpdir(), 'c1-request-'))
  execFileSync(resolve('node_modules/.bin/esbuild'), [resolve(`${OPS}/op-request.ts`), '--bundle', '--format=esm', '--platform=neutral', `--outfile=${join(t, 'request.mjs')}`], { stdio: 'pipe' })
  const R = await import(join(t, 'request.mjs'))
  const base = { fee_year: 2027, codes: ['990001A'] }
  for (const schedule of [base, { ...base, fee_period: '' }, { ...base, fee_period: '   ' }, { ...base, fee_period: null }]) {
    const input = await R.feeScheduleInput('reg-split-2', schedule)
    expect(input, JSON.stringify(schedule)).not.toHaveProperty('period_proof')
    const yearProof = { source: 'registration', period: 'year', digest: await O.fee.periodProofDigest('registration', 'reg-split-2', 2027, 'year') }
    expect(await O.fee.verifiedPeriodProof(yearProof, 'reg-split-2', schedule)).toBeNull()
  }
  for (const period of ['year', 'semester']) {
    const input = await R.feeScheduleInput('reg-split-2', { ...base, fee_period: ` ${period} ` })
    expect(input.period_proof).toEqual({ source: 'registration', period, digest: await O.fee.periodProofDigest('registration', 'reg-split-2', 2027, period) })
    expect(await O.fee.verifiedPeriodProof(input.period_proof, 'reg-split-2', { ...base, fee_period: period })).toEqual(input.period_proof)
    expect(await O.fee.verifiedPeriodProof(input.period_proof, 'reg-split-2', { ...base, fee_period: period === 'year' ? 'semester' : 'year' })).toBeNull()
  }
  await expect(R.feeScheduleInput('  ', { ...base, fee_period: 'year' })).rejects.toThrow('REQUEST_IDENTITY_MISSING')
})

// Guards: TB1, BL4 and GOLD2 (S3-Build QA 21 Dec 2026 07:31): a cell spans only by its own rowspan or colspan attribute, read on the cell's start tag
// as the HTML tokeniser reads it; data-colspan, data-rowspan or "colspan=2" printed inside a title carry no cell, and a ">" inside a quoted value never
// ends the tag (its words are never cell text). Real spans keep their source coordinates.
test('QA 07:31: only real rowspan and colspan carry cells; attribute text is never a span or cell text', async () => {
  const roles = { '^Group$': 'label' }
  const grid = (cell3) => `<table><tr><th>Group</th><th>India</th><th>Nepal</th></tr><tr><td>Group 3</td>${cell3}</tr><tr><td>Group 4</td><td>70%</td><td>65%</td></tr></table>`
  const read = async (html) => { const a = await answer(req({ html, roles, required: ['label'], id: 'qa0731' })); expect(a.ok).toBe(true); return a }
  const cells = (a) => a.result.rows.map((r) => r.map((c) => c.text))
  for (const fake of ['<td data-colspan="2">88%</td><td></td>', '<td title="colspan=2">88%</td><td></td>', '<td data-rowspan="2" title="x > colspan=2 rowspan=2">88%</td><td></td>',
    '<td x-colspan=2 data-x="colspan=&quot;2&quot;">88%</td><td></td>']) {
    const a = await read(grid(fake))
    expect(cells(a), fake).toEqual([['Group 3', '88%', ''], ['Group 4', '70%', '65%']])
    expect(a.spans.filter((s) => s.source), fake).toEqual([])
    // the same grid with the whole attribute removed reads the same
    expect(cells(await read(grid('<td>88%</td><td></td>'))), fake).toEqual(cells(a))
  }
  // positive controls: a real colspan (quoted, unquoted, upper case) carries the cell across with its source; a real rowspan carries it down
  for (const real of ['<td colspan="2">88%</td>', '<td COLSPAN=2 title="x > y">88%</td>', "<td data-colspan='9' colspan='2'>88%</td>"]) {
    const a = await read(grid(real))
    expect(cells(a), real).toEqual([['Group 3', '88%', '88%'], ['Group 4', '70%', '65%']])
    expect(a.spans.find((s) => s.id === a.result.rows[0][2].span).source, real).toEqual({ row: 1, col: 1 })
  }
  const down = await read('<table><tr><th>Group</th><th>India</th><th>Nepal</th></tr><tr><td>Group 3</td><td rowspan="2">88%</td><td></td></tr><tr><td>Group 4</td><td>65%</td></tr></table>')
  expect(cells(down)).toEqual([['Group 3', '88%', ''], ['Group 4', '88%', '65%']])
  expect(down.spans.find((s) => s.id === down.result.rows[1][1].span).source).toEqual({ row: 1, col: 1 })
  // a ">" inside a quoted value: the cell is the printed words only, never the attribute's
  const q = await read(grid('<td title="x > Z$99,000 per year">88%</td><td><span title=\'<td>99%</td>\'>60%</span></td>'))
  expect(cells(q)).toEqual([['Group 3', '88%', '60%'], ['Group 4', '70%', '65%']])
  // a hidden flag is the cell's own attribute only
  const h = await read(grid('<td data-hidden="1" title="hidden">88%</td><td hidden>60%</td>'))
  expect([h.result.rows[0][1].span, h.result.rows[0][2].span].map((id) => h.spans.find((s) => s.id === id).hidden)).toEqual([undefined, true])
})
test('QA 07:31: the tag boundary (op-html.ts) is copied into the image and holds no catalogue value', () => {
  expect(fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')).toMatch(/container\/ops\/op-html\.ts [^\n]*\.\/reader\/\n/)
  expect(fs.readFileSync(`${OPS}/op-table.ts`, 'utf8')).toContain('from "./op-html.ts";')
  const src = fs.readFileSync(`${OPS}/op-html.ts`, 'utf8').replace(/\/\/.*$/gm, '')
  expect(src).not.toMatch(/import /)
  expect(src).not.toMatch(/\$\s?\d|\b(19|20)\d\d\b|university|cricos|semester|tuition/i)
})
