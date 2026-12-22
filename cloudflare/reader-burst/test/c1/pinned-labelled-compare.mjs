// Untether-Core C1 labelled value: the comparison on pinned stored evidence (C1 spec §6 and §10; QA-1 fixture family 6). Run by S1-Build.
// Today's readers of the same rule keys are pure TypeScript readers, so both run here on the same stored bytes; no database is read:
//   - the page text: ondemand.ts prepareText (text-prep-v3, after readPageText drops comments) must be exactly the text the operation reads;
//   - durations: d74-proof.ts durationChecks on that text (all.duration_patterns, all.duration_unit_words): the same distinct number-and-unit pairs,
//     the same smallest value, unit and first quote;
//   - delivery: d74-proof.ts deliveryChecks (all.delivery_*): the same modes and the same count of unmapped mode words;
//   - amounts: every amount the operation reads is the amount today's ondemand.ts feeAmount reads from the same printed words.
// The labels (fees.autobuild_label_patterns, intakes.autobuild_label_patterns) have no reader today that reads a value with them (the autobuilder
// mines patterns from them); their values are counted in the row, checked by their spans and amounts, never compared with nothing.
// For each stored page S1-Build saves a local case file (kept out of the repository: it holds a university's page) with: evidence_id, the stored
// text, its content type, the field and the university's keys for this operation, then
//   node cloudflare/reader-burst/test/c1/pinned-labelled-compare.mjs cases.json > ledger.jsonl   (C1_LABELLED_CASESET=<digest> pins the set)
// The case set is checked whole first (exit 2, NOT_RUN, when it is incomplete, duplicated or not the pinned one). A refusal, a span that does not
// re-slice (today's prepareText of the stored stretch) or a difference fails the case (exit 1). Nothing is written anywhere.
import fs from 'node:fs'
import crypto from 'node:crypto'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'
import { loadToday } from './labelled-corpus.mjs'

const sha = (b) => crypto.createHash('sha256').update(b).digest('hex')
const canon = (v) => Array.isArray(v) ? '[' + v.map(canon).join(',') + ']' : v && typeof v === 'object' ? '{' + Object.keys(v).sort().map((k) => JSON.stringify(k) + ':' + canon(v[k])).join(',') + '}' : JSON.stringify(v ?? null)
const NEED = ['evidence_id', 'text', 'content_type', 'keys']
const fold = (x) => String(x ?? '').replace(/\s+/g, ' ').trim()

export function caseSet(cases) {
  if (!Array.isArray(cases) || !cases.length) return { ok: false, reason: 'no cases' }
  const bad = cases.map((c, i) => [i, NEED.filter((k) => c?.[k] === undefined)]).filter(([, m]) => m.length)
  if (bad.length) return { ok: false, reason: 'incomplete', incomplete: bad }
  const ids = cases.map((c) => c.evidence_id)
  const dup = ids.filter((k, i) => ids.indexOf(k) !== i)
  if (dup.length) return { ok: false, reason: 'duplicated', duplicated: dup }
  return { ok: true, count: cases.length, digest: sha(canon(cases.map((c) => [c.evidence_id, sha(c.text), canon(c.keys)]).sort((a, b) => (canon(a) < canon(b) ? -1 : 1)))) }
}

/** Today's readings of the same text and keys against the operation's values: the list of differences (empty when equal). */
export function compare(T, prepared, c1Text, values, keys) {
  const diff = []
  if (c1Text !== prepared) diff.push('page text differs from text-prep-v3')
  const dur = values.filter((v) => v.type === 'duration')
  const td = (keys['all.duration_patterns'] ?? []).length ? T.durationChecks(prepared, null, { duration: { patterns: keys['all.duration_patterns'], unit_words: keys['all.duration_unit_words'] ?? [] } }) : null
  if (td && td.portable === false) diff.push('today: duration pattern not portable')
  else if (!td) { if (dur.length) diff.push('durations today does not read') }
  else {
    const pairs = new Set(dur.map((v) => JSON.stringify([v.typed.value, v.typed.unit])))
    const vals = dur.map((v) => v.typed.value).filter((x) => x !== null).map(Number), units = dur.map((v) => v.typed.unit).filter((u) => u !== null).sort()
    if (td.n !== pairs.size) diff.push(`durations: today ${td.n} distinct, C1 ${pairs.size}`)
    if ((td.value ?? null) !== (vals.length ? Math.min(...vals) : null)) diff.push('duration value')
    if ((td.unit ?? null) !== (units[0] ?? null)) diff.push('duration unit')
    if (fold(td.quote) !== fold(dur.map((v) => v.label_as_printed).sort()[0])) diff.push('duration quote')
  }
  const mode = values.filter((v) => v.type === 'mode')
  const tm = (keys['all.delivery_patterns'] ?? []).length ? T.deliveryChecks(prepared, null, { delivery: { patterns: keys['all.delivery_patterns'], mode_words: keys['all.delivery_mode_words'] ?? [], exclude: keys['all.delivery_exclude_patterns'] ?? [] } }) : null
  if (tm && tm.portable === false) diff.push('today: delivery pattern not portable')
  else if (!tm) { if (mode.length) diff.push('delivery today does not read') }
  else {
    const modes = [...new Set(mode.map((v) => v.typed.mode).filter((m) => m !== null))].sort()
    if (tm.n !== modes.length) diff.push(`delivery modes: today ${tm.n}, C1 ${modes.length}`)
    if (tm.unknown !== mode.filter((v) => v.typed.mode === null).length) diff.push('unmapped delivery words')
    if ((tm.value ?? null) !== (modes.length === 1 ? modes[0] : null)) diff.push('delivery value')
  }
  for (const v of values.filter((x) => x.type === 'amount')) if (T.feeAmount(v.value_as_printed) !== Number(v.typed.amount)) diff.push(`amount ${v.value_as_printed} read as ${v.typed.amount}`)
  return diff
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
    const rules = { field: c.field ?? 'fees', keys: c.keys }
    const a = await O.ops.runOp({ op: 'labelled_value', op_version: 1, job_id: 'pinned-comparison', item_id: c.evidence_id,
      evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: c.content_type, text: c.text }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input: {} },
      { build: 'pinned-comparison', maxBytes: 1 << 26, maxPages: 1 })
    const prepared = T.prepareText(c.text.replace(/<!--[\s\S]*?-->/g, ' '))
    let diff = [a.refusal ?? 'not dispatched'], backed = false, resliced = false
    if (a.ok === true) {
      backed = Array.isArray(a.unbacked_values) && a.unbacked_values.length === 0
      resliced = (a.spans ?? []).every((s) => fold(T.prepareText(c.text.slice(s.start, s.end))) === s.text)
      diff = compare(T, prepared, O.labelled.pageText(O.labelled.readLines(c.text)), a.result.values, c.keys)
    }
    const equal = a.ok === true && diff.length === 0
    if (!equal || !backed || !resliced) failures++
    const values = a.result?.values ?? []
    rows.push({ op: 'labelled_value', evidence_id: c.evidence_id, sha256: sha(c.text),
      baseline_reader: 'ondemand.ts prepareText and feeAmount; d74-proof.ts durationChecks and deliveryChecks',
      baseline_output_digest: sha(prepared), c1_output_digest: a.ok === true ? sha(canon(values.map((v) => [v.type, v.label_as_printed, v.value_as_printed, v.typed]))) : null,
      equal, class: null, note: diff.length ? diff.join('; ') : null, backed, resliced, case_set: set.digest,
      answer: { ok: a.ok === true, refusal: a.refusal ?? null, key: a.key ?? null, values: values.length, labels: values.filter((v) => v.type === 'amount' || v.type === 'text').length,
        unread: a.result?.unread?.length ?? null, unbacked_values: a.unbacked_values ?? null } })
  }
  return { status: failures ? 1 : 0, rows, set }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const r = await runLedger(JSON.parse(fs.readFileSync(process.argv[2], 'utf8')), { pinned: process.env.C1_LABELLED_CASESET || null })
  if (r.error) console.error(r.error + (r.set ? ' ' + JSON.stringify(r.set) : ''))
  else console.error(JSON.stringify({ case_set: r.set.digest, cases: r.set.count }))
  for (const row of r.rows) console.log(JSON.stringify(row))
  process.exit(r.status)
}
