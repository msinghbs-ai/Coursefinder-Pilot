// Untether-Core C1 accordion: the comparison on pinned stored evidence (C1 spec §4 and §10; QA-1 fixture families). Run by S1-Build.
// Today's accordion reader is provider-document-structure.ts (providerDocumentStructure: its <details> accordions), a pure reader, so both run here on
// the same stored bytes; no database is read. For each stored HTML page S1-Build saves a local case file (kept out of the repository: it holds a
// university's page) with: evidence_id, the stored text, its content type, and the university's heading keys (all.section_heading_patterns,
// aer.heading_sections), the field when it is not aer, and the signed evidence_sha256 of the stored copy. Pin the set (Programme Control 22 Dec 2026
// 10:16 and 11:16, R133): per case the signed evidence SHA-256 and the stored text's, and a digest of the content type, the field, the keys, the rules
// and input as dispatched and today's reader output on the same bytes (the legacy baseline); globally the C1 build and the baseline reader's source:
//   node cloudflare/reader-burst/test/c1/pinned-accordion-compare.mjs --pin cases.json > manifest.json
//   C1_ACCORDION_MANIFEST=manifest.json C1_ACCORDION_CASESET=<its digest> node cloudflare/reader-burst/test/c1/pinned-accordion-compare.mjs cases.json > ledger.jsonl
// The case set is checked whole first (exit 2, NOT_RUN, ok false: no manifest (a null pin), an incomplete one, a missing or blank evidence hash, an
// incomplete or duplicated set, or a fixture or baseline output that differs from the manifest in any pinned field, the fields named). Each case is decided by the
// dispatched answer: a refusal fails it; unbacked_values must be explicitly empty; every span must re-slice from the stored text to its printed
// words; every accordion today reads must be a C1 section with the same heading and body, in the same order. A C1 section today does not read is
// classified (a), never failed: a nested panel (today skips the outer one and marks the page incomplete) or an ARIA panel (today reads <details> only).
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'
import { loadToday } from './accordion-corpus.mjs'
import { sha, canon, evidenceHashProblems, fixtureDigest, caseEntry, buildManifest, opsBuild, sourcesBuild, gate, notRun, cliPin, quoteOf } from './pinned-manifest.mjs'

const NEED = ['evidence_id', 'evidence_sha256', 'text', 'content_type', 'keys']
export const BASELINE = 'provider-document-structure.ts providerDocumentStructure'
export const BASELINE_SOURCES = ['supabase/functions/coverage-sweep/provider-document-structure.ts']
/** What the manifest pins for this operation (pinned-manifest.mjs checkManifest). A page-level read: the course, when the case names one, or null. */
export const SPEC = { harness: 'accordion', baselineSources: true, identityNullable: ['course_id'], pins: ['content_type', 'field', 'keys', 'rules', 'input', 'expected'] }
const request = (c) => ({ rules: { field: c.field ?? 'aer', keys: c.keys }, input: {} })
const baselineOf = (T, c) => T.providerDocumentStructure(c.text, 1 << 26)
// COORD-S1 release 163 §3 (s2172): a span is re-sliced with the operation's own registered printing (op-accordion printed(): op-html's quote-aware tag
// boundary, S3-Build QA 21 Dec 07:31 LI1), loaded from the same build (O.accordion.printed). The regex copy below is the printing the harness used
// before; it is kept only to count the rows it alone refused (reslice_regex_only), never to decide a row.
const regexPrinted = (m) => m.replace(/<[^>]+>/g, ' ').replace(/&nbsp;|&#160;/gi, ' ').replace(/&amp;/gi, '&').replace(/\s+/g, ' ').trim()
const masked = (h) => h.replace(/<!--[\s\S]*?-->|<(script|style|template|noscript)\b[^>]*>[\s\S]*?<\/\1>/gi, (m) => ' '.repeat(m.length))

export function caseSet(cases) {
  if (!Array.isArray(cases) || !cases.length) return { ok: false, reason: 'no cases' }
  const bad = cases.map((c, i) => [i, NEED.filter((k) => c?.[k] === undefined)]).filter(([, m]) => m.length)
  if (bad.length) return { ok: false, reason: 'incomplete', incomplete: bad }
  const unhashed = evidenceHashProblems(cases)
  if (unhashed.length) return { ok: false, reason: 'evidence hash missing, blank or not a SHA-256', unhashed }
  const ids = cases.map((c) => c.evidence_id)
  const dup = ids.filter((k, i) => ids.indexOf(k) !== i)
  if (dup.length) return { ok: false, reason: 'duplicated', duplicated: dup }
  return { ok: true, count: cases.length, digest: fixtureDigest(cases) }
}

/** The semantic manifest of a complete case set under this build and today's reader (throws on an incomplete set). */
export async function pinManifest(cases, { T, root } = {}) {
  const set = caseSet(cases)
  if (!set.ok) throw Error(`case set ${set.reason}`)
  T = T ?? await loadToday(root)
  return buildManifest(SPEC, { build: { ops: opsBuild(root) }, baseline: { reader: BASELINE, sources: sourcesBuild(BASELINE_SOURCES, root) },
    entries: cases.map((c) => { const { rules, input } = request(c)
      return caseEntry({ key: String(c.evidence_id), evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, text: c.text, identity: { course_id: c.course_id ?? null },
        pins: { content_type: c.content_type, field: rules.field, keys: c.keys, rules, input, expected: baselineOf(T, c) } }) }) })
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
  const kindOf = (s) => (s.kind === 'aria' ? 'aria_panel_today_unread' : s.level > 1 || s.children.length ? 'nested_panel_today_skipped' : 'other')
  const why = [...new Set(extra.map(kindOf))]
  return why.includes('other') ? { equal: false, cls: null, note: 'a C1 section today does not read, unexplained', extra, kindOf } : { equal: false, cls: 'a', note: why.join(','), extra, kindOf }
}

/** Release 206 §2: the proof of an accordion row that is not a match: how many C1 sections differ from today's reading (by kind), and one quoted span
 *  of the new reading from the stored bytes (the first differing section's heading, else today's accordion C1 does not hold, else the first heading). */
export function accordionProof(r, a) {
  const spans = new Map((a.spans ?? []).map((s) => [s.id, s])), extra = r.extra ?? [], kinds = {}
  for (const s of extra) { const k = r.kindOf(s); kinds[k] = (kinds[k] ?? 0) + 1 }
  const first = extra[0] ?? (a.result?.sections ?? [])[0] ?? null
  return { harness: 'accordion', differing_sections: extra.length, kinds, note: r.note ?? null, headings: extra.slice(0, 20).map((s) => String(s.heading ?? '').slice(0, 120)),
    unbacked: Array.isArray(a.unbacked_values) ? a.unbacked_values.length : null, quote: quoteOf(first ? spans.get(first.heading_span) : null) }
}

/** `pinned` is the whole manifest (pinManifest); a null pin, an incomplete manifest or a fixture that differs from it is NOT_RUN (status 2). */
export async function runLedger(cases, { O, T, pinned = null, root } = {}) {
  if (pinned === null || pinned === undefined) return notRun('unpinned run: a complete pinned manifest is required (the pin is null)')
  const set = caseSet(cases)
  if (!set.ok) return notRun(`case set ${set.reason}`, { set })
  T = T ?? await loadToday(root)
  const g = gate(SPEC, pinned, await pinManifest(cases, { T, root }))
  if (!g.ok) return notRun(g.reason, { set, missing: g.missing, differs: g.differs })
  O = O ?? await loadOps()
  const build = `pinned-comparison@${pinned.build.ops}`
  const rows = []
  let failures = 0
  for (const c of cases) {
    const { rules, input } = request(c)
    const a = await O.ops.runOp({ op: 'accordion', op_version: 1, job_id: 'pinned-comparison', item_id: c.evidence_id,
      evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: c.content_type, text: c.text }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input },
      { build, maxBytes: 1 << 26, maxPages: 1 })
    const today = baselineOf(T, c)
    let r = { equal: false, cls: null, note: a.refusal ?? 'not dispatched' }, backed = false, resliced = false, regexOnly = false, proof = null
    if (a.ok === true) {
      backed = Array.isArray(a.unbacked_values) && a.unbacked_values.length === 0
      const src = masked(c.text)
      resliced = (a.spans ?? []).every((s) => O.accordion.printed(src.slice(s.start, s.end)) === s.text)
      regexOnly = resliced && !(a.spans ?? []).every((s) => regexPrinted(src.slice(s.start, s.end)) === s.text)
      r = compare(today, a.result.sections)
      if (!r.equal || !backed || !resliced) proof = accordionProof(r, a)
    }
    if (!(r.equal || r.cls) || !backed || !resliced) failures++
    rows.push({ op: 'accordion', evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, sha256: sha(c.text), manifest: pinned.digest, baseline_reader: 'provider-document-structure.ts providerDocumentStructure',
      baseline_output_digest: sha(canon(today.accordions)), c1_output_digest: a.ok === true ? sha(canon(a.result.sections.map((s) => [s.heading, s.body_text, s.level]))) : null,
      equal: r.equal, class: r.cls, note: r.note, proof, backed, resliced, reslice_regex_only: regexOnly, case_set: set.digest, today_complete: today.complete, c1_complete: a.result?.complete ?? null,
      answer: { ok: a.ok === true, refusal: a.refusal ?? null, key: a.key ?? null, matched: a.result?.matched ?? null, sections: a.result?.sections?.length ?? null, unbacked_values: a.unbacked_values ?? null } })
  }
  return { ok: failures === 0, status: failures ? 1 : 0, rows, set, manifest: pinned.digest }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const pinOnly = process.argv[2] === '--pin'
  const cases = JSON.parse(fs.readFileSync(process.argv[pinOnly ? 3 : 2], 'utf8'))
  if (pinOnly) { console.log(JSON.stringify(await pinManifest(cases), null, 1)); process.exit(0) }
  const p = cliPin('ACCORDION')
  const r = p.error ? { status: 2, rows: [], error: p.error } : await runLedger(cases, { pinned: p.pinned })
  if (r.error) console.error(r.error + ' ' + JSON.stringify({ set: r.set, missing: r.missing, differs: r.differs }))
  else console.error(JSON.stringify({ case_set: r.set.digest, manifest: r.manifest, cases: r.set.count }))
  for (const row of r.rows) console.log(JSON.stringify(row))
  process.exit(r.status)
}
