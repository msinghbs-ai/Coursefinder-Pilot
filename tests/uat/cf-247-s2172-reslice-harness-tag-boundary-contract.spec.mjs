// Guards: CF-247 s2172 (COORD-S1 release 163 §3, Untether-Equivalence): the phase 4 list and accordion harnesses re-slice a span from the stored bytes with the operation's own registered printing (op-html quote-aware tag boundary, S3-Build QA LI1), not the old regex slice that mis-reads a ">" inside an attribute value or a "<" that is not a tag; the rows only the old slice refused are counted in the report
import fs from 'node:fs'
import crypto from 'node:crypto'
import { test, expect } from '@playwright/test'
import { loadOps } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'
import * as E from '../../scripts/untether/equivalence.mjs'

const regexPrinted = (m) => m.replace(/<[^>]+>/g, ' ').replace(/&nbsp;|&#160;/gi, ' ').replace(/&amp;/gi, '&').replace(/\s+/g, ' ').trim()
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex')
// fixture pages: no university, address or catalogue value
const PAGES = {
  attribute_gt: '<html><body><h2>English requirements</h2><ul><li>IELTS 6.5 <a href="/x" title="see > more">details</a> overall</li><li>TOEFL 79</li></ul></body></html>',
  lt_then_tag: '<html><body><h2>English requirements</h2><ul><li>IELTS 6.5 (no band &lt; or < 6.0 <strong>each</strong>)</li><li>PTE 58</li></ul></body></html>',
  script_attr: '<html><body><h2>English requirements</h2><ul><li><span onclick="if(a>b){}">IELTS</span> 6.5</li><li>PTE 58</li></ul></body></html>',
}
const ACC = '<html><body><details><summary>Entry <span data-x="a>b">requirements</span></summary><p>IELTS 6.5 <em data-y="c>d">overall</em></p></details></body></html>'

let O
test.beforeAll(async () => { O = await loadOps() })

async function run(op, html, field) {
  const rules = { field, keys: {} }
  return O.ops.runOp({ op, op_version: 1, job_id: 's2172', item_id: 's2172', evidence: { evidence_id: 's2172', sha256: sha(html), content_type: 'text/html', text: html },
    rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: {} }, { build: 's2172', maxBytes: 1 << 20, maxPages: 1 })
}

test('list: every span re-slices under the operation printing; the old regex slice refuses one on each fixture page', async () => {
  for (const [k, html] of Object.entries(PAGES)) {
    const a = await run('list', html, 'english')
    expect(a.ok, k).toBe(true)
    const src = O.accordion.masked(html)
    const op = a.spans.map((s) => O.accordion.printed(src.slice(s.start, s.end)) === s.text)
    const rx = a.spans.map((s) => regexPrinted(src.slice(s.start, s.end)) === s.text)
    expect(op.every(Boolean), k).toBe(true)
    expect(rx.every(Boolean), k).toBe(false)
  }
})

test('accordion: the same, on a panel whose heading and body carry ">" inside attribute values', async () => {
  const a = await run('accordion', ACC, 'aer')
  expect(a.ok).toBe(true)
  const src = O.accordion.masked(ACC)
  expect(a.spans.length).toBeGreaterThan(0)
  expect(a.spans.every((s) => O.accordion.printed(src.slice(s.start, s.end)) === s.text)).toBe(true)
  expect(a.spans.every((s) => regexPrinted(src.slice(s.start, s.end)) === s.text)).toBe(false)
})

test('both harnesses decide re-slicing with the loaded operation printing and keep the regex only for the count', () => {
  for (const f of ['cloudflare/reader-burst/test/c1/pinned-list-compare.mjs', 'cloudflare/reader-burst/test/c1/pinned-accordion-compare.mjs']) {
    const s = fs.readFileSync(f, 'utf8')
    expect(s, f).toContain('O.accordion.printed')
    expect(s, f).toContain('reslice_regex_only: regexOnly')
    expect(s, f).not.toMatch(/^const printed = /m)
  }
})

test('the report counts the rows only the old slice refused, per harness, and says so', () => {
  const pin = { digest: 'p', set: { cohort: 'c', cutoff: 't', digest: 'd', pins: 0, copies: 0 }, overlay: { ids: [] }, unwired: [], unreadable: 0, harnesses: {} }
  const r = E.report({ list: { rows: [{ equal: true, backed: true, resliced: true, reslice_regex_only: true, dispatched: true }, { equal: true, backed: true, resliced: true, dispatched: true }] } }, pin)
  expect(r.reslice_regex_only).toEqual({ list: 1 })
  expect(E.reportMarkdown(r)).toContain("Rows that re-slice under the operation's tag boundary but not under the harness's old regex slice (release 163 §3): list 1.")
})
