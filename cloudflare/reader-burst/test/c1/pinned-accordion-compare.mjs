// Untether-Core C1 accordion: the comparison on pinned stored evidence (C1 spec §4 and §10; QA-1 fixture families). Run by S1-Build.
// Today's accordion reader is provider-document-structure.ts (providerDocumentStructure: its <details> accordions), a pure reader, so both run here on
// the same stored bytes; no database is read. For each stored HTML page S1-Build saves a local case file (kept out of the repository: it holds a
// university's page) with: evidence_id, the stored text, its content type, and the university's heading keys (all.section_heading_patterns,
// aer.heading_sections), then
//   node cloudflare/reader-burst/test/c1/pinned-accordion-compare.mjs cases.json > ledger.jsonl   (C1_ACCORDION_CASESET=<digest> pins the set)
// The case set is checked whole first (exit 2, NOT_RUN, when it is incomplete, duplicated or not the pinned one). Each case is decided by the
// dispatched answer: a refusal fails it; unbacked_values must be explicitly empty; every span must re-slice from the stored text to its printed
// words; every accordion today reads must be a C1 section with the same heading and body, in the same order. A C1 section today does not read is
// classified (a), never failed: a nested panel (today skips the outer one and marks the page incomplete) or an ARIA panel (today reads <details> only).
import fs from 'node:fs'
import crypto from 'node:crypto'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'
import { loadToday } from './accordion-corpus.mjs'

const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const canon = (v) => Array.isArray(v) ? '[' + v.map(canon).join(',') + ']' : v && typeof v === 'object' ? '{' + Object.keys(v).sort().map((k) => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}' : JSON.stringify(v ?? null)
const NEED = ['evidence_id', 'text', 'content_type', 'keys']
const printed = (m) => m.replace(/<[^>]+>/g, ' ').replace(/&nbsp;|&#160;/gi, ' ').replace(/&amp;/gi, '&').replace(/\s+/g, ' ').trim()
const masked = (h) => h.replace(/<!--[\s\S]*?-->|<(script|style|template|noscript)\b[^>]*>[\s\S]*?<\/\1>/gi, (m) => ' '.repeat(m.length))

export function caseSet(cases) {
  if (!Array.isArray(cases) || !cases.length) return { ok: false, reason: 'no cases' }
  const bad = cases.map((c, i) => [i, NEED.filter((k) => c?.[k] === undefined)]).filter(([, m]) => m.length)
  if (bad.length) return { ok: false, reason: 'incomplete', incomplete: bad }
  const ids = cases.map((c) => c.evidence_id)
  const dup = ids.filter((k, i) => ids.indexOf(k) !== i)
  if (dup.length) return { ok: false, reason: 'duplicated', duplicated: dup }
  return { ok: true, count: cases.length, digest: sha(canon(cases.map((c) => [c.evidence_id, sha(c.text), canon(c.keys)]).sort((a, b) => (canon(a) < canon(b) ? -1 : 1)))) }
}

/** Today's accordions against the C1 sections: equal, classified (a) with its reasons, or failed. */
export function compare(today, sections) {
  let at = 0
  for (const t of today.accordions) {
    const i = sections.findIndex((s, k) => k >= at && s.kind === 'details' && s.heading === t.heading && s.body_text === t.quote)
    if (i < 0) return { equal: false, cls: null, note: `today's accordion "${t.heading.slice(0, 60)}" is not a C1 section` }
    at = i + 1
  }
  const extra = sections.filter((s) => !today.accordions.some((t) => t.heading === s.heading && t.quote === s.body_text))
  if (!extra.length) return { equal: true, cls: null, note: null }
  const why = [...new Set(extra.map((s) => (s.kind === 'aria' ? 'aria_panel_today_unread' : s.level > 1 || s.children.length ? 'nested_panel_today_skipped' : 'other')))]
  return why.includes('other') ? { equal: false, cls: null, note: 'a C1 section today does not read, unexplained' } : { equal: false, cls: 'a', note: why.join(',') }
}

export async function runLedger(cases, { O, T, pinned = null } = {}) {
  const set = caseSet(cases)
  if (!set.ok) return { status: 2, rows: [], error: `NOT_RUN: case set ${set.reason}`, set }
  if (pinned && pinned !== set.digest) return { status: 2, rows: [], error: 'NOT_RUN: the case set is not the pinned one', set }
  O = O ?? await loadOps()
  T = T ?? await loadToday()
  const rows = []
  let failures = 0
  for (const c of cases) {
    const rules = { field: c.field ?? 'aer', keys: c.keys }
    const a = await O.ops.runOp({ op: 'accordion', op_version: 1, job_id: 'pinned-comparison', item_id: c.evidence_id,
      evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: c.content_type, text: c.text }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: {} },
      { build: 'pinned-comparison', maxBytes: 1 << 26, maxPages: 1 })
    const today = T.providerDocumentStructure(c.text, 1 << 26)
    let r = { equal: false, cls: null, note: a.refusal ?? 'not dispatched' }, backed = false, resliced = false
    if (a.ok === true) {
      backed = Array.isArray(a.unbacked_values) && a.unbacked_values.length === 0
      const src = masked(c.text)
      resliced = (a.spans ?? []).every((s) => printed(src.slice(s.start, s.end)) === s.text)
      r = compare(today, a.result.sections)
    }
    if (!(r.equal || r.cls) || !backed || !resliced) failures++
    rows.push({ op: 'accordion', evidence_id: c.evidence_id, sha256: sha(c.text), baseline_reader: 'provider-document-structure.ts providerDocumentStructure',
      baseline_output_digest: sha(canon(today.accordions)), c1_output_digest: a.ok === true ? sha(canon(a.result.sections.map((s) => [s.heading, s.body_text, s.level]))) : null,
      equal: r.equal, class: r.cls, note: r.note, backed, resliced, case_set: set.digest, today_complete: today.complete, c1_complete: a.result?.complete ?? null,
      answer: { ok: a.ok === true, refusal: a.refusal ?? null, key: a.key ?? null, matched: a.result?.matched ?? null, sections: a.result?.sections?.length ?? null, unbacked_values: a.unbacked_values ?? null } })
  }
  return { status: failures ? 1 : 0, rows, set }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const r = await runLedger(JSON.parse(fs.readFileSync(process.argv[2], 'utf8')), { pinned: process.env.C1_ACCORDION_CASESET || null })
  if (r.error) console.error(r.error + (r.set ? ' ' + JSON.stringify(r.set) : ''))
  else console.error(JSON.stringify({ case_set: r.set.digest, cases: r.set.count }))
  for (const row of r.rows) console.log(JSON.stringify(row))
  process.exit(r.status)
}
