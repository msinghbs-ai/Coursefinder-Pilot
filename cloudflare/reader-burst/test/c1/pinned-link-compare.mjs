// Untether-Core C1 official course link identity: the rolled-back comparison on pinned stored evidence (UI-10 order 3; PC 06:16; QA-1 11:14).
// Run by S1-Build. Today's answer is security.d74_link_proofs_v1(provider, year, limit) (read-only, STABLE): one row a course and kind, with its stored
// copy, address, basis and reason. For each row, S1-Build saves a local case file (kept out of the repository: it names courses) with:
//   op facts the dispatcher would send (input of official_link_identity: kind, source_url, fixed_url for rebind and course_url, year, course {id,
//   codes, title}, code_owners, title_owners, identifiers, code_pattern, hosts, views, international_views, max_codes, head_chars, max_chars), the
//   university's link rule keys (all.official_link_bases, the six link pattern keys, all.feed_page_template), the copy's stored bytes as text with its
//   content type and sha256, and today = { basis, reason, url } from the row.
//   node cloudflare/reader-burst/test/c1/pinned-link-compare.mjs cases.json > ledger.jsonl   (C1_LINK_CASESET=<digest> pins the set)
// The case set is checked whole first. Each case is decided by the dispatched answer: a refusal fails it; the answer needs an explicit empty
// unbacked_values; its address and basis must equal today's, and its reason must equal today's where today's reason is a reading one (a page check,
// IDENTITY_UNPROVED, LINK_DATA_COPY_NO_TEMPLATE) and be empty where today's is the dispatcher's (a lock, Layer 4, a filled or held link, ROW_VERIFIED).
import fs from 'node:fs'
import crypto from 'node:crypto'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'

const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const canon = (v) => Array.isArray(v) ? '[' + v.map(canon).join(',') + ']' : v && typeof v === 'object' ? '{' + Object.keys(v).sort().map((k) => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}' : JSON.stringify(v ?? null)
export const READING_REASONS = ['LINK_NOT_OWN_HOST', 'DOMESTIC_VIEW_SELECTED', 'LINK_NOT_FOUND_PAGE', 'LINK_SEARCH_PAGE', 'LINK_QUERY_PAGE', 'LINK_OLD_YEAR',
  'LINK_NOT_COURSE_PAGE', 'LINK_NOT_PAGE_OF_RECORD', 'IDENTITY_UNPROVED', 'LINK_DATA_COPY_NO_TEMPLATE']
const NEED = ['evidence_id', 'text', 'content_type', 'facts', 'keys', 'today']

export function caseSet(cases) {
  if (!Array.isArray(cases) || !cases.length) return { ok: false, reason: 'no cases' }
  const bad = cases.map((c, i) => [i, NEED.filter((k) => c?.[k] === undefined)]).filter(([, m]) => m.length)
  if (bad.length) return { ok: false, reason: 'incomplete', incomplete: bad }
  const keys = cases.map((c) => `${c.evidence_id}|${c.facts?.course?.id}|${c.facts?.kind}`)
  const dup = keys.filter((k, i) => keys.indexOf(k) !== i)
  if (dup.length) return { ok: false, reason: 'duplicated', duplicated: dup }
  return { ok: true, count: cases.length, digest: sha(canon(cases.map((c) => [c.evidence_id, c.facts.course.id, c.facts.kind, sha(c.text)]).sort((a, b) => (canon(a) < canon(b) ? -1 : 1)))) }
}

export async function runLedger(cases, { O, pinned = null } = {}) {
  const set = caseSet(cases)
  if (!set.ok) return { status: 2, rows: [], error: `NOT_RUN: case set ${set.reason}`, set }
  if (pinned && pinned !== set.digest) return { status: 2, rows: [], error: 'NOT_RUN: the case set is not the pinned one', set }
  O = O ?? await loadOps()
  const rows = []
  let failures = 0
  for (const c of cases) {
    const rules = { field: 'all', keys: c.keys }
    const a = await O.ops.runOp({ op: 'official_link_identity', op_version: 1, job_id: 'pinned-comparison', item_id: `${c.evidence_id}:${c.facts.course.id}:${c.facts.kind}`,
      evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: c.content_type, text: c.text }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: c.facts },
      { build: 'pinned-comparison', maxBytes: 1 << 26, maxPages: 1 })
    let equal = false, backed = false, mine = null
    if (a.ok === true) {
      backed = Array.isArray(a.unbacked_values) && a.unbacked_values.length === 0
      const r = a.result
      mine = r.hold ? { url: null, basis: null, reason: r.hold } : { url: r.link_url, basis: r.basis, reason: r.reason }
      const t = c.today, reading = READING_REASONS.includes(t.reason)
      equal = (mine.url ?? null) === (t.url ?? null) && (mine.basis ?? null) === (t.basis ?? null) && (reading ? mine.reason === t.reason : mine.reason === null)
    }
    if (!equal || !backed) failures++
    rows.push({ op: 'official_link_identity', evidence_id: c.evidence_id, course: c.facts.course.id, kind: c.facts.kind, text_sha256: sha(c.text), case_set: set.digest,
      today: c.today, c1: mine, equal, backed, dispatched: a.ok === true,
      answer: { ok: a.ok === true, result: a.result ?? null, refusal: a.refusal ?? null, key: a.key ?? null, detail: a.detail ?? null, spans: a.spans ?? [], unbacked_values: a.unbacked_values ?? null, request: a.request } })
  }
  return { status: failures ? 1 : 0, rows, set }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const r = await runLedger(JSON.parse(fs.readFileSync(process.argv[2], 'utf8')), { pinned: process.env.C1_LINK_CASESET || null })
  if (r.error) console.error(r.error + (r.set ? ' ' + JSON.stringify(r.set) : ''))
  else console.error(JSON.stringify({ case_set: r.set.digest, cases: r.set.count }))
  for (const row of r.rows) console.log(JSON.stringify(row))
  process.exit(r.status)
}
