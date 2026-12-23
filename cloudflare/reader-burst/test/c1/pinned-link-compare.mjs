// Untether-Core C1 official course link identity: the rolled-back comparison on pinned stored evidence (UI-10 order 3; PC 06:16; QA-1 11:14).
// Run by S1-Build. Today's answer is security.d74_link_proofs_v1(provider, year, limit) (read-only, STABLE): one row a course and kind, with its stored
// copy, address, basis and reason. For each row, S1-Build saves a local case file (kept out of the repository: it names courses) with:
//   op facts the dispatcher would send (input of official_link_identity: kind, source_url, fixed_url for rebind and course_url, year, course {id,
//   codes, title}, code_owners, title_owners, identifiers, code_pattern, hosts, views, international_views, max_codes, head_chars, max_chars), the
//   university's link rule keys (all.official_link_bases, the six link pattern keys, all.feed_page_template), the copy's stored bytes as text with its
//   content type and sha256, and today = { basis, reason, url } from the row.
//   and the signed evidence_sha256 of the stored copy. Pin the set (Programme Control 22 Dec 2026 10:16 and 11:16, R133): per case the signed evidence
//   SHA-256 and the stored text's, the course and kind, and a digest of the content type, the link rule keys, the course's own codes and title, its
//   own addresses (source_url, fixed_url, course_url), the hosts, the year, every other fact, the rules and input as dispatched and today's answer;
//   globally the C1 build and the baseline function:
//     node cloudflare/reader-burst/test/c1/pinned-link-compare.mjs --pin cases.json > manifest.json
//     C1_LINK_MANIFEST=manifest.json C1_LINK_CASESET=<its digest> node cloudflare/reader-burst/test/c1/pinned-link-compare.mjs cases.json > ledger.jsonl
//   No manifest (a null pin), an incomplete one, a missing or blank evidence hash, or a fixture that differs from the manifest in any pinned field
//   is NOT_RUN (exit 2, ok false, the reason and the differing fields named) before anything is compared.
// The case set is checked whole first. Each case is decided by the dispatched answer: a refusal fails it; the answer needs an explicit empty
// unbacked_values; its address and basis must equal today's, and its reason must equal today's where today's reason is a reading one (a page check,
// IDENTITY_UNPROVED, LINK_DATA_COPY_NO_TEMPLATE) and be empty where today's is the dispatcher's (a lock, Layer 4, a filled or held link, ROW_VERIFIED).
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'
import { sha, evidenceHashProblems, fixtureDigest, caseEntry, buildManifest, opsBuild, gate, notRun, cliPin } from './pinned-manifest.mjs'

export const READING_REASONS = ['LINK_NOT_OWN_HOST', 'DOMESTIC_VIEW_SELECTED', 'LINK_NOT_FOUND_PAGE', 'LINK_SEARCH_PAGE', 'LINK_QUERY_PAGE', 'LINK_OLD_YEAR',
  'LINK_NOT_COURSE_PAGE', 'LINK_NOT_PAGE_OF_RECORD', 'IDENTITY_UNPROVED', 'LINK_DATA_COPY_NO_TEMPLATE']
const NEED = ['evidence_id', 'evidence_sha256', 'text', 'content_type', 'facts', 'keys', 'today']
export const BASELINE = 'security.d74_link_proofs_v1'
/** What the manifest pins for this operation (pinned-manifest.mjs checkManifest). */
export const SPEC = { harness: 'official_link_identity', identity: ['course_id', 'kind'], identityNullable: ['year'],
  pins: ['content_type', 'keys', 'kind', 'course', 'own_codes', 'own_title', 'own_address', 'hosts', 'year', 'facts', 'rules', 'input', 'expected', 'pdf'] }
// A stored PDF copy (Untether-Equivalence, release 148 item 4, eighth part): the case carries its positioned pages (`pages`, read by the container's own
// extraction) as its text (their canonical JSON) and `pdf` = { doc_pages, max_pages, extractor }, pinned; the operation reads the pages through the
// same PDF context the container gives it (op-index: answerPdf with pdfPositioned). Every other copy pins `pdf` as null.
const keyOf = (c) => `${c.evidence_id}|${c.facts?.course?.id}|${c.facts?.kind}`

export function caseSet(cases) {
  if (!Array.isArray(cases) || !cases.length) return { ok: false, reason: 'no cases' }
  const bad = cases.map((c, i) => [i, [...NEED.filter((k) => c?.[k] === undefined), ...(c?.facts && (c.facts.course?.id == null || c.facts.kind == null) ? ['facts.course.id or facts.kind'] : [])]]).filter(([, m]) => m.length)
  if (bad.length) return { ok: false, reason: 'incomplete', incomplete: bad }
  const unhashed = evidenceHashProblems(cases)
  if (unhashed.length) return { ok: false, reason: 'evidence hash missing, blank or not a SHA-256', unhashed }
  const keys = cases.map(keyOf)
  const dup = keys.filter((k, i) => keys.indexOf(k) !== i)
  if (dup.length) return { ok: false, reason: 'duplicated', duplicated: dup }
  return { ok: true, count: cases.length, digest: fixtureDigest(cases) }
}

/** The semantic manifest of a complete case set under this build (throws on an incomplete set). */
export async function pinManifest(cases, { root } = {}) {
  const set = caseSet(cases)
  if (!set.ok) throw Error(`case set ${set.reason}`)
  return buildManifest(SPEC, { build: { ops: opsBuild(root) }, baseline: { reader: BASELINE },
    entries: cases.map((c) => { const f = c.facts, rules = { field: 'all', keys: c.keys }
      return caseEntry({ key: keyOf(c), evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, text: c.text,
        identity: { course_id: f.course.id, kind: f.kind, year: f.year ?? null },
        pins: { content_type: c.content_type, keys: c.keys, kind: f.kind, course: f.course, own_codes: f.course.codes ?? null, own_title: f.course.title ?? null,
          own_address: { source_url: f.source_url ?? null, fixed_url: f.fixed_url ?? null, course_url: f.course_url ?? null }, hosts: f.hosts ?? null,
          year: f.year ?? null, facts: f, rules, input: f, expected: c.today, pdf: c.pdf ?? null } }) }) })
}

/** `pinned` is the whole manifest (pinManifest); a null pin, an incomplete manifest or a fixture that differs from it is NOT_RUN (status 2). */
export async function runLedger(cases, { O, pinned = null, root } = {}) {
  if (pinned === null || pinned === undefined) return notRun('unpinned run: a complete pinned manifest is required (the pin is null)')
  const set = caseSet(cases)
  if (!set.ok) return notRun(`case set ${set.reason}`, { set })
  const g = gate(SPEC, pinned, await pinManifest(cases, { root }))
  if (!g.ok) return notRun(g.reason, { set, missing: g.missing, differs: g.differs })
  O = O ?? await loadOps()
  const build = `pinned-comparison@${pinned.build.ops}`
  const rows = []
  let failures = 0
  for (const c of cases) {
    const rules = { field: 'all', keys: c.keys }
    const a = await O.ops.runOp({ op: 'official_link_identity', op_version: 1, job_id: 'pinned-comparison', item_id: `${c.evidence_id}:${c.facts.course.id}:${c.facts.kind}`,
      evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: c.content_type, text: c.text }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: c.facts },
      { build, maxBytes: 1 << 26, maxPages: c.pdf ? Number(c.pdf.max_pages) : 1,
        ...(c.pdf && Array.isArray(c.pages) ? { pdfPositioned: async (_bytes, n) => ({ numPages: c.pdf.doc_pages, pages: c.pages.slice(0, n) }) } : {}) })
    let equal = false, backed = false, mine = null
    if (a.ok === true) {
      backed = Array.isArray(a.unbacked_values) && a.unbacked_values.length === 0
      const r = a.result
      mine = r.hold ? { url: null, basis: null, reason: r.hold } : { url: r.link_url, basis: r.basis, reason: r.reason }
      const t = c.today, reading = READING_REASONS.includes(t.reason)
      equal = (mine.url ?? null) === (t.url ?? null) && (mine.basis ?? null) === (t.basis ?? null) && (reading ? mine.reason === t.reason : mine.reason === null)
    }
    if (!equal || !backed) failures++
    rows.push({ op: 'official_link_identity', evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, course: c.facts.course.id, kind: c.facts.kind, text_sha256: sha(c.text),
      case_set: set.digest, manifest: pinned.digest, today: c.today, c1: mine, equal, backed, dispatched: a.ok === true,
      answer: { ok: a.ok === true, result: a.result ?? null, refusal: a.refusal ?? null, key: a.key ?? null, detail: a.detail ?? null, spans: a.spans ?? [], unbacked_values: a.unbacked_values ?? null, request: a.request } })
  }
  return { ok: failures === 0, status: failures ? 1 : 0, rows, set, manifest: pinned.digest }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const pinOnly = process.argv[2] === '--pin'
  const cases = JSON.parse(fs.readFileSync(process.argv[pinOnly ? 3 : 2], 'utf8'))
  if (pinOnly) { console.log(JSON.stringify(await pinManifest(cases), null, 1)); process.exit(0) }
  const p = cliPin('LINK')
  const r = p.error ? { status: 2, rows: [], error: p.error } : await runLedger(cases, { pinned: p.pinned })
  if (r.error) console.error(r.error + ' ' + JSON.stringify({ set: r.set, missing: r.missing, differs: r.differs }))
  else console.error(JSON.stringify({ case_set: r.set.digest, manifest: r.manifest, cases: r.set.count }))
  for (const row of r.rows) console.log(JSON.stringify(row))
  process.exit(r.status)
}
