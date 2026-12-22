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
// text, its content type, the keys (english.band_list_connectors, all.section_heading_patterns), and optionally band_words, base_url and site_host,
// then
//   node cloudflare/reader-burst/test/c1/pinned-list-compare.mjs cases.json > ledger.jsonl   (C1_LIST_CASESET=<digest> pins the set)
// The case set is checked whole first (exit 2, NOT_RUN, when it is incomplete, duplicated or not the pinned one). Each case is decided by the
// dispatched answer (inline_scope all_blocks, so every paragraph is offered as the database reads every window): a refusal fails it;
// unbacked_values must be explicitly empty; every span must re-slice from the stored text to its words.
import fs from 'node:fs'
import crypto from 'node:crypto'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'
import { loadToday } from './list-corpus.mjs'

const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const canon = (v) => Array.isArray(v) ? '[' + v.map(canon).join(',') + ']' : v && typeof v === 'object' ? '{' + Object.keys(v).sort().map((k) => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}' : JSON.stringify(v ?? null)
const NEED = ['evidence_id', 'text', 'content_type', 'keys']
const printed = (m) => m.replace(/<[^>]+>/g, ' ').replace(/&nbsp;|&#160;/gi, ' ').replace(/&amp;/gi, '&').replace(/\s+/g, ' ').trim()
const masked = (h) => h.replace(/<!--[\s\S]*?-->|<(script|style|template|noscript)\b[^>]*>[\s\S]*?<\/\1>/gi, (m) => ' '.repeat(m.length))
const CODE = /\b([A-Z]{4}\d{4})\b/  // catalogue.ts CODE: today's award-code form, read here only to find today's list awards
const fold = (s) => s.replace(/\s+/g, ' ').trim()

export function caseSet(cases) {
  if (!Array.isArray(cases) || !cases.length) return { ok: false, reason: 'no cases' }
  const bad = cases.map((c, i) => [i, NEED.filter((k) => c?.[k] === undefined)]).filter(([, m]) => m.length)
  if (bad.length) return { ok: false, reason: 'incomplete', incomplete: bad }
  const ids = cases.map((c) => c.evidence_id)
  const dup = ids.filter((k, i) => ids.indexOf(k) !== i)
  if (dup.length) return { ok: false, reason: 'duplicated', duplicated: dup }
  return { ok: true, count: cases.length, digest: sha(canon(cases.map((c) => [c.evidence_id, sha(c.text), canon(c.keys), canon(c.band_words ?? null)]).sort((a, b) => (canon(a) < canon(b) ? -1 : 1)))) }
}

/** catalogue.ts's coded list awards against the C1 items. */
export function compareAwards(T, c, lists) {
  if (c.content_type !== 'text/html') return { checked: 0, diffs: [] }
  const items = lists.filter((l) => l.kind === 'markup').flatMap((l) => l.items.map((it) => ({ ...it, words: fold(T.htmlToText(it.text + (it.tail_text ? ' ' + it.tail_text : ''))) })))
  const liTexts = [...masked(c.text).matchAll(/<li\b[\s\S]*?<\/li>/gi)].map((m) => fold(T.htmlToText(m[0])))
  let checked = 0
  const diffs = []
  for (const a of T.awardSections(c.text, c.base_url ?? 'https://example.invalid/')) {
    const code = a.codes?.[0]
    if (!code || !CODE.test(code) || !liTexts.some((t) => t.includes(code))) continue  // a table row, a heading or a label: not a list read
    checked++
    const it = items.find((x) => x.words.includes(code))
    if (!it) { diffs.push({ code, cls: null, why: 'no C1 item prints the code' }); continue }
    const before = it.words.slice(0, it.words.indexOf(code)), after = it.words.slice(it.words.indexOf(a.codes[a.codes.length - 1]) + a.codes[a.codes.length - 1].length)
    if (before.includes(a.name) && fold(after.replace(/^[\s)\]:,–—-]+/, '')).startsWith(fold(a.value_text))) continue
    diffs.push({ code, cls: it.level > 1 ? 'a' : null, why: it.level > 1 ? 'nested_item_today_merged' : `award "${a.name.slice(0, 60)}" is not this item's words` })
  }
  return { checked, diffs }
}

/** The database band-list runs against the C1 parts. */
export function compareBands(T, c, lists) {
  const words = c.band_words
  const conns = (c.keys['english.band_list_connectors'] ?? []).filter((x) => String(x).trim())
  if (!Array.isArray(words) || !words.length || !conns.length) return { checked: 0, diffs: [] }
  const cnc = '(?:' + words.join('|') + ')', conn = '(' + conns.join('|') + ')'
  const run = T.pgRegex('(' + cnc + '(?:' + conn + cnc + ')+)', true, true), cut = T.pgRegex(conn, true, true)
  const text = c.content_type === 'text/html' ? T.htmlToText(c.text) : c.text
  const seqs = lists.flatMap((l) => (l.kind === 'inline' ? [l.items.map((x) => x.text)] : l.items.filter((x) => x.parts).map((x) => x.parts.map((p) => p.text))))
  let checked = 0
  const diffs = []
  for (const m of text.matchAll(run)) {
    checked++
    const parts = m[0].split(cut).filter((x, i) => i % 2 === 0).map(fold)
    const hit = seqs.some((s) => s.some((_, k) => k + parts.length <= s.length && fold(s[k]).toLowerCase().endsWith(parts[0].toLowerCase())
      && parts.slice(1).every((p, j) => { const w = fold(s[k + 1 + j]).toLowerCase(); return j === parts.length - 2 ? w.startsWith(p.toLowerCase()) : w === p.toLowerCase() })))
    if (!hit) diffs.push({ run: m[0].slice(0, 80), cls: null, why: 'the band run is not C1 parts' })
  }
  return { checked, diffs }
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
    const rules = { field: c.field ?? 'english', keys: c.keys }
    const a = await O.ops.runOp({ op: 'list', op_version: 1, job_id: 'pinned-comparison', item_id: c.evidence_id,
      evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: c.content_type, text: c.text }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: { inline_scope: 'all_blocks' } },
      { build: 'pinned-comparison', maxBytes: 1 << 26, maxPages: 1 })
    let equal = false, cls = null, note = a.refusal ?? 'not dispatched', backed = false, resliced = false, awards = null, bands = null, central = null
    if (a.ok === true) {
      backed = Array.isArray(a.unbacked_values) && a.unbacked_values.length === 0
      const src = c.content_type === 'text/html' ? masked(c.text) : c.text
      resliced = (a.spans ?? []).every((s) => (c.content_type === 'text/html' ? printed(src.slice(s.start, s.end)) : fold(src.slice(s.start, s.end))) === s.text)
      awards = compareAwards(T, c, a.result.lists)
      bands = compareBands(T, c, a.result.lists)
      const diffs = [...awards.diffs, ...bands.diffs]
      equal = diffs.length === 0
      cls = !equal && diffs.every((d) => d.cls === 'a') ? 'a' : null
      note = equal ? null : [...new Set(diffs.map((d) => d.why))].join(',')
      if (c.site_host) {
        const links = a.result.lists.flatMap((l) => l.items.flatMap((it) => (it.links ?? []).map((k) => { try { return { url: new URL(k.href, c.base_url ?? `https://${c.site_host}/`).href, title: k.text } } catch { return null } }))).filter(Boolean)
        central = T.centralCandidates(links, c.site_host).map((x) => [x.kind, x.url, x.score])
      }
    }
    if (!(equal || cls) || !backed || !resliced) failures++
    rows.push({ op: 'list', evidence_id: c.evidence_id, sha256: sha(c.text), baseline_reader: 'catalogue.ts awardSections; band-list wording of security.ielts_named_block_v1 and security.english_test_named_block_v1',
      baseline_output_digest: sha(canon([awards, bands])), c1_output_digest: a.ok === true ? sha(canon(a.result.lists.map((l) => [l.kind, l.heading, l.items.map((x) => [x.text, x.level, x.parent, (x.parts ?? []).map((p) => p.text)])]))) : null,
      equal, class: cls, note, backed, resliced, case_set: set.digest, awards_checked: awards?.checked ?? null, band_runs_checked: bands?.checked ?? null, central_candidates: central,
      answer: { ok: a.ok === true, refusal: a.refusal ?? null, key: a.key ?? null, lists: a.result?.lists?.length ?? null, matched: a.result?.matched ?? null, complete: a.result?.complete ?? null, unbacked_values: a.unbacked_values ?? null } })
  }
  return { status: failures ? 1 : 0, rows, set }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const r = await runLedger(JSON.parse(fs.readFileSync(process.argv[2], 'utf8')), { pinned: process.env.C1_LIST_CASESET || null })
  if (r.error) console.error(r.error + (r.set ? ' ' + JSON.stringify(r.set) : ''))
  else console.error(JSON.stringify({ case_set: r.set.digest, cases: r.set.count }))
  for (const row of r.rows) console.log(JSON.stringify(row))
  process.exit(r.status)
}
