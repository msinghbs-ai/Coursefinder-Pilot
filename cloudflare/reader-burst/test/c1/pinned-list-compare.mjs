// Untether-Core C1 list: the comparison on pinned stored evidence (C1 spec §7 and §10; QA-1 fixture families). Run by S1-Build.
// Today's list reads run here on the same stored bytes; no database is read:
//   - catalogue.ts awardSections: a list item that names an award code is one award (name before the code, value words after it). Each such award must
//     be read by a C1 item that prints the code, the name before it and the value words after it. catalogue.ts takes an outer item only up to its
//     first nested </li>, so an award it names from a parent's and a child's words together is classified (a) nested_item_today_merged.
//   - the database band-list wording (security.ielts_named_block_v1, security.english_test_named_block_v1): a run of the case's band words joined by
//     english.band_list_connectors ((cnc)(?:(conn)(cnc))+, the connectors built as security.reader_rule_regex_v1(…, 'alternation')) in the page text.
//     Each run must be C1 parts in order: its middle parts exactly, its first part the end of a C1 part (the C1 part keeps the words before it) and its
//     last part the start of one (the C1 part keeps the words after it, a full stop for example).
//   - central.ts reads a site map's link list, never a page's list: its candidates from the C1 items' links are recorded, never failed.
// For each stored page S1-Build saves a local case file (kept out of the repository: it holds a university's page) with: evidence_id, the stored
// text, its content type, the keys (english.band_list_connectors, all.section_heading_patterns), the signed evidence_sha256 of the stored copy, and
// optionally the field (english), band_words, base_url and site_host. Pin the set (Programme Control 22 Dec 2026 10:16 and 11:16, R133): per case the
// signed evidence SHA-256 and the stored text's, and a digest of the content type, the field, the keys, the band words, the base URL, the site host
// (each pinned, null when the case has none), the rules and input as dispatched and today's readings of the same bytes (the legacy baseline: the coded
// list awards and the band-list runs); globally the C1 build and the baseline readers' sources:
//   node cloudflare/reader-burst/test/c1/pinned-list-compare.mjs --pin cases.json > manifest.json
//   C1_LIST_MANIFEST=manifest.json C1_LIST_CASESET=<its digest> node cloudflare/reader-burst/test/c1/pinned-list-compare.mjs cases.json > ledger.jsonl
// The case set is checked whole first (exit 2, NOT_RUN, ok false: no manifest (a null pin), an incomplete one, a missing or blank evidence hash, an
// incomplete or duplicated set, or a fixture or baseline output that differs from the manifest in any pinned field, the fields named). Each case is decided by the
// dispatched answer (inline_scope all_blocks, so every paragraph is offered as the database reads every window): a refusal fails it;
// unbacked_values must be explicitly empty; every span must re-slice from the stored text to its words.
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'
import { loadToday } from './list-corpus.mjs'
import { sha, canon, evidenceHashProblems, fixtureDigest, caseEntry, buildManifest, opsBuild, sourcesBuild, gate, notRun, cliPin, quoteOf } from './pinned-manifest.mjs'

const NEED = ['evidence_id', 'evidence_sha256', 'text', 'content_type', 'keys']
export const BASELINE = 'catalogue.ts awardSections; band-list wording of security.ielts_named_block_v1 and security.english_test_named_block_v1'
export const BASELINE_SOURCES = ['supabase/functions/coverage-sweep/catalogue.ts', 'supabase/functions/coverage-sweep/central.ts', 'supabase/functions/coverage-sweep/extract.ts',
  'supabase/functions/coverage-sweep/d74-proof.ts']
/** What the manifest pins for this operation (pinned-manifest.mjs checkManifest). A page-level read: the course, when the case names one, or null. */
export const SPEC = { harness: 'list', baselineSources: true, identityNullable: ['course_id'],
  pins: ['content_type', 'field', 'keys', 'band_words', 'base_url', 'site_host', 'rules', 'input', 'expected'] }
const request = (c) => ({ rules: { field: c.field ?? 'english', keys: c.keys }, input: { inline_scope: 'all_blocks' } })
// COORD-S1 release 163 §3 (s2172): a span is re-sliced with the operation's own registered printing (op-accordion printed(): op-html's quote-aware tag
// boundary, S3-Build QA 21 Dec 07:31 LI1), loaded from the same build (O.accordion.printed). The regex copy below is the printing the harness used
// before; it is kept only to count the rows it alone refused (reslice_regex_only), never to decide a row.
const regexPrinted = (m) => m.replace(/<[^>]+>/g, ' ').replace(/&nbsp;|&#160;/gi, ' ').replace(/&amp;/gi, '&').replace(/\s+/g, ' ').trim()
const masked = (h) => h.replace(/<!--[\s\S]*?-->|<(script|style|template|noscript)\b[^>]*>[\s\S]*?<\/\1>/gi, (m) => ' '.repeat(m.length))
const CODE = /\b([A-Z]{4}\d{4})\b/  // catalogue.ts CODE: today's award-code form, read here only to find today's list awards
const fold = (s) => s.replace(/\s+/g, ' ').trim()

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

/** The database band-list runs in the case's page text (null when the case names no band words or connectors). */
function bandRuns(T, c) {
  const words = c.band_words
  const conns = (c.keys['english.band_list_connectors'] ?? []).filter((x) => String(x).trim())
  if (!Array.isArray(words) || !words.length || !conns.length) return null
  const cnc = '(?:' + words.join('|') + ')', conn = '(' + conns.join('|') + ')'
  const run = T.pgRegex('(' + cnc + '(?:' + conn + cnc + ')+)', true, true), cut = T.pgRegex(conn, true, true)
  const text = c.content_type === 'text/html' ? T.htmlToText(c.text) : c.text
  return { cut, runs: [...text.matchAll(run)].map((m) => m[0]) }
}
/** Today's readings of the case's bytes, independent of the operation's answer (the pinned legacy baseline). */
function baselineOf(T, c) {
  return { awards: c.content_type === 'text/html' ? T.awardSections(c.text, c.base_url ?? 'https://example.invalid/') : null, band_runs: bandRuns(T, c)?.runs ?? null }
}

/** The semantic manifest of a complete case set under this build and today's readers (throws on an incomplete set). */
export async function pinManifest(cases, { T, root } = {}) {
  const set = caseSet(cases)
  if (!set.ok) throw Error(`case set ${set.reason}`)
  T = T ?? await loadToday(root)
  return buildManifest(SPEC, { build: { ops: opsBuild(root) }, baseline: { reader: BASELINE, sources: sourcesBuild(BASELINE_SOURCES, root) },
    entries: cases.map((c) => { const { rules, input } = request(c)
      return caseEntry({ key: String(c.evidence_id), evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, text: c.text, identity: { course_id: c.course_id ?? null },
        pins: { content_type: c.content_type, field: rules.field, keys: c.keys, band_words: c.band_words ?? null, base_url: c.base_url ?? null, site_host: c.site_host ?? null,
          rules, input, expected: baselineOf(T, c) } }) }) })
}

/** Release 206 §3 (S1-Acceptance finding B): the block catalogue.ts took each coded award from, by its key, as awardSections keeps it (its own block
 *  rule: a table row or list item whose words print a code, the name before the first code at least 6 characters, the first block per code kept).
 *  A tag map of fewer than two awards means today read the page by headings, so no award of it is a list read. */
export function todayAwardBlocks(T, html) {
  const m = html.match(/<main[\s\S]*?<\/main>/i), main = m && m[0].length > 400 ? m[0] : html
  const tags = new Map()
  for (const b of main.matchAll(/<(tr|li)\b[\s\S]*?<\/\1>/gi)) {
    const text = fold(T.htmlToText(b[0])), codes = [...new Set([...text.matchAll(new RegExp(CODE.source, 'g'))].map((x) => x[1]))]
    if (!codes.length) continue
    const name = text.slice(0, text.indexOf(codes[0])).replace(/[\s(\[–—:-]+$/, '').trim().split(/\s{2,}|\|/).pop().trim()
    if (name.length < 6) continue
    if (!tags.has(codes[0])) tags.set(codes[0], b[1].toLowerCase())
  }
  return tags.size < 2 ? new Map() : tags
}

/** catalogue.ts's coded list awards against the C1 items. Only an award today took from a list item is a list read (release 206 §3: an award today
 *  took from a table row is not compared with a list item that prints the same code); it is equal when any C1 item printing its code carries its
 *  name before the code and its value words after it. */
export function compareAwards(T, c, lists) {
  if (c.content_type !== 'text/html') return { checked: 0, diffs: [] }
  const items = lists.filter((l) => l.kind === 'markup').flatMap((l) => l.items.map((it) => ({ ...it, words: fold(T.htmlToText(it.text + (it.tail_text ? ' ' + it.tail_text : ''))) })))
  const from = todayAwardBlocks(T, c.text)
  let checked = 0
  const diffs = []
  for (const a of T.awardSections(c.text, c.base_url ?? 'https://example.invalid/')) {
    const code = a.codes?.[0]
    if (!code || !CODE.test(code) || from.get(a.key) !== 'li') continue  // a table row, a heading or a label: not a list read
    checked++
    const last = a.codes[a.codes.length - 1]
    const fits = (it) => it.words.slice(0, it.words.indexOf(code)).includes(a.name)
      && fold(it.words.slice(it.words.indexOf(last) + last.length).replace(/^[\s)\]:,–—-]+/, '')).startsWith(fold(a.value_text))
    const printing = items.filter((x) => x.words.includes(code))
    if (!printing.length) { diffs.push({ code, cls: null, why: 'no C1 item prints the code' }); continue }
    if (printing.some(fits)) continue
    const it = printing[0]
    diffs.push({ code, cls: it.level > 1 ? 'a' : null, why: it.level > 1 ? 'nested_item_today_merged' : `award "${a.name.slice(0, 60)}" is not this item's words`, span: it.span ?? null })
  }
  return { checked, diffs }
}

/** The database band-list runs against the C1 parts. */
export function compareBands(T, c, lists) {
  const b = bandRuns(T, c)
  if (!b) return { checked: 0, diffs: [] }
  const { cut } = b
  const seqs = lists.flatMap((l) => (l.kind === 'inline' ? [l.items.map((x) => x.text)] : l.items.filter((x) => x.parts).map((x) => x.parts.map((p) => p.text))))
  let checked = 0
  const diffs = []
  for (const m0 of b.runs) {
    checked++
    const parts = m0.split(cut).filter((x, i) => i % 2 === 0).map(fold)
    const hit = seqs.some((s) => s.some((_, k) => k + parts.length <= s.length && fold(s[k]).toLowerCase().endsWith(parts[0].toLowerCase())
      && parts.slice(1).every((p, j) => { const w = fold(s[k + 1 + j]).toLowerCase(); return j === parts.length - 2 ? w.startsWith(p.toLowerCase()) : w === p.toLowerCase() })))
    if (!hit) diffs.push({ run: m0.slice(0, 80), cls: null, why: 'the band run is not C1 parts' })
  }
  return { checked, diffs }
}

/** Release 206 §2: the proof of a list row that is not a match: how many awards or band runs differ, each kind of note (award words, nested item,
 *  band run) with its count, and one quoted item of the new reading (the first differing award's C1 item, else the first item it read). */
export function listProof(diffs, a) {
  const notes = {}
  for (const d of diffs) { const k = d.cls === 'a' ? 'nested' : /^award /.test(d.why) ? 'award_words' : /no C1 item/.test(d.why) ? 'no_item' : 'band_run'; notes[k] = (notes[k] ?? 0) + 1 }
  const spans = new Map((a.spans ?? []).map((s) => [s.id, s]))
  const first = diffs.find((d) => d.span && spans.has(d.span))?.span ?? (a.result?.lists ?? []).flatMap((l) => l.items.map((x) => x.span)).find((id) => spans.has(id))
  return { harness: 'list', differing_items: diffs.length, notes, unbacked: Array.isArray(a.unbacked_values) ? a.unbacked_values.length : null, quote: quoteOf(spans.get(first)) }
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
    const a = await O.ops.runOp({ op: 'list', op_version: 1, job_id: 'pinned-comparison', item_id: c.evidence_id,
      evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: c.content_type, text: c.text }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input },
      { build, maxBytes: 1 << 26, maxPages: 1 })
    let equal = false, cls = null, note = a.refusal ?? 'not dispatched', backed = false, resliced = false, regexOnly = false, awards = null, bands = null, central = null, proof = null
    if (a.ok === true) {
      backed = Array.isArray(a.unbacked_values) && a.unbacked_values.length === 0
      const src = c.content_type === 'text/html' ? masked(c.text) : c.text
      const slice = (p) => (a.spans ?? []).every((s) => (c.content_type === 'text/html' ? p(src.slice(s.start, s.end)) : fold(src.slice(s.start, s.end))) === s.text)
      resliced = slice(O.accordion.printed)
      regexOnly = resliced && !slice(regexPrinted)
      awards = compareAwards(T, c, a.result.lists)
      bands = compareBands(T, c, a.result.lists)
      const diffs = [...awards.diffs, ...bands.diffs]
      equal = diffs.length === 0
      cls = !equal && diffs.every((d) => d.cls === 'a') ? 'a' : null
      note = equal ? null : [...new Set(diffs.map((d) => d.why))].join(',')
      if (!equal || !backed || !resliced) proof = listProof(diffs, a)
      if (c.site_host) {
        const links = a.result.lists.flatMap((l) => l.items.flatMap((it) => (it.links ?? []).map((k) => { try { return { url: new URL(k.href, c.base_url ?? `https://${c.site_host}/`).href, title: k.text } } catch { return null } }))).filter(Boolean)
        central = T.centralCandidates(links, c.site_host).map((x) => [x.kind, x.url, x.score])
      }
    }
    if (!(equal || cls) || !backed || !resliced) failures++
    rows.push({ op: 'list', evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, sha256: sha(c.text), manifest: pinned.digest, baseline_reader: BASELINE,
      baseline_output_digest: sha(canon([awards, bands])), c1_output_digest: a.ok === true ? sha(canon(a.result.lists.map((l) => [l.kind, l.heading, l.items.map((x) => [x.text, x.level, x.parent, (x.parts ?? []).map((p) => p.text)])]))) : null,
      equal, class: cls, note, proof, backed, resliced, reslice_regex_only: regexOnly, case_set: set.digest, awards_checked: awards?.checked ?? null, band_runs_checked: bands?.checked ?? null, central_candidates: central,
      answer: { ok: a.ok === true, refusal: a.refusal ?? null, key: a.key ?? null, lists: a.result?.lists?.length ?? null, matched: a.result?.matched ?? null, complete: a.result?.complete ?? null, unbacked_values: a.unbacked_values ?? null } })
  }
  return { ok: failures === 0, status: failures ? 1 : 0, rows, set, manifest: pinned.digest }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const pinOnly = process.argv[2] === '--pin'
  const cases = JSON.parse(fs.readFileSync(process.argv[pinOnly ? 3 : 2], 'utf8'))
  if (pinOnly) { console.log(JSON.stringify(await pinManifest(cases), null, 1)); process.exit(0) }
  const p = cliPin('LIST')
  const r = p.error ? { status: 2, rows: [], error: p.error } : await runLedger(cases, { pinned: p.pinned })
  if (r.error) console.error(r.error + ' ' + JSON.stringify({ set: r.set, missing: r.missing, differs: r.differs }))
  else console.error(JSON.stringify({ case_set: r.set.digest, manifest: r.manifest, cases: r.set.count }))
  for (const row of r.rows) console.log(JSON.stringify(row))
  process.exit(r.status)
}
