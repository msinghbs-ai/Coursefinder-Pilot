// Guards: CF-247 s2186 (COORD-S1 release 206 §2, §3 and §5, Untether-Equivalence; S1-Acceptance gate C review 1 findings A, B and D): every phase 4 case row that is not a match carries the harness's proof in its stored detail (accordion: the differing sections and one quoted span with its offset; list: the differing items with their note and one quoted item; band ladder: the differing rows and one quoted cell; fee schedule: course code, old amount, new amount and the typed reason, and each unbacked value by kind), database only and bounded; the list harness compares only awards today took from a list item and accepts any C1 item that prints the code with the award's words; the fee operation backs a split-block year proof whose line is printed with cells
import fs from 'node:fs'
import crypto from 'node:crypto'
import { test, expect } from '@playwright/test'
import { loadOps, EQUIVALENCE_RULES, FEES_SCOPED_CODE_PATTERNS, fakePdf } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { loadToday as listToday } from '../../cloudflare/reader-burst/test/c1/list-corpus.mjs'
import * as LIST from '../../cloudflare/reader-burst/test/c1/pinned-list-compare.mjs'
import * as ACC from '../../cloudflare/reader-burst/test/c1/pinned-accordion-compare.mjs'
import * as LADDER from '../../cloudflare/reader-burst/test/c1/pinned-band-ladder-compare.mjs'
import { quoteOf, PROOF_QUOTE_MAX } from '../../cloudflare/reader-burst/test/c1/pinned-manifest.mjs'
import * as E from '../../scripts/untether/equivalence.mjs'
import { storeRow, proofOf } from '../../scripts/untether/publish-run.mjs'

const sha = (s) => crypto.createHash('sha256').update(s).digest('hex')
let O, T
test.beforeAll(async () => { O = await loadOps(); T = await listToday() })

// fixture pages: invented codes and words, no university, address or catalogue value
const FILL = '<p>' + 'Study plan and course information for this page. '.repeat(12) + '</p>'
const TABLE_THEN_LIST = `<html><body><main>${FILL}<table><tr><td>Course name Alpha Programme Award</td><td>ABCD1234</td><td>Units 48</td></tr>
<tr><td>Second listed programme</td><td>EFGH5678</td><td>Units 24</td></tr></table>
<h2>Study plan</h2><ul><li>Research methods ABCD1234 core unit</li><li>Elective project EFGH5678 optional unit</li></ul></main></body></html>`
const TWO_ITEMS = `<html><body><main>${FILL}<h2>Awards</h2><ul><li>Opening item prints IJKL9012 alone</li><li>Merit Scholarship Award IJKL9012 up to 5000 a year</li>
<li>Second Scholarship Award MNOP3456 up to 2000 a year</li></ul></main></body></html>`

async function listRun(html) {
  const rules = { field: 'english', keys: { 'english.band_list_connectors': [], 'all.section_heading_patterns': [] } }
  return O.ops.runOp({ op: 'list', op_version: 1, job_id: 's2186', item_id: 's2186', evidence: { evidence_id: 's2186', sha256: sha(html), content_type: 'text/html', text: html },
    rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: { inline_scope: 'all_blocks' } }, { build: 's2186', maxBytes: 1 << 20, maxPages: 1 })
}

test('§3: an award today took from a table row is not compared with a list item that prints the same code', async () => {
  const blocks = LIST.todayAwardBlocks(T, TABLE_THEN_LIST)
  expect(blocks.get('ABCD1234')).toBe('tr')
  expect(blocks.get('EFGH5678')).toBe('tr')
  const a = await listRun(TABLE_THEN_LIST)
  expect(a.ok).toBe(true)
  const r = LIST.compareAwards(T, { content_type: 'text/html', text: TABLE_THEN_LIST }, a.result.lists)
  expect(r).toEqual({ checked: 0, diffs: [] })  // before release 206 §3 both codes were checked against the study-plan items and differed
})

test('§3: a list award is equal when any C1 item printing its code carries its words, not only the first such item', async () => {
  expect(LIST.todayAwardBlocks(T, TWO_ITEMS).get('MNOP3456')).toBe('li')
  const a = await listRun(TWO_ITEMS)
  const r = LIST.compareAwards(T, { content_type: 'text/html', text: TWO_ITEMS }, a.result.lists)
  expect(r.checked).toBeGreaterThan(0)
  expect(r.diffs.filter((d) => d.code === 'MNOP3456')).toEqual([])
  const src = fs.readFileSync('cloudflare/reader-burst/test/c1/pinned-list-compare.mjs', 'utf8')
  expect(src).toContain("from.get(a.key) !== 'li'")
  expect(src).toContain('printing.some(fits)')
  expect(src).not.toContain('liTexts')
})

test('§2: list, accordion and band ladder proofs count the differences and quote one span of the new reading, bounded', async () => {
  const a = await listRun(TWO_ITEMS)
  const p = LIST.listProof([{ code: 'X', cls: null, why: 'award "x" is not this item\'s words', span: a.result.lists[0].items[1].span }, { code: 'Y', cls: 'a', why: 'nested_item_today_merged' }], a)
  expect(p).toMatchObject({ harness: 'list', differing_items: 2, notes: { award_words: 1, nested: 1 } })
  expect(p.quote.text).toContain('Merit Scholarship Award')
  expect(TWO_ITEMS.slice(p.quote.offset).replace(/<[^>]+>/g, '')).toContain('Merit')
  const long = quoteOf({ id: 's', start: 7, text: 'w'.repeat(PROOF_QUOTE_MAX + 50) })
  expect(long.text.length).toBe(PROOF_QUOTE_MAX); expect(long.truncated).toBe(true); expect(long.offset).toBe(7)
  const acc = ACC.accordionProof({ extra: [{ heading: 'Panel two', heading_span: 'x1h', kind: 'aria', level: 1, children: [] }], kindOf: () => 'aria_panel_today_unread', note: 'aria_panel_today_unread' },
    { spans: [{ id: 'x1h', start: 40, text: 'Panel two' }], unbacked_values: [] })
  expect(acc).toMatchObject({ harness: 'accordion', differing_sections: 1, kinds: { aria_panel_today_unread: 1 }, headings: ['Panel two'], quote: { text: 'Panel two', offset: 40 } })
  const lad = LADDER.ladderProof('english', [{ table: 0, row: 2, note: null }], { spans: [{ id: 't0.r2.c0', row: 2, text: 'Overall' }], unbacked_values: [] })
  expect(lad).toMatchObject({ harness: 'band_ladder.english', differing_rows: 1, places: [{ table: 0, row: 2, note: null }], quote: { text: 'Overall', row: 2 } })
  for (const [f, fn] of [['pinned-accordion-compare.mjs', 'accordionProof(r, a)'], ['pinned-list-compare.mjs', 'listProof(diffs, a)'], ['pinned-band-ladder-compare.mjs', 'ladderProof(c.field, r.diffs, a)']])
    expect(fs.readFileSync(`cloudflare/reader-burst/test/c1/${f}`, 'utf8')).toContain(fn)
})

test('§2 and §5: a fee row carries course code, both amounts, the typed reason and each unbacked value by kind; a match carries none', () => {
  const r = { key: 'k', evidence_id: 'e', registration: 'r', qualifying: false, class: 'UNCLASSIFIED', blocks: ['UNBACKED_VALUES'],
    deltas: [{ code: '000001A', today: 100, c1: 120, class: null }, { code: '000002B', today: 90, c1: null, class: 'EXCLUDED:OTHER_AUDIENCE' }],
    today: { ok: true, rows: [{}, {}] }, answer: { ok: true, rows: [{}], unbacked_values: [{ year_context: 'a\nb' }, { code: '000001A', amount: 120 }] }, diff: [{ path: '$.rows', today: 1, op: 2 }] }
  const row = E.feeRow('p', r, { unregistered: [] })
  expect(row.proof).toEqual({ harness: 'fee_schedule_block', class: 'UNCLASSIFIED', blocks: ['UNBACKED_VALUES'], rows_read: { today: 2, c1: 1 },
    courses: [{ course_code: '000001A', old_amount: 100, new_amount: 120, reason: 'UNCLASSIFIED' }, { course_code: '000002B', old_amount: 90, new_amount: null, reason: 'EXCLUDED:OTHER_AUDIENCE' }],
    unbacked: [{ kind: 'year_proof', lines: 2 }, { kind: 'row', course_code: '000001A', amount: 120 }], helper_paths: ['$.rows'] })
  expect(E.feeRow('p', { ...r, qualifying: true, class: 'EQUAL', blocks: [], deltas: [] }, {}).proof).toBeUndefined()
})

test('§2: the case row carries the proof for every row that is not a match, and the store keeps it bounded in detail only', () => {
  const rows = E.caseRows({ list: { rows: [{ evidence_id: 'e1', equal: true, backed: true, resliced: true, proof: { harness: 'list' } },
    { evidence_id: 'e2', equal: false, backed: true, resliced: true, dispatched: true, proof: { harness: 'list', differing_items: 1, quote: { text: 'q'.repeat(500) } } }] } })
  expect(rows[0].proof).toBeNull()
  const s = storeRow(rows[1])
  expect(s.detail.proof.differing_items).toBe(1)
  expect(s.detail.proof.quote.text.length).toBe(200)
  expect(proofOf({ 'Bad Key': 1, ok: [1, 2], deep: { a: { b: { c: { d: 1 } } } } })).toEqual({ ok: [1, 2], deep: { a: { b: { c: null } } } })
  // the public report and the run log never carry the proof (page text): report rows are built field by field
  const rep = E.report({ list: { rows: [{ evidence_id: 'e2', equal: false, backed: true, resliced: true, dispatched: true, proof: { quote: { text: 'page words' } } }] } },
    { unwired: [], harnesses: {}, unreadable: 0, set: {}, overlay: {} })
  expect(JSON.stringify(rep)).not.toContain('page words')
})

test('§5: a split-block year proof whose audience line is printed with cells re-slices from the heading stream (no unbacked value)', async () => {
  const base = fs.readFileSync('tests/fixtures/fee-split-block/bfa.txt', 'utf8').split('\n').filter(Boolean)
  const keys = { ...EQUIVALENCE_RULES, 'all.cricos_code_patterns': FEES_SCOPED_CODE_PATTERNS,
    'fees.schedule_block_year_patterns': ['\\b{year} (?:Undergraduate|Postgraduate) Tuition Fee Schedule\\b'],
    'fees.schedule_document_audience_patterns': ['^This schedule applies to international [A-Z]+ students'], 'fees.schedule_block_fee_patterns': ['\\b{year} annual tuition fee'] }
  const i = base.findIndex((l) => /^This schedule applies/.test(l))
  expect(i).toBeGreaterThan(0)
  // a link inside the audience sentence is its own text item in the PDF, so the row holds a cell break
  const rows = base.map((l, k) => (k === i ? l.replace(/ refer to /, ' refer to | ') : l))
  expect(rows[i]).toContain(' | ')
  const text = rows.join('\n'), rules = { field: 'fees', keys }
  const a = await O.ops.runOp({ op: 'fee_schedule_block', op_version: 1, job_id: 's2186', item_id: 's2186',
    evidence: { evidence_id: 's2186', sha256: sha(text), content_type: 'application/pdf', bytes_b64: Buffer.from(text).toString('base64') }, rules,
    rule_digest: sha(O.contract.canonicalJson(rules)), input: { identity: 's2186', schedule: { fee_year: 2027, fee_period: 'year' } } },
    { build: 's2186', maxBytes: 1 << 20, maxPages: 10, pdf: async () => fakePdf(rows) })
  expect(a.ok).toBe(true)
  expect(a.unbacked_values).toEqual([])
  const aud = a.spans.find((s) => s.id === 'audience'), yr = a.spans.find((s) => s.id === 'year')
  expect(aud.row).toBe(i); expect(aud.text).toBe(rows[i].trim())
  expect(yr.row).toBeGreaterThanOrEqual(0); expect(yr.text).toBe(rows[yr.row].trim())
  const src = fs.readFileSync('cloudflare/reader-burst/container/ops/op-index.ts', 'utf8')
  expect(src).toContain('const atLine = (want: string) =>')
  expect(src).toContain('if (aud < 0 || head < 0) unbacked.push({ year_context: read.year_context });')  // a line not printed anywhere stays unbacked
})
