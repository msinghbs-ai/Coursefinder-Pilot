// Guards: UNTETHER-01 C1 op 7 list (COORD-S1 UI-6 B, UI-21 order 3, UI-22 §3; C1 spec §7 LI1 to LI3 and §10; QA-1 fixture family 7; RULE 0 §5)
// the list operation: one stored HTML or Markdown page's lists, each under the heading it sits beneath; bulleted and numbered lists give the same items;
// an omitted </li> closes at the next item; nested items keep their level and parent, and words after a nested list are the item's tail; an inline
// list is cut only at english.band_list_connectors (read exactly as the database alternation, or refused), in items and, under a selected heading or
// when asked, in paragraphs; a list is selected by its heading only (all.section_heading_patterns, op 4's matching); comments and scripts are never
// read; spans re-slice from the stored page; and today's readers of lists (catalogue.ts awardSections, the database band-list wording) agree on the
// same bytes, or the difference is classified.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import { BAND_WORDS, CASES, RULES, loadToday } from '../../cloudflare/reader-burst/test/c1/list-corpus.mjs'
import { caseSet, runLedger, pinManifest } from '../../cloudflare/reader-burst/test/c1/pinned-list-compare.mjs'

const OPS = 'cloudflare/reader-burst/container/ops'
const KEY = 'test-only-signing-key'  // the gateway's secret in production; a fixed test value here
let O, T
test.beforeAll(async () => { O = await loadOps(); T = await loadToday() })
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
function req(text, keys = RULES, { type = 'text/html', id = 'x', field = 'english', input = {} } = {}) {
  const rules = { field, keys }
  return { op: 'list', op_version: 1, job_id: 'job-1', item_id: 'item-' + id, evidence: { evidence_id: 'ev-' + id, sha256: sha(text), content_type: type, text },
    rules, rule_digest: sha(O.contract.canonicalJson(rules)), input }
}
const answer = async (r) => O.contract.sign(await O.ops.runOp(r, { build: 'test-build-0007', maxBytes: 1 << 20, maxPages: 1 }), KEY)
const C = (id) => CASES.find((c) => c[0] === id)
const of = async (id, keys = RULES, input = {}) => { const c = C(id); return answer(req(c[1], keys, { type: c[2], id, input })) }
const texts = (l) => l.items.map((x) => x.text)
const ITEMS = ['Photo identity', 'Two references', 'A short statement']
const printed = (m) => m.replace(/<[^>]+>/g, ' ').replace(/&nbsp;|&#160;/gi, ' ').replace(/&amp;/gi, '&').replace(/\s+/g, ' ').trim()
const masked = (h) => h.replace(/<!--[\s\S]*?-->|<(script|style|template|noscript)\b[^>]*>[\s\S]*?<\/\1>/gi, (m) => ' '.repeat(m.length))

test('the operation is registered for english, aer, intakes, fees and all, with its closed key set: two live or op 4 keys, none new', () => {
  expect(O.ops.OPERATIONS.list).toEqual({ version: 1, field: ['english', 'aer', 'intakes', 'fees', 'all'], keys: [
    { key: 'english.band_list_connectors', kind: 'regex_list', required: false }, { key: 'all.section_heading_patterns', kind: 'pattern_list', required: false }] })
  // all.section_heading_patterns is op 4's new key (registered once); nothing here is declared new, so S1-Build registers nothing more for this operation
  expect(fs.readFileSync(`${OPS}/op-list.ts`, 'utf8')).not.toMatch(/\/\/ NEW/)
  expect(fs.readFileSync(`${OPS}/op-accordion.ts`, 'utf8')).toMatch(/all\.section_heading_patterns", kind: "pattern_list", required: false \},\s*\/\/ NEW/)
})

test('LI1: bulleted and numbered lists give the same items, in HTML and Markdown, with an omitted </li> and under a bold heading', async () => {
  for (const id of ['bullets-html', 'numbered-html', 'bullets-md', 'numbered-md', 'paren-md', 'omitted-close', 'bold-label']) {
    const a = await of(id)
    expect(a.ok, id).toBe(true)
    expect(a.result.lists, id).toHaveLength(1)
    const l = a.result.lists[0]
    expect([l.kind, l.heading, texts(l), l.items.map((x) => x.level), l.items.map((x) => x.parent)], id).toEqual(['markup', 'Things to bring', ITEMS, [1, 1, 1], [null, null, null]])
    expect(l.ordered, id).toBe(/numbered|paren/.test(id))
    expect(a.result.matched, id).toEqual(['l0'])
  }
  // a thematic break ends a Markdown list; a new marker kind starts another
  expect((await of('thematic-md')).result.lists.map(texts)).toEqual([['One', 'Two'], ['Three']])
  const mixed = await answer(req('# Steps\n\n- One\n- Two\n1. Three\n', RULES, { type: 'text/markdown', id: 'mixed' }))
  expect(mixed.result.lists.map((l) => [l.ordered, texts(l)])).toEqual([[false, ['One', 'Two']], [true, ['Three']]])
})

test('LI2: an inline list is cut only at the configured connectors; paragraphs under a selected heading by default, every paragraph when asked', async () => {
  const sel = await of('inline-html')
  expect(sel.result.lists.map((l) => [l.kind, l.heading, texts(l)])).toEqual([['inline', 'Things to bring', ['Bring photo identity', 'two references', 'a short statement']]])
  const all = await of('inline-html', RULES, { inline_scope: 'all_blocks' })
  expect(all.result.lists.map((l) => [l.heading, texts(l)])).toEqual([['Things to bring', ['Bring photo identity', 'two references', 'a short statement']], ['Elsewhere', ['Red', 'green', 'blue']]])
  expect(all.result.matched).toEqual(['l0'])
  expect((await of('inline-md')).result.lists.map(texts)).toEqual([['Photo identity', 'two references', 'a short statement']])
  // an item's own words are cut too: the comma with its joining word, the joining word, and the ampersand
  const items = (await of('inline-item')).result.lists[0].items
  expect(items.map((x) => (x.parts ?? []).map((p) => p.text))).toEqual([['Alpha', 'beta', 'gamma'], ['Delta', 'epsilon'], []])
  // no connector key: no part and no inline list; no heading key: no paragraph is selected
  const { ['english.band_list_connectors']: _c, ...noConn } = RULES
  const n = await of('inline-item', noConn)
  expect(n.result.lists[0].items.some((x) => x.parts)).toBe(false)
  expect((await of('inline-html', noConn, { inline_scope: 'all_blocks' })).result).toMatchObject({ hold: 'no_lists', lists: [] })
  const { ['all.section_heading_patterns']: _h, ...noHeads } = RULES
  expect((await of('inline-html', noHeads)).result.lists).toEqual([])
})

test('LI3: nested items keep their level and parent; words after a nested list are the item\'s tail', async () => {
  const h = (await of('nested-html')).result.lists[0]
  expect(h.items.map((x) => [x.text, x.level, x.parent])).toEqual([['Prepare', 1, null], ['Gather papers', 2, 0], ['Copies certified', 3, 1], ['Book a time', 2, 0], ['Submit', 1, null]])
  expect(h.items[0].tail_text).toBe('then wait')
  expect(h.ordered).toBe(true)
  const m = (await of('nested-md')).result.lists[0]
  expect(m.items.map((x) => [x.text, x.level, x.parent])).toEqual([['Prepare', 1, null], ['Gather papers', 2, 0], ['Copies certified', 3, 1], ['Book a time', 2, 0], ['Submit', 1, null]])
})

test('a list is selected by its heading only; comments and scripts are never read; an unclosed list is incomplete; entities and links as printed', async () => {
  // a pattern that matches an item's words but not its heading selects nothing
  expect((await of('inline-item', { ...RULES, 'all.section_heading_patterns': ['^Alpha'] })).result.matched).toEqual([])
  expect((await of('inline-item', { ...RULES, 'all.section_heading_patterns': ['^steps$'] })).result.matched).toEqual(['l0'])
  expect((await of('scripted')).result.lists.map(texts)).toEqual([['Shown']])
  expect((await of('unclosed')).result).toMatchObject({ complete: false, unclosed: 1, lists: [{ complete: false, items: [{ text: 'One' }, { text: 'Two' }] }] })
  const e = (await of('entities')).result.lists[0].items
  expect(e.map((x) => x.text)).toEqual(['Photo identity & a copy', 'The main form'])
  expect(e[1].links).toEqual([{ href: '/forms?a=1&b=2', text: 'The main form' }])
})

test('spans re-slice from the stored page to their words; every item, part, tail and heading points to a span; unbacked_values is empty', async () => {
  for (const [id, text, type] of CASES) {
    const a = await answer(req(text, RULES, { type, id, input: { inline_scope: 'all_blocks' } }))
    expect(a.ok, id).toBe(true)
    expect(a.unbacked_values, id).toEqual([])
    const src = type === 'text/html' ? masked(text) : text
    for (const s of a.spans) expect(type === 'text/html' ? printed(src.slice(s.start, s.end)) : src.slice(s.start, s.end).replace(/\s+/g, ' ').trim(), `${id} ${s.id}`).toBe(s.text)
    const byId = new Map(a.spans.map((s) => [s.id, s]))
    for (const l of a.result.lists) {
      if (l.heading !== null) expect(byId.get(l.heading_span)?.text, id).toBe(l.heading)
      for (const it of l.items) {
        expect(byId.get(it.span)?.text, id).toBe(it.text)
        if (it.tail_span) expect(byId.get(it.tail_span)?.text, id).toBe(it.tail_text)
        for (const p of it.parts ?? []) expect(byId.get(p.span)?.text, id).toBe(p.text)
      }
    }
  }
})

test('refusals: a PDF, a PostgreSQL-only heading pattern, a connector that does not translate exactly, an unknown inline scope, an unknown key, another field', async () => {
  const t = C('bullets-html')[1]
  expect((await answer(req(t, RULES, { type: 'application/pdf' }))).refusal).toBe('CONTENT_TYPE_UNSUPPORTED')
  expect(await answer(req(t, { ...RULES, 'all.section_heading_patterns': ['\\mThings'] }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'all.section_heading_patterns' })
  expect(await answer(req(t, { ...RULES, 'english.band_list_connectors': ['[[:bogus:]]'] }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'english.band_list_connectors' })
  expect(await answer(req(t, RULES, { input: { inline_scope: 'everything' } }))).toMatchObject({ ok: false, refusal: 'RULE_VALUE_INVALID', key: 'input.inline_scope' })
  expect((await answer(req(t, { ...RULES, 'english.made_up': ['x'] }))).refusal).toBe('RULE_KEY_UNKNOWN')
  expect((await answer(req(t, RULES, { field: 'descriptions' }))).refusal).toBe('RULE_FIELD_MISMATCH')
  for (const field of ['aer', 'intakes', 'fees', 'all']) expect((await answer(req(t, RULES, { field }))).ok, field).toBe(true)
  // a PostgreSQL word boundary in a connector is read exactly (\m and \M), not refused
  const pg = await answer(req(C('inline-item')[1], { ...RULES, 'english.band_list_connectors': ['\\s+\\mand\\M\\s+'] }))
  expect(pg.result.lists[0].items.map((x) => (x.parts ?? []).map((p) => p.text))).toEqual([[], ['Delta', 'epsilon'], []])
})

test('C0: the same request twice gives the same signed bytes; a changed byte fails verification; an answer for another item is refused', async () => {
  const r = req(C('nested-html')[1])
  const a1 = await answer(r), a2 = await answer(r)
  expect(JSON.stringify(a1)).toBe(JSON.stringify(a2))
  expect(await O.contract.verify(a1, KEY)).toBe(true)
  const changed = JSON.parse(JSON.stringify(a1)); changed.result.lists[0].items[0].level = 2
  expect(await O.contract.verify(changed, KEY)).toBe(false)
  expect((await O.contract.verifyFor(a1, r, KEY)).ok).toBe(true)
  expect(await O.contract.verifyFor(a1, req(C('nested-html')[1], RULES, { id: 'other' }), KEY)).toMatchObject({ ok: false, reason: 'REQUEST_MISMATCH' })
  expect((await answer({ ...r, evidence: { ...r.evidence, sha256: sha('other') } })).refusal).toBe('EVIDENCE_HASH_MISMATCH')
  expect((await answer({ ...r, rule_digest: sha('other') })).refusal).toBe('RULE_DIGEST_MISMATCH')
  // C0.9: bytes over the container's allowance are refused before anything is read
  expect((await O.ops.runOp(r, { build: 'test-build-0007', maxBytes: 64, maxPages: 1 })).refusal).toBe('TOO_LARGE')
})

// the code without comments, the rule key names and the field names blanked: what is left carries no band, test, connector word or domain word
const FORBIDDEN = [/listening|reading|writing|speaking/i, /ielts|toefl|\bpte\b|duolingo/i, /\\s\+and|\band\\s|"and"|'and'/i, /tuition|international|semester|scholarship|award/i,
  /january|february|march|april|june|july|august|september|october|november|december/i, /https?:\/\//, /\.edu\b|university/i, /\b[A-Z]{4}\d{4}\b/]
function catalogueLiterals(source) {
  const code = source.replace(/\/\*[\s\S]*?\*\//g, '').split('\n').map((l) => l.replace(/(^|[^:"'\\])\/\/.*$/, '$1')).join('\n')
    .replace(/"(?:english|aer|intakes|fees|all|input)\.[a-z_.]+"/g, '""').replace(/export const FIELDS = [^\n]*/, '')
  return FORBIDDEN.filter((w) => w.test(code)).map(String)
}
test('C0: no catalogue value in the operation (RULE 0 §5 and §7); it fetches nothing, reads no secret and writes nothing; a planted literal is caught', () => {
  const src = fs.readFileSync(`${OPS}/op-list.ts`, 'utf8')
  expect(catalogueLiterals(src)).toEqual([])
  expect(src).not.toMatch(/\bfetch\(|Deno\.|process\.env|writeFile|XMLHttpRequest|WebSocket/)
  expect(catalogueLiterals(src + '\nconst planted = /listening/;\n')).toEqual([String(FORBIDDEN[0])])
})

test('pinned runner: the case set is checked whole first; dispatched answers decide; today\'s readers agree or are classified; a difference or a refusal fails', async () => {
  const cases = CASES.map(([id, text, type]) => ({ evidence_id: id, evidence_sha256: sha(text), text, content_type: type, keys: RULES, band_words: BAND_WORDS, ...(id === 'entities' ? { site_host: 'example.invalid' } : {}) }))
  const set = caseSet(cases)
  expect(set.ok).toBe(true)
  const pin = await pinManifest(cases, { T })
  const ok = await runLedger(cases, { O, T, pinned: pin })
  // each case below is pinned as it is, with the readers it runs under (PC 22 Dec 10:16, R133: a run is never unpinned)
  const pinned = async (x, t = T) => runLedger(x, { O, T: t, pinned: await pinManifest(x, { T: t }) })
  expect(ok.status).toBe(0)
  expect(ok.rows).toHaveLength(CASES.length)
  for (const row of ok.rows) {
    expect(Object.keys(row)).toEqual(expect.arrayContaining(['op', 'evidence_id', 'sha256', 'baseline_reader', 'baseline_output_digest', 'c1_output_digest', 'equal', 'class', 'note']))
    expect(row, row.evidence_id).toMatchObject({ backed: true, resliced: true })
    if (row.evidence_id === 'coded-nested') expect(row).toMatchObject({ equal: false, class: 'a', note: 'nested_item_today_merged', awards_checked: 2 })
    else expect(row, row.evidence_id).toMatchObject({ equal: true, class: null, note: null })
  }
  // the readers were really compared: two coded awards, two band runs; central's candidates are recorded, never failed
  expect(ok.rows.find((r) => r.evidence_id === 'coded-awards').awards_checked).toBe(2)
  expect(ok.rows.find((r) => r.evidence_id === 'bands').band_runs_checked).toBe(2)
  expect(ok.rows.find((r) => r.evidence_id === 'entities').central_candidates).toEqual([])
  expect((await runLedger(cases, { O, T, pinned: 'not-the-set' })).status).toBe(2)
  expect((await runLedger([...cases, cases[0]], { O, T, pinned: pin })).status).toBe(2)
  expect((await runLedger([{ evidence_id: 'x', text: 'y' }], { O, T, pinned: pin })).status).toBe(2)
  const refused = await pinned([{ ...cases[0], content_type: 'application/pdf' }])
  expect(refused.status).toBe(1)
  expect(refused.rows[0]).toMatchObject({ equal: false, note: 'CONTENT_TYPE_UNSUPPORTED' })
  // a reader that disagrees fails the case: an award today names otherwise; a band run today finds that C1 does not cut
  const awardOff = await pinned([cases.find((c) => c.evidence_id === 'coded-awards')], { ...T, awardSections: (...a) => T.awardSections(...a).map((x) => ({ ...x, name: 'Another name entirely' })) })
  expect(awardOff.status).toBe(1)
  expect(awardOff.rows[0].note).toContain('is not this item\'s words')
  const bandOff = await pinned([cases.find((c) => c.evidence_id === 'bands')], { ...T, htmlToText: (h) => T.htmlToText(h) + ' listening and speaking only' })
  expect(bandOff.status).toBe(1)
  expect(bandOff.rows[0].note).toBe('the band run is not C1 parts')
})

test('the image carries the operation beside the others; every operation file op-index reaches is on the copy list', () => {
  const docker = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')
  expect(docker).toMatch(/container\/ops\/op-list\.ts [^\n]*\.\/reader\/\n|container\/ops\/op-list\.ts \.\/reader\/\n/)
  expect(fs.readFileSync(`${OPS}/op-index.ts`, 'utf8')).toContain('import * as list from "./op-list.ts";')
  const seen = new Set(), todo = ['op-index.ts']
  while (todo.length) {
    const f = todo.pop()
    if (seen.has(f)) continue
    seen.add(f)
    for (const m of fs.readFileSync(`${OPS}/${f}`, 'utf8').matchAll(/from "\.\/(op-[a-z-]+\.ts)"/g)) todo.push(m[1])
  }
  for (const f of ['op-list.ts', 'op-accordion.ts', 'op-pg-regex.ts']) expect([...seen]).toContain(f)
  for (const f of seen) expect(docker, f).toContain(`container/ops/${f}`)
})

// Guards: C1 LI1 (S3-Build QA 21 Dec 2026 03:27, adopted): a selected list cut off inside an item is never a usable match; its items stay readable as
// a diagnostic (complete false) and it is named as held; closing it again makes it the match with both items
test('QA 03:27: an unfinished selected list is held, not matched; restored closure matches it with both items', async () => {
  const cut = await answer(req('<html><body><h2>Steps</h2><ul><li>One</li><li>Tw'))
  expect(cut.result.matched).toEqual([])
  expect(cut.result).toMatchObject({ hold: 'LIST_INCOMPLETE', held: [{ list: 'l0', reason: 'LIST_INCOMPLETE' }], complete: false })
  expect(cut.result.lists[0]).toMatchObject({ complete: false, heading: 'Steps' })
  expect(texts(cut.result.lists[0])).toEqual(['One', 'Tw'])
  const shut = await answer(req('<html><body><h2>Steps</h2><ul><li>One</li><li>Two</li></ul></body></html>'))
  expect(shut.result).toMatchObject({ hold: null, matched: ['l0'], held: [], complete: true })
  expect(texts(shut.result.lists[0])).toEqual(['One', 'Two'])
  // beside a closed selected list, the unfinished one is held and the closed one still matches
  const both = await answer(req('<html><body><h2>Things to bring</h2><ul><li>Photo identity</li></ul><h2>Steps</h2><ul><li>One<li>Tw'))
  expect(both.result).toMatchObject({ hold: null, matched: ['l0'], held: [{ list: 'l1', reason: 'LIST_INCOMPLETE' }] })
  // an unselected unfinished list is not held (it was never a match)
  expect((await answer(req('<html><body><h2>Other</h2><ul><li>One<li>Tw'))).result).toMatchObject({ hold: null, matched: [], held: [] })
})

// Guards: C1 list (S3-Build QA 21 Dec 06:27): a link is the anchor's own href attribute only; data-href never is one, alone or on either side of a
// real href; an anchor with no href keeps its words in the item and reports no link
test('QA 06:27: only the real href is a link; data-href alone, before or after it, or inside another quoted value is not', async () => {
  const one = async (a) => (await answer(req(`<h2>Things to bring</h2><ul><li>${a}</li><li>Two</li></ul>`))).result.lists[0].items[0]
  const alone = await one('<a data-href="/wrong">Course</a>')
  expect(alone.text).toBe('Course')
  expect(alone.links).toBeUndefined()  // an item with no link carries no links field
  for (const a of ['<a data-href="/wrong" href="/right">Course</a>', '<a href="/right" data-href="/wrong">Course</a>',
    '<a title=\'x href="/wrong"\' href="/right">Course</a>', '<a HREF=/right>Course</a>', '<a data-x-href=/wrong href=\'/right\'>Course</a>'])
    expect((await one(a)).links, a).toEqual([{ href: '/right', text: 'Course' }])
  const bare = await one('<a>Course</a>')
  expect([bare.text, bare.links]).toEqual(['Course', undefined])
})

// Guards: LI1 and GOLD2 (S3-Build QA 21 Dec 2026 07:31): a link, list or item is a real tag only; an anchor, <li> or <ul> printed inside another tag's
// attribute value is that value's text, never a link, item or list, and a ">" inside a quoted value never ends a tag. The same page with the whole outer
// attribute removed reads the same. A real anchor in the item is still its link (positive control).
test('QA 07:31: tag-like text inside an attribute value is never a link, item, heading or list', async () => {
  const one = async (a) => (await answer(req(`<h2>Things to bring</h2><ul><li>${a}</li><li>Two</li></ul>`))).result
  for (const a of [`<span title='<a href="/wrong">Bad</a>'>Course</span>`, '<span title="x > <a href=/wrong>Bad</a>">Course</span>',
    `<span data-x='</li><li>Extra'>Course</span>`, `<span title="</ul><ul><li>Extra">Course</span>`]) {
    const r = await one(a), plain = await one('<span>Course</span>')
    expect(texts(r.lists[0]), a).toEqual(['Course', 'Two'])
    expect(r.lists[0].items[0].links, a).toBeUndefined()
    expect(r.lists.length, a).toBe(1)
    expect(JSON.stringify(r.lists), a).toEqual(JSON.stringify(plain.lists))
    expect(JSON.stringify(r), a).not.toMatch(/wrong|Bad|Extra/)
  }
  // a heading word inside an attribute value never selects the list
  const hidden = await answer(req('<h2 title="x > Things to bring">Other</h2><ul><li>One</li></ul>'))
  expect(hidden.result.matched).toEqual([])
  // positive controls: a real anchor beside the attribute is the link; a real heading selects the list
  expect((await one(`<span title='<a href="/wrong">Bad</a>'>Course</span> <a href="/right">Form</a>`)).lists[0].items[0].links).toEqual([{ href: '/right', text: 'Form' }])
  expect((await answer(req('<h2 title="x > y">Things to bring</h2><ul><li>One</li></ul>'))).result.matched).toEqual(['l0'])
})
