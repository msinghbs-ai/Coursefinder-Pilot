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
// text, its content type, the field, the university's keys for this operation and the signed evidence_sha256 of the stored copy. Pin the set
// (Programme Control 22 Dec 2026 10:16 and 11:16, R133): per case the signed evidence SHA-256 and the stored text's, and a digest of the content type,
// the field, the keys, the rules and input as dispatched and today's readings of the same bytes (the legacy baseline: prepared text, durations,
// delivery); globally the C1 build and the baseline readers' sources:
//   node cloudflare/reader-burst/test/c1/pinned-labelled-compare.mjs --pin cases.json > manifest.json
//   C1_LABELLED_MANIFEST=manifest.json C1_LABELLED_CASESET=<its digest> node cloudflare/reader-burst/test/c1/pinned-labelled-compare.mjs cases.json > ledger.jsonl
// The case set is checked whole first (exit 2, NOT_RUN, ok false: no manifest (a null pin), an incomplete one, a missing or blank evidence hash, an
// incomplete or duplicated set, or a fixture or baseline output that differs from the manifest in any pinned field, the fields named). A refusal, a span that does not
// re-slice (today's prepareText of the stored stretch) or a difference fails the case (exit 1). Nothing is written anywhere.
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'
import { loadOps } from './fee-compare.mjs'
import { loadToday } from './labelled-corpus.mjs'
import { sha, canon, evidenceHashProblems, fixtureDigest, caseEntry, buildManifest, opsBuild, sourcesBuild, gate, notRun, cliPin } from './pinned-manifest.mjs'

const NEED = ['evidence_id', 'evidence_sha256', 'text', 'content_type', 'keys']
const fold = (x) => String(x ?? '').replace(/\s+/g, ' ').trim()
export const BASELINE = 'ondemand.ts prepareText and feeAmount; d74-proof.ts durationChecks and deliveryChecks'
export const BASELINE_SOURCES = ['supabase/functions/coverage-sweep/ondemand.ts', 'supabase/functions/coverage-sweep/d74-proof.ts']
/** What the manifest pins for this operation (pinned-manifest.mjs checkManifest). A page-level read: the course, when the case names one, or null. */
export const SPEC = { harness: 'labelled_value', baselineSources: true, identityNullable: ['course_id'], pins: ['content_type', 'field', 'keys', 'rules', 'input', 'expected'] }
const request = (c) => ({ rules: { field: c.field ?? 'fees', keys: c.keys }, input: {} })
const prepare = (T, c) => T.prepareText(c.text.replace(/<!--[\s\S]*?-->/g, ' '))
/** Today's readings of the case's bytes under its keys, independent of the operation's answer (the pinned legacy baseline). */
function baselineOf(T, c) {
  const prepared = prepare(T, c), keys = c.keys
  return { prepared_sha256: sha(prepared),
    duration: (keys['all.duration_patterns'] ?? []).length ? T.durationChecks(prepared, null, { duration: { patterns: keys['all.duration_patterns'], unit_words: keys['all.duration_unit_words'] ?? [] } }) : null,
    delivery: (keys['all.delivery_patterns'] ?? []).length ? T.deliveryChecks(prepared, null, { delivery: { patterns: keys['all.delivery_patterns'], mode_words: keys['all.delivery_mode_words'] ?? [], exclude: keys['all.delivery_exclude_patterns'] ?? [] } }) : null }
}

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

/** The semantic manifest of a complete case set under this build and today's readers (throws on an incomplete set). */
export async function pinManifest(cases, { T, root } = {}) {
  const set = caseSet(cases)
  if (!set.ok) throw Error(`case set ${set.reason}`)
  T = T ?? await loadToday(root)
  return buildManifest(SPEC, { build: { ops: opsBuild(root) }, baseline: { reader: BASELINE, sources: sourcesBuild(BASELINE_SOURCES, root) },
    entries: cases.map((c) => { const { rules, input } = request(c)
      return caseEntry({ key: String(c.evidence_id), evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, text: c.text, identity: { course_id: c.course_id ?? null },
        pins: { content_type: c.content_type, field: rules.field, keys: c.keys, rules, input, expected: baselineOf(T, c) } }) }) })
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
    const a = await O.ops.runOp({ op: 'labelled_value', op_version: 1, job_id: 'pinned-comparison', item_id: c.evidence_id,
      evidence: { evidence_id: c.evidence_id, sha256: sha(c.text), content_type: c.content_type, text: c.text }, rules, rule_digest: sha(O.contract.canonicalJson(rules)), input },
      { build, maxBytes: 1 << 26, maxPages: 1 })
    const prepared = prepare(T, c)
    let diff = [a.refusal ?? 'not dispatched'], backed = false, resliced = false
    if (a.ok === true) {
      backed = Array.isArray(a.unbacked_values) && a.unbacked_values.length === 0
      resliced = (a.spans ?? []).every((s) => fold(T.prepareText(c.text.slice(s.start, s.end))) === s.text)
      diff = compare(T, prepared, O.labelled.pageText(O.labelled.readLines(c.text)), a.result.values, c.keys)
    }
    const equal = a.ok === true && diff.length === 0
    if (!equal || !backed || !resliced) failures++
    const values = a.result?.values ?? []
    rows.push({ op: 'labelled_value', evidence_id: c.evidence_id, evidence_sha256: c.evidence_sha256, sha256: sha(c.text), manifest: pinned.digest,
      baseline_reader: BASELINE,
      baseline_output_digest: sha(prepared), c1_output_digest: a.ok === true ? sha(canon(values.map((v) => [v.type, v.label_as_printed, v.value_as_printed, v.typed]))) : null,
      equal, class: null, note: diff.length ? diff.join('; ') : null, backed, resliced, case_set: set.digest,
      answer: { ok: a.ok === true, refusal: a.refusal ?? null, key: a.key ?? null, values: values.length, labels: values.filter((v) => v.type === 'amount' || v.type === 'text').length,
        unread: a.result?.unread?.length ?? null, unbacked_values: a.unbacked_values ?? null } })
  }
  return { ok: failures === 0, status: failures ? 1 : 0, rows, set, manifest: pinned.digest }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const pinOnly = process.argv[2] === '--pin'
  const cases = JSON.parse(fs.readFileSync(process.argv[pinOnly ? 3 : 2], 'utf8'))
  if (pinOnly) { console.log(JSON.stringify(await pinManifest(cases), null, 1)); process.exit(0) }
  const p = cliPin('LABELLED')
  const r = p.error ? { status: 2, rows: [], error: p.error } : await runLedger(cases, { pinned: p.pinned })
  if (r.error) console.error(r.error + ' ' + JSON.stringify({ set: r.set, missing: r.missing, differs: r.differs }))
  else console.error(JSON.stringify({ case_set: r.set.digest, manifest: r.manifest, cases: r.set.count }))
  for (const row of r.rows) console.log(JSON.stringify(row))
  process.exit(r.status)
}
