// Untether-Core C1 pinned comparisons: the semantic case manifest every pinned runner requires before it compares anything (Programme Control
// independent review, 22 Dec 2026 10:16 and 11:16 AEDT, R133). A pin of IDs and text alone let a changed evidence hash, layout, format, code, term,
// start, content type, field, key, base URL, site host, month key or expected legacy answer run under the same digest, and a run with no pin at all.
//
// A manifest pins, for each case: the signed evidence SHA-256 (required, 64 lower-case hex) and the stored text's SHA-256; the course or offering
// identity the operation reads; one digest for every configured context field the operation reads (named per field, so a difference names it), the
// rule set exactly as dispatched (month keys included) and the operation input; and the legacy baseline (today's expected answer, or today's reader
// output on the same bytes). Globally it pins the C1 build (every operation source and shared reader the image carries), the baseline reader, and the
// month keys where the operation reads them. Its digest is the SHA-256 of all of that, so any change to any of it changes the digest.
//
// A runner rejects, before any comparison (status 2, ok false, NOT_RUN and a reason): no pin (null), a pin that is not a complete manifest (a bare
// digest, a missing or blank field, a digest that does not match its own content), a fixture whose evidence hash is missing or blank, and a fixture
// that differs from the pinned manifest in any pinned field (the differences are named).
import fs from 'node:fs'
import crypto from 'node:crypto'
import { join, resolve } from 'node:path'
import { SHARED_READERS } from './fee-compare.mjs'

export const MANIFEST_FORMAT = 'c1-pinned-case-manifest/1'
export const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
export const canon = (v) => Array.isArray(v) ? '[' + v.map(canon).join(',') + ']' : v && typeof v === 'object' ? '{' + Object.keys(v).sort().map((k) => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}' : JSON.stringify(v ?? null)
/** The digest of one pinned value (null, a string, a list or an object; canonical, so key order never matters). */
export const pinOf = (v) => sha(canon(v ?? null))
/** COORD-S1 release 206 §2 (gate C proof): one quoted span of the new reading, at most PROOF_QUOTE_MAX characters, with its offset in the stored copy
 *  and its span id. It goes into the case row's `detail` (database only), never into the public report or the run log. */
export const PROOF_QUOTE_MAX = 200  // fixed: the quote length release 206 §2 sets for the gate C proof
export const quoteOf = (span) => (span && typeof span.text === 'string' ? { text: span.text.slice(0, PROOF_QUOTE_MAX), truncated: span.text.length > PROOF_QUOTE_MAX,
  offset: Number.isInteger(span.start) ? span.start : null, row: Number.isInteger(span.row) ? span.row : null, span: span.id ?? null } : null)
export const isHex64 = (v) => typeof v === 'string' && /^[0-9a-f]{64}$/.test(v)
const present = (v) => v !== undefined && v !== null && String(v).trim() !== ''

/** The C1 build: every operation source and shared reader loadOps copies into the image layout, by path and content digest. */
export function opsBuild(root = process.cwd()) {
  const opsDir = resolve(root, 'cloudflare/reader-burst/container/ops')
  const files = [...fs.readdirSync(opsDir).filter((f) => f.endsWith('.ts')).map((f) => ['ops/' + f, join(opsDir, f)]),
    ...SHARED_READERS.map((f) => ['coverage-sweep/' + f, resolve(root, 'supabase/functions/coverage-sweep', f)])]
  return pinOf(files.sort((a, b) => (a[0] < b[0] ? -1 : 1)).map(([n, p]) => [n, sha(fs.readFileSync(p))]))
}
/** The legacy reader sources a baseline is read with (repository paths), by path and content digest. */
export function sourcesBuild(rels, root = process.cwd()) {
  return pinOf([...rels].sort().map((r) => [r, sha(fs.readFileSync(resolve(root, r)))]))
}

/** Normalised expected terms (each label's white space folded) and start (an ISO date; a midnight UTC timestamp is the same date). */
export const normTerms = (t) => (t == null ? null : (Array.isArray(t) ? t : [t]).map((x) => String(x).replace(/\s+/g, ' ').trim()))
export const normStart = (s) => {
  if (s == null) return null
  const v = String(s).trim(), m = /^(\d{4}-\d{2}-\d{2})(?:[T ]00:00(?::00(?:\.0+)?)?(?:Z|\+00(?::?00)?)?)?$/.exec(v)
  return m ? m[1] : v
}

/** Cases whose signed evidence hash is missing, blank or not a SHA-256 (64 lower-case hex). */
export function evidenceHashProblems(cases) {
  return cases.map((c, i) => [i, c?.evidence_sha256]).filter(([, h]) => !isHex64(h)).map(([i, h]) => ({ case: i, evidence_sha256: h ?? null }))
}

/** A whole-fixture digest: every field of every case, order-free. Changes when anything in any case changes. */
export const fixtureDigest = (cases) => pinOf(cases.map((c) => pinOf(c)).sort())

/** One case entry: its key, evidence and text hashes, identity (readable values) and a digest per pinned field. */
export function caseEntry({ key, evidence_id, evidence_sha256, text, identity, pins }) {
  return { key, evidence_id, evidence_sha256, text_sha256: sha(String(text)), identity, pins: Object.fromEntries(Object.entries(pins).map(([k, v]) => [k, pinOf(v)])) }
}

/** Seal a manifest body: its digest is the SHA-256 of everything else in it. */
export function seal(body) {
  const { digest, ...rest } = body
  return { ...rest, digest: pinOf(rest) }
}

/** The manifest of a case set under a harness spec. */
export function buildManifest(spec, { build, baseline, global = {}, entries }) {
  return seal({ format: MANIFEST_FORMAT, harness: spec.harness, build, baseline, global, count: entries.length,
    cases: [...entries].sort((a, b) => (a.key < b.key ? -1 : a.key > b.key ? 1 : 0)) })
}

/** A pinned manifest is complete, for this harness, and its digest is its content's. */
export function checkManifest(m, spec) {
  if (m === null || m === undefined) return { ok: false, reason: 'unpinned run: a complete pinned manifest is required (the pin is null)' }
  if (typeof m !== 'object' || Array.isArray(m)) return { ok: false, reason: 'pinned manifest incomplete: the pin must be the whole manifest, not a bare digest', missing: ['manifest'] }
  const missing = []
  if (m.format !== MANIFEST_FORMAT) missing.push('format')
  if (m.harness !== spec.harness) missing.push('harness')
  if (!isHex64(m.build?.ops)) missing.push('build.ops')
  if (!present(m.baseline?.reader)) missing.push('baseline.reader')
  if (spec.baselineSources && !isHex64(m.baseline?.sources)) missing.push('baseline.sources')
  for (const g of spec.global ?? []) if (!isHex64(m.global?.[g])) missing.push('global.' + g)
  if (!Array.isArray(m.cases) || !m.cases.length) missing.push('cases')
  else {
    if (m.count !== m.cases.length) missing.push('count')
    m.cases.forEach((e, i) => {
      const at = `cases[${i}]`
      if (!present(e?.key)) missing.push(at + '.key')
      if (!present(e?.evidence_id)) missing.push(at + '.evidence_id')
      if (!isHex64(e?.evidence_sha256)) missing.push(at + '.evidence_sha256')
      if (!isHex64(e?.text_sha256)) missing.push(at + '.text_sha256')
      for (const k of spec.identity ?? []) if (!present(e?.identity?.[k])) missing.push(`${at}.identity.${k}`)
      for (const k of spec.identityNullable ?? []) if (!e?.identity || !(k in e.identity)) missing.push(`${at}.identity.${k}`)
      for (const k of spec.pins) if (!isHex64(e?.pins?.[k])) missing.push(`${at}.pins.${k}`)
    })
    const keys = m.cases.map((e) => e?.key)
    if (keys.some((k, i) => keys.indexOf(k) !== i)) missing.push('cases (a key is pinned twice)')
  }
  if (!isHex64(m.digest)) missing.push('digest')
  if (missing.length) return { ok: false, reason: 'pinned manifest incomplete', missing }
  if (seal(m).digest !== m.digest) return { ok: false, reason: 'pinned manifest digest does not match its content' }
  return { ok: true }
}

/** Every pinned field that differs between the pinned manifest and the fixture's own. */
export function diffManifest(p, a) {
  const out = []
  for (const k of ['format', 'harness']) if (p[k] !== a[k]) out.push(k)
  for (const g of ['build', 'baseline', 'global']) for (const k of new Set([...Object.keys(p[g] ?? {}), ...Object.keys(a[g] ?? {})])) if (canon(p[g]?.[k]) !== canon(a[g]?.[k])) out.push(`${g}.${k}`)
  const pm = new Map(p.cases.map((e) => [e.key, e])), am = new Map(a.cases.map((e) => [e.key, e]))
  for (const k of pm.keys()) if (!am.has(k)) out.push(`case ${k}: pinned, not in the fixture`)
  for (const [k, e] of am) {
    const q = pm.get(k)
    if (!q) { out.push(`case ${k}: in the fixture, not pinned`); continue }
    for (const f of ['evidence_id', 'evidence_sha256', 'text_sha256']) if (canon(q[f]) !== canon(e[f])) out.push(`case ${k}: ${f}`)
    for (const f of new Set([...Object.keys(q.identity ?? {}), ...Object.keys(e.identity ?? {})])) if (canon(q.identity?.[f]) !== canon(e.identity?.[f])) out.push(`case ${k}: identity.${f}`)
    for (const f of new Set([...Object.keys(q.pins ?? {}), ...Object.keys(e.pins ?? {})])) if (q.pins?.[f] !== e.pins?.[f]) out.push(`case ${k}: ${f}`)
  }
  return out
}

/** The gate before any comparison: the pin is a complete manifest and the fixture is exactly the pinned one. */
export function gate(spec, pinned, actual) {
  const chk = checkManifest(pinned, spec)
  if (!chk.ok) return chk
  if (pinned.digest === actual.digest) return { ok: true }
  const differs = diffManifest(pinned, actual)
  return { ok: false, reason: 'the fixture differs from the pinned manifest', differs: differs.length ? differs : ['digest'] }
}

/** NOT_RUN, fail closed: status 2, ok false, no rows. */
export const notRun = (reason, extra = {}) => ({ ok: false, status: 2, rows: [], reason, error: `NOT_RUN: ${reason}`, ...extra })

/** The command line pin: the manifest file (C1_<NAME>_MANIFEST) and its digest given apart (C1_<NAME>_CASESET); both required and equal. */
export function cliPin(name, env = process.env) {
  const file = env[`C1_${name}_MANIFEST`], digest = env[`C1_${name}_CASESET`]
  if (!file || !digest) return { pinned: null, error: `NOT_RUN: unpinned run: C1_${name}_MANIFEST (the manifest file) and C1_${name}_CASESET (its digest) are both required` }
  const m = JSON.parse(fs.readFileSync(file, 'utf8'))
  if (m?.digest !== digest) return { pinned: null, error: `NOT_RUN: the manifest's digest is not C1_${name}_CASESET` }
  return { pinned: m }
}
