#!/usr/bin/env node
// CF-247 s2171 (COORD-S1 release 162 item 1, Untether-Equivalence): a phase 4 run publishes its own report, readable without the artifact host.
//   publish-run.mjs store   --run-id <id> --report <DIFFERENCE-REPORT.json> --cases <cases.jsonl>
//     stores one row per case in pipeline.untether_phase4_run_cases through public.svc_untether_phase4_cases_store_v1, in chunks (the only write a
//     phase 4 run makes: its own report rows; no catalogue, evidence or rule row). A second store of the same run adds nothing (one row per run,
//     harness and case number). COORD-S1 reads them with security.untether_phase4_run_cases_v1(run_id).
//   publish-run.mjs markdown --run-id <id> --report <DIFFERENCE-REPORT.json> --md <DIFFERENCE-REPORT.md> --out <file> [--stored <n>] [--run-url <url>]
//     writes PHASE4-RUN-<id>.md: the difference report and the fault list (no page text, value or address: the same report the artifact holds),
//     with where the case rows are. The workflow puts it in the run summary and the job log; COORD-S1 copies it to coursefinder-admin (release 186
//     item 1: no cross-repository token).
// Reads REF and SUPABASE_ACCESS_TOKEN for store. No university, address, code or value in this file.
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const CHUNK = 500  // fixed: rows per call, well inside the management API's request size and time limits

function args(argv) {
  const o = { mode: argv[0] }
  for (let i = 1; i < argv.length; i += 2) o[argv[i].replace(/^--/, '').replace(/-([a-z])/g, (_, c) => c.toUpperCase())] = argv[i + 1]
  return o
}
const RUN_ID = /^[1-9][0-9]{0,18}$/
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

/** One stored row as the store function takes it: names checked, ids kept only when they are ids. */
export function storeRow(x) {
  return { harness: String(x.harness ?? ''), case_no: Number.isInteger(x.case_no) ? x.case_no : null, field: x.field ?? null,
    provider_id: UUID.test(String(x.provider_id ?? '')) ? x.provider_id : null, evidence_id: UUID.test(String(x.evidence_id ?? '')) ? x.evidence_id : null,
    case_key: x.case_key == null ? null : String(x.case_key).slice(0, 300), old_value: x.old_value ?? null, new_value: x.new_value ?? null,
    class: x.class, proposed_class: x.proposed_class ?? null, fault_reason: x.fault_reason ?? null,
    detail: { refusal: x.refusal ?? null, harness_class: x.harness_class ?? null, equal: !!x.equal, backed: x.backed ?? null, resliced: x.resliced ?? null,
      shapes: x.shapes && typeof x.shapes === 'object' ? Object.fromEntries(Object.entries(x.shapes).filter(([k, n]) => /^[a-z_+]{1,40}$/.test(k) && Number.isInteger(n))) : null,
      rows_compared: Number.isInteger(x.rows_compared) ? x.rows_compared : null,  // release 202 §2: shape names and counts only
      proof: proofOf(x.proof) } }  // release 206 §2: the gate C proof (database only: never in the report, the summary or the run log)
}
const PROOF_TEXT = 200, PROOF_LIST = 50, PROOF_DEPTH = 4  // fixed: bounds of the stored proof (release 206 §2 quote length; a row stays small)
// fixed: release 212 §3, the fee proof lists every differing course of a schedule (S1-Acceptance counted 411 or more beyond the first 50); a bound
// above any schedule's course count so the row stays finite, never a cut of a real schedule
const PROOF_COURSES = 5000
/** The proof as stored: plain JSON only, each string at most PROOF_TEXT characters, each list at most PROOF_LIST entries (a fee proof's `courses`
 *  list at most PROOF_COURSES), PROOF_DEPTH levels deep. */
export function proofOf(v, depth = 0, key = null) {
  if (v === null || v === undefined) return null
  if (typeof v === 'string') return v.slice(0, PROOF_TEXT)
  if (typeof v === 'number') return Number.isFinite(v) ? v : null
  if (typeof v === 'boolean') return v
  if (depth >= PROOF_DEPTH) return null
  if (Array.isArray(v)) return v.slice(0, (key === 'courses' || key === 'rows') && depth === 1 ? PROOF_COURSES : PROOF_LIST).map((x) => proofOf(x, depth + 1))
  if (typeof v === 'object') return Object.fromEntries(Object.entries(v).filter(([k]) => /^[a-z_0-9]{1,40}$/.test(k)).map(([k, x]) => [k, proofOf(x, depth + 1, k)]))
  return null
}
export function chunks(rows, n = CHUNK) { const out = []; for (let i = 0; i < rows.length; i += n) out.push(rows.slice(i, i + n)); return out }
/** The store call for one chunk: the rows travel as one dollar-quoted JSON literal under a tag the JSON cannot contain. */
export function storeSql(runId, pin, setDigest, rows) {
  if (!RUN_ID.test(String(runId))) throw Error('run id')
  if (!/^[0-9a-f]{64}$/.test(String(setDigest))) throw Error('set digest')
  const json = JSON.stringify(rows)
  let tag = 'cases'; while (json.includes(`$${tag}$`)) tag += 'x'
  return `select public.svc_untether_phase4_cases_store_v1(${runId}::bigint, '${String(pin).replace(/[^0-9a-f]/g, '')}', '${setDigest}', $${tag}$${json}$${tag}$::jsonb) as r`
}

/** PHASE4-RUN-<id>.md: the run's own difference report and fault list, with where its case rows are. */
export function runMarkdown(runId, r, md, stored = null, runUrl = '') {
  const faults = (r.rows ?? []).filter((x) => x.class === 'run_fault')
  const byReason = new Map()
  for (const f of faults) { const k = `${f.harness}\u0001${f.refusal ?? ''}`; byReason.set(k, (byReason.get(k) ?? 0) + 1) }
  const L = [`# Phase 4 run ${runId} (UNTETHER-01, Untether-Equivalence; generated)`, '',
    `Run ${runUrl || runId} · pin \`${r.pin}\` · set ${r.set?.cohort} at ${r.set?.cutoff}, digest \`${r.set?.digest}\` · elapsed ${r.elapsed_s ?? '?'} s`, '',
    `Cases: ${Object.values(r.total ?? {}).reduce((s, n) => s + n, 0)} · match ${r.total?.match ?? 0} · config gap ${r.total?.config_gap ?? 0} · review ${r.total?.review ?? 0} · run faults ${r.total?.run_fault ?? 0}`, '',
    `Case rows (one per case, old and new values, class proposed, fault reason): \`select * from security.untether_phase4_run_cases_v1(${runId})\`` +
      (stored == null ? '.' : ` (${stored} rows stored by this run).`), '',
    md.trim(), '', '## Run faults by harness and reason', '', '| Harness | Reason | Rows |', '|---|---|---:|']
  for (const [k, n] of [...byReason.entries()].sort((a, b) => b[1] - a[1])) { const [h, why] = k.split('\u0001'); L.push(`| ${h} | ${why || '(none)'} | ${n} |`) }
  if (!faults.length) L.push('| (none) | | 0 |')
  return L.join('\n') + '\n'
}

async function exec(sql, env = process.env) {
  const res = await fetch(`https://api.supabase.com/v1/projects/${env.REF}/database/query`, { method: 'POST',
    headers: { authorization: `Bearer ${env.SUPABASE_ACCESS_TOKEN}`, 'content-type': 'application/json' }, body: JSON.stringify({ query: sql }) })
  const text = await res.text()
  if (!res.ok) throw Error(`store failed (HTTP ${res.status}): ${text.slice(0, 300)}`)
  return JSON.parse(text)
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const a = args(process.argv.slice(2))
  if (!RUN_ID.test(String(a.runId ?? ''))) { console.error('run id missing or invalid'); process.exit(2) }
  const r = JSON.parse(fs.readFileSync(a.report, 'utf8'))
  if (a.mode === 'store') {
    if (!process.env.REF || !process.env.SUPABASE_ACCESS_TOKEN) { console.error('REF and SUPABASE_ACCESS_TOKEN are required'); process.exit(2) }
    const rows = fs.readFileSync(a.cases, 'utf8').split('\n').filter(Boolean).map((l) => storeRow(JSON.parse(l)))
    let added = 0
    for (const c of chunks(rows)) added += Number((await exec(storeSql(a.runId, r.pin, r.set?.digest, c)))?.[0]?.r?.added ?? 0)
    console.log(`stored ${added} of ${rows.length} case rows for run ${a.runId}`)
    if (a.storedOut) fs.writeFileSync(a.storedOut, String(rows.length))
  } else if (a.mode === 'markdown') {
    fs.writeFileSync(a.out, runMarkdown(a.runId, r, fs.readFileSync(a.md, 'utf8'), a.stored == null ? null : Number(a.stored), a.runUrl ?? ''))
  } else { console.error('mode must be store or markdown'); process.exit(2) }
}
