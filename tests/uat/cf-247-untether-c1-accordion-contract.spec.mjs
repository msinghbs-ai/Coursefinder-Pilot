// Guards: UNTETHER-01 C1 op 4 accordion (COORD-S1 UI-6 B, UI-21 order 1; C1 spec §4 AC1 to AC3 and §10; AER v2 HTML_ACCORDION, Charter §1; RULE 0 §5)
// the accordion operation: every collapsible section of one stored page (<details> panels open or collapsed, ARIA panels hidden or shown, nested ones
// with their level and parent), with spans that re-slice from the stored page; a section is matched only by its heading, read with the rule keys
// (all.section_heading_patterns, aer.heading_sections); and today's accordion reader (provider-document-structure.ts) gives the same sections or a
// classified difference on the same bytes. No heading, word or pattern of a university is in the operation.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { CASES, HEADING_RULES, loadToday, page, det, aria } from '../../cloudflare/reader-burst/test/c1/accordion-corpus.mjs'
import { runLedger, caseSet, compare } from '../../cloudflare/reader-burst/test/c1/pinned-accordion-compare.mjs'

const OPS = 'cloudflare/reader-burst/container/ops'
const KEY = 'test-only-signing-key'  // the gateway's secret in production; a fixed test value here
let O, T
test.beforeAll(async () => { O = await loadOps(); T = await loadToday() })
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
function req(text, keys = HEADING_RULES, { type = 'text/html', id = 'x', field = 'aer' } = {}) {
  const rules = { field, keys }
  return { op: 'accordion', op_version: 1, job_id: 'job-1', item_id: 'item-' + id, evidence: { evidence_id: 'ev-' + id, sha256: sha(text), content_type: type, text },
    rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: {} }
}
const answer = async (r) => O.contract.sign(await O.ops.runOp(r, { build: 'test-build-0005', maxBytes: 1 << 20, maxPages: 1 }), KEY)
const html = (id) => CASES.find((c) => c[0] === id)[1]
const view = (a) => a.result.sections.map((s) => [s.heading, s.body_text, s.level])
const slice = (text, s) => text.slice(s.start, s.end).replace(/<[^>]+>/g, ' ').replace(/&nbsp;|&#160;/gi, ' ').replace(/&amp;/gi, '&').replace(/\s+/g, ' ').trim()

test('the operation is registered for the fields that read sections, with its closed key set', () => {
  expect(O.ops.OPERATIONS.accordion).toEqual({ version: 1, field: ['aer', 'english', 'intakes', 'fees'],
    keys: [{ key: 'all.section_heading_patterns', kind: 'pattern_list', required: false }, { key: 'aer.heading_sections', kind: 'text_list', required: false }] })
})

test('AC1: a collapsed panel is read exactly as the same panel open, and a hidden ARIA panel as a shown one', async () => {
  const c = await answer(req(html('collapsed'))), e = await answer(req(html('expanded')))
  expect(c.ok).toBe(true)
  expect(view(c)).toEqual(view(e))
  expect(view(c)).toEqual([['Entry requirements', 'Completion of an example certificate & a minimum result.', 1]])
  // the spans are the same words, offset only by the open attribute
  expect(c.spans.map((s) => s.text)).toEqual(e.spans.map((s) => s.text))
  expect(e.spans[0].start - c.spans[0].start).toBe(' open'.length)
  const a = await answer(req(html('aria-hidden')))
  expect(a.result.sections.map((s) => [s.kind, s.heading, s.body_text])).toEqual([['aria', 'Entry requirements', 'Hidden panel words.'], ['aria', 'How to apply', 'Shown panel words.']])
})

test('AC2: a nested panel keeps its parent heading and level; the parent lists its children in page order', async () => {
  const a = await answer(req(html('nested')))
  expect(a.result.sections.map((s) => [s.id, s.heading, s.level, s.parent, s.children])).toEqual([
    ['sec0', 'Admission', 1, null, ['sec1', 'sec2']], ['sec1', 'Entry requirements', 2, 'sec0', []], ['sec2', 'Other notes', 2, 'sec0', []]])
  expect(a.result.matched).toEqual(['sec1'])
  // three levels
  const deep = await answer(req(page(det('A', '<p>a</p>' + det('B', '<p>b</p>' + det('C', '<p>c</p>'))))))
  expect(deep.result.sections.map((s) => [s.heading, s.level, s.parent])).toEqual([['A', 1, null], ['B', 2, 'sec0'], ['C', 3, 'sec1']])
})

test('AC3: a section is matched by its heading only; body words never select it; a stop heading never matches', async () => {
  const a = await answer(req(html('body-words')))
  expect(a.result.sections.map((s) => s.heading)).toEqual(['How to apply', 'Entry requirements'])
  expect(a.result.matched).toEqual(['sec1'])
  // a pattern key matches headings, never bodies
  const p = await answer(req(html('body-words'), { 'all.section_heading_patterns': ['^entry\\b'] }))
  expect(p.result.matched).toEqual(['sec1'])
  // start_prefix and a stop that shares the prefix
  const pre = await answer(req(page(det('Entry requirements — Example certificate', '<p>x</p>') + det('How to apply now', '<p>y</p>'))))
  expect(pre.result.matched).toEqual(['sec0'])
  const stopWins = await answer(req(page(det('How to apply', '<p>y</p>')), { 'all.section_heading_patterns': ['apply'], 'aer.heading_sections': ['stop=How to apply'] }))
  expect(stopWins.result.matched).toEqual([])
  // no heading keys: every section is read, none is matched
  const none = await answer(req(html('two-panels'), {}))
  expect(none.result.sections).toHaveLength(2)
  expect(none.result.matched).toEqual([])
})

test('spans re-slice from the stored page to the printed heading and body; unbacked_values is explicitly empty', async () => {
  for (const [id, text] of CASES) {
    const a = await answer(req(text, HEADING_RULES, { id }))
    expect(a.ok, id).toBe(true)
    expect(a.unbacked_values, id).toEqual([])
    for (const s of a.spans) expect(slice(text, s), `${id} ${s.id}`).toBe(s.text)
    for (const s of a.result.sections) expect(a.spans.map((x) => x.id)).toEqual(expect.arrayContaining([s.heading_span, s.body_span]))
  }
})

test('scripts, styles and comments are never read; an empty panel is not a section; an unclosed panel makes the page incomplete; no sections is a hold', async () => {
  expect(view(await answer(req(html('scripted'))))).toEqual([['Entry requirements', 'Real.', 1]])
  expect(view(await answer(req(html('empty-body'))))).toEqual([['Notes', 'Kept.', 1]])
  const u = await answer(req(html('unclosed')))
  expect(u.result).toMatchObject({ complete: false, unclosed: 1, hold: 'no_sections', sections: [] })
  expect((await answer(req(html('none')))).result).toMatchObject({ complete: true, hold: 'no_sections', sections: [], matched: [] })
})

test('refusals: a PDF or Markdown copy, a PostgreSQL-only pattern, a heading line that is not start=, start_prefix= or stop=, an unknown key, another field', async () => {
  for (const type of ['application/pdf', 'text/markdown']) expect((await answer(req(html('collapsed'), HEADING_RULES, { type }))).refusal).toBe('CONTENT_TYPE_UNSUPPORTED')
  expect(await answer(req(html('collapsed'), { 'all.section_heading_patterns': ['[[:space:]]entry'] }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'all.section_heading_patterns' })
  expect(await answer(req(html('collapsed'), { 'aer.heading_sections': ['Entry requirements'] }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'aer.heading_sections' })
  expect((await answer(req(html('collapsed'), { 'aer.made_up': ['x'] }))).refusal).toBe('RULE_KEY_UNKNOWN')
  expect((await answer(req(html('collapsed'), HEADING_RULES, { field: 'all' }))).refusal).toBe('RULE_FIELD_MISMATCH')
  // another field that reads sections is accepted
  expect((await answer(req(html('collapsed'), HEADING_RULES, { field: 'english' }))).ok).toBe(true)
})

test('binding: another job or item gives another answer, and verifyFor refuses it crossed', async () => {
  const r1 = req(html('collapsed'), HEADING_RULES, { id: 'a' }), r2 = req(html('collapsed'), HEADING_RULES, { id: 'b' })
  const a1 = await answer(r1)
  expect((await O.contract.verifyFor(a1, r1, KEY)).ok).toBe(true)
  expect(await O.contract.verifyFor(a1, r2, KEY)).toMatchObject({ ok: false, reason: 'REQUEST_MISMATCH' })
})

test('today\'s accordion reader on the same bytes: equal, or a classified (a) difference (nested panels today skips, ARIA panels today does not read)', async () => {
  const expected = { collapsed: 'equal', expanded: 'equal', 'two-panels': 'equal', nested: 'a', 'aria-hidden': 'a', 'body-words': 'equal', scripted: 'equal',
    'empty-body': 'equal', unclosed: 'equal', none: 'equal' }
  for (const [id, text] of CASES) {
    const a = await answer(req(text, HEADING_RULES, { id }))
    const r = compare(T.providerDocumentStructure(text, 1 << 20), a.result.sections)
    expect(r.equal ? 'equal' : r.cls, id).toBe(expected[id])
  }
  // today's reader on a nested page: the outer panel skipped and the page marked incomplete
  expect(T.providerDocumentStructure(html('nested'), 1 << 20).complete).toBe(false)
  // a section today reads that C1 misses fails
  expect(compare({ accordions: [{ heading: 'X', quote: 'y' }] }, []).equal).toBe(false)
  expect(compare({ accordions: [{ heading: 'X', quote: 'y' }] }, []).cls).toBeNull()
})

test('pinned runner: the case set is checked whole first; dispatched answers decide; a refusal fails; equal or classified passes', async () => {
  const cases = CASES.map(([id, text]) => ({ evidence_id: id, text, content_type: 'text/html', keys: HEADING_RULES }))
  const set = caseSet(cases)
  expect(set.ok).toBe(true)
  const ok = await runLedger(cases, { O, T, pinned: set.digest })
  expect(ok.status).toBe(0)
  expect(ok.rows).toHaveLength(CASES.length)
  for (const row of ok.rows) expect(Object.keys(row)).toEqual(expect.arrayContaining(['op', 'evidence_id', 'sha256', 'baseline_reader', 'baseline_output_digest', 'c1_output_digest', 'equal', 'class', 'note']))
  expect((await runLedger(cases, { O, T, pinned: 'not-the-set' })).status).toBe(2)
  expect((await runLedger([...cases, cases[0]], { O, T })).status).toBe(2)
  expect((await runLedger([{ evidence_id: 'x', text: 'y' }], { O, T })).status).toBe(2)
  const refused = await runLedger([{ ...cases[0], content_type: 'application/pdf' }], { O, T })
  expect(refused.status).toBe(1)
  expect(refused.rows[0]).toMatchObject({ equal: false, class: null, note: 'CONTENT_TYPE_UNSUPPORTED' })
})

test('the image carries the operation beside the others; the specs build the same layout', () => {
  const docker = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')
  expect(docker).toMatch(/container\/ops\/op-accordion\.ts [^\n]*\.\/reader\/\n/)
  expect(fs.readFileSync(`${OPS}/op-index.ts`, 'utf8')).toContain('import * as accordion from "./op-accordion.ts";')
  // every operation file op-index reaches (its imports and theirs) is on the image's copy list; dispatcher-side files (op-request.ts) are not image files
  const seen = new Set(), todo = ['op-index.ts']
  while (todo.length) {
    const f = todo.pop()
    if (seen.has(f)) continue
    seen.add(f)
    for (const m of fs.readFileSync(`${OPS}/${f}`, 'utf8').matchAll(/from "\.\/(op-[a-z-]+\.ts)"/g)) todo.push(m[1])
  }
  expect([...seen]).toContain('op-accordion.ts')
  for (const f of seen) expect(docker, f).toContain(`container/ops/${f}`)
})

test('C0: no heading, word or pattern of a university in the operation; the rule keys carry every heading', () => {
  // the field names (FIELDS) and key names are structural; every other line holds no heading or word a page prints
  const src = fs.readFileSync(`${OPS}/op-accordion.ts`, 'utf8').split('\n').filter((l) => !/^\s*\/\//.test(l) && !/^export const FIELDS =/.test(l))
    .join('\n').replace(/"(all|aer)\.[a-z_]+"/g, '"KEY"').replace(/\/\/[^\n]*/g, '')
  for (const w of ['entry requirements', 'english', 'admission', 'how to apply', 'international', 'cricos', 'fees and']) expect(src.toLowerCase(), w).not.toContain(w)
  expect(src).not.toMatch(/https?:\/\//)
  expect(src).not.toMatch(/\.edu\b|\.ac\.|university/i)
})

// Guards: C1 AC1 (S3-Build QA 21 Dec 2026 03:27, adopted): an ARIA control's panel is the one element whose whole id attribute carries exactly that
// value, case and all; data-id, another *-id or another case never supplies the body, and two exact targets hold the page as incomplete
test('QA 03:27: only the exact, unique id target supplies a panel body; data-id, a case variant or a duplicate never does', async () => {
  const ctl = '<h3><button aria-expanded="false" aria-controls="x">Start dates</button></h3>'
  const right = '<div id="x" role="region" hidden><p>right</p></div>'
  for (const [what, before] of [['data-id', '<div data-id="x"><p>other</p></div>'], ['case', '<div id="X"><p>other</p></div>'], ['aria-id', '<div aria-id="x"><p>other</p></div>']]) {
    const a = await answer(req(page(ctl + before + right)))
    expect(a.result.sections.map((s) => [s.heading, s.body_text]), what).toEqual([['Start dates', 'right']])
    expect(a.result).toMatchObject({ complete: true, duplicate_targets: [] })
  }
  // two exact targets: refused, held as incomplete, neither body read
  const d = await answer(req(page(ctl + '<div id="x"><p>other</p></div>' + right)))
  expect(d.result.sections).toEqual([])
  expect(d.result).toMatchObject({ hold: 'no_sections', complete: false, duplicate_targets: ['x'] })
  // beside a good panel, the duplicate still marks the page incomplete
  const m = await answer(req(page(aria('ok', 'How to apply', 'Shown panel words.', false) + ctl + '<div id="x"><p>other</p></div>' + right)))
  expect(m.result.sections.map((s) => s.body_text)).toEqual(['Shown panel words.'])
  expect(m.result).toMatchObject({ hold: null, complete: false, duplicate_targets: ['x'] })
  // a data-aria-controls attribute names no panel
  const n = await answer(req(page('<h3><button data-aria-controls="x">Start dates</button></h3>' + right)))
  expect(n.result.sections).toEqual([])
})

// Guards: C1 accordion (S3-Build QA 21 Dec 06:27): attributes are tokenised as HTML reads them; id text inside another attribute's quoted value is
// no target, an unquoted id is one, and a quoted duplicate beside it is counted
test('QA 06:27: quoted id text is no phantom panel; an unquoted id is a target; an unquoted id beside a quoted duplicate is refused', async () => {
  const ctl = (q = '"') => `<h3><button aria-expanded="false" aria-controls=${q}z${q}>Fees</button></h3>`
  // id text inside another attribute's quoted value names nothing
  for (const fake of [`<div title='fake id="z"'>Wrong</div>`, `<div title="fake id='z'">Wrong</div>`, `<div data-note='x id=z'>Wrong</div>`]) {
    const a = await answer(req(page(ctl() + fake + '<div id="z"><p>Right</p></div>')))
    expect(a.result.sections.map((s) => [s.heading, s.body_text]), fake).toEqual([['Fees', 'Right']])
    expect(a.result, fake).toMatchObject({ complete: true, duplicate_targets: [] })
    const only = await answer(req(page(ctl() + fake)))
    expect(only.result.sections, fake).toEqual([])
  }
  // an unquoted id is a real target, and an unquoted aria-controls a real control
  for (const q of ['"', "'", '']) {
    const a = await answer(req(page(ctl(q) + '<div id=z><p>Right</p></div>')))
    expect(a.result.sections.map((s) => s.body_text), `control quote ${q || 'none'}`).toEqual(['Right'])
  }
  // a real unquoted id beside a quoted duplicate: both count, in either order; neither body is read
  for (const two of ['<div id=z>Other</div><div id="z">Later</div>', '<div id="z">Later</div><div id=z>Other</div>']) {
    const d = await answer(req(page(ctl() + two)))
    expect(d.result.sections, two).toEqual([])
    expect(d.result, two).toMatchObject({ hold: 'no_sections', complete: false, duplicate_targets: ['z'] })
  }
  // a quoted value holding ">" does not end the tag early
  const gt = await answer(req(page(ctl() + '<div title="a > b" id="z"><p>Right</p></div>')))
  expect(gt.result.sections.map((s) => s.body_text)).toEqual(['Right'])
})
