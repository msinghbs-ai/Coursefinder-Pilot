// CF-247 s1327 (S1-Build; Platform Admin 28 Nov 2026 06:54 scoped exception): runs one registered fee schedule through the existing
// fee-schedule-etl worker (dry_run or apply) with a one-time Pilot nonce, optionally limited to course codes checked one by one; prints the
// result. The worker reads the provider's official page itself and writes only through svc_fee_schedule_apply.
// CF-247 s2335 FeeRun-StoredCopyOnly (COORD-S1 release 558 §3): a dry run or apply reads a stored copy (retained_only with its SHA-256). A stored path given
// is read as that copy; with none, the address is stored first (mode capture: own site, robots.txt, $0) and that copy is read. Only when the capture
// itself cannot read the address does the run fall back to the worker's own read of the address, which the worker refuses by name for a list switched to
// the reader container (FEE_SCHEDULE_STORED_COPY_REQUIRED).
import { need, op, read, lit, summary } from './boost-live-lib.mjs'

need()
const [schedule, mode, codesIn, storageIn] = process.argv.slice(2)
if (!/^[a-z0-9_]{3,40}$/.test(String(schedule || '')) || !['dry_run', 'apply', 'register_source'].includes(mode)) { console.error('::error::schedule and mode (dry_run, apply or register_source) are required'); process.exit(1) }
const codes = String(codesIn || '').split(/[\s,]+/).map((x) => x.trim().toUpperCase()).filter((x) => /^\d{6}[0-9A-Z]$/.test(x))
// s1608: a stored capture (evidence storage path), read by the worker only when the site refuses the direct read; a path outside evidence storage is refused
const storagePath = String(storageIn || '').trim()
if (storagePath && !/^[A-Za-z0-9][A-Za-z0-9/_.-]{8,300}$/.test(storagePath)) { console.error('::error::storage_path must be an evidence storage path'); process.exit(1) }
if (mode === 'register_source' && (!storagePath || String(codesIn || '').trim())) {
  console.error('::error::register_source requires a stored schedule and its full configured scope'); process.exit(1)
}
const post = async (body) => {
  const [{ n }] = await op(`select public.svc_pilot_issue_nonce('fee-schedule-etl') as n`)
  const r = await fetch(`https://${process.env.REF}.supabase.co/functions/v1/fee-schedule-etl`, { method: 'POST', headers: { 'content-type': 'application/json', 'x-cf-run-nonce': String(n) },
    body: JSON.stringify(body), signal: AbortSignal.timeout(140000) })  // fixed: API time-out of one schedule run
  const text = await r.text(); let res; try { res = JSON.parse(text) } catch { res = { error: text.slice(0, 400) } }
  return { r, res }
}
// s2335: the stored copy this run reads (path and SHA-256), or null when the address could not be stored and the worker's own read is the fallback
let stored = null, storedVia = null, captureRefused = null
if (mode !== 'register_source') {
  if (storagePath) {
    const rows = await read(`select distinct content_hash as h from pipeline.evidence_artifacts where storage_path = ${lit(storagePath)} and content_hash ~ '^[0-9a-f]{64}$'`)
    if (rows.length !== 1) { console.error(`::error::storage_path names ${rows.length} stored copies with a SHA-256; exactly one is read`); process.exit(1) }
    stored = { storage_path: storagePath, sha256: rows[0].h }; storedVia = 'given'
  } else {
    const cap = await post({ mode: 'capture', schedule })
    if (cap.r.ok && cap.res.ok === true && /^[a-f0-9]{64}$/.test(String(cap.res.sha256 || '')) && cap.res.storage_path) { stored = { storage_path: String(cap.res.storage_path), sha256: String(cap.res.sha256) }; storedVia = 'capture' }
    else captureRefused = String(cap.res.error || cap.res.reason || `HTTP ${cap.r.status}`).slice(0, 300)
  }
}
const callWorker = (pid) => post({ mode, schedule, ...(pid ? { provider_id: pid } : {}), ...(codes.length ? { codes } : {}),
  ...(storagePath ? { storage_path: storagePath } : {}),
  ...(stored ? { storage_path: stored.storage_path, retained_only: true, expected_sha256: stored.sha256 } : {}) })  // s2335: the stored copy, read with retained_only
let { r, res } = await callWorker(null)
// s1334 (SS-Programme-Control 28 Nov 2026 07:44 and 09:03): the site refused the direct read. The provider is taken from its registered fee schedule source,
// one on-demand window is opened for one Firecrawl read (CLAUDE.md: opened, reported, closed), and the run is made once more
let od = null, cricos = null
const fcNeed = /FIRECRAWL_NEEDS_PROVIDER ([0-9]{5}[0-9A-Z])/.exec(String(res.error || ''))
if (mode !== 'register_source' && !stored && fcNeed) {
  cricos = fcNeed[1]
  const rows = await op(`select provider_id as pid from pipeline.sources where source_type = 'provider_fee_schedule' and metadata->>'provider_cricos' = ${lit(cricos)} and provider_id is not null limit 1`)
  if (rows.length) {
    const [{ o }] = await op(`select security.on_demand_open_v1('claude_session', ${lit(`s1334 fee schedule ${schedule} (${mode}): one Firecrawl read; the site refused the direct read (SS-Programme-Control 28 Nov 2026 09:03)`)},
      array[${lit(rows[0].pid)}::uuid], jsonb_build_object('firecrawl_credits', 1, 'openrouter_usd', 0, 'detail', ${lit(`one page: ${schedule}`)}), null, array['firecrawl']) as o`)
    od = o; console.log('On-demand window: ' + JSON.stringify(od));
    ({ r, res } = await callWorker(rows[0].pid))
  }
}
const brief = { http: r.status, schedule, mode, stored_copy: stored ? { ...stored, via: storedVia } : null, capture_refused: captureRefused, reason: res.reason, provider_cricos: cricos, via: res.via, capture: res.capture, registration: res.registration, html: res.html, bytes: res.bytes, rejectedSample: res.rejectedSample, on_demand: od, codes: codes.length, sha256: res.sha256, parsedRows: res.parsedRows, rejectedRows: res.rejectedRows, parked: res.parked,
  actions: res.preview?.actions ?? res.preview, applied: res.applied ? { ...res.applied, skipped_detail: undefined } : undefined, skipped_detail: res.applied?.skipped_detail, error: res.error, worker: res.workerVersion }
if (od?.id) { try { const [{ c }] = await op(`select security.on_demand_close_v1(${lit(od.id)}::uuid) as c`); brief.on_demand_closed = c } catch (e) { brief.on_demand_closed = String(e).slice(0, 200) } }
await summary(['Fee schedule ' + mode + ': ' + schedule, '', '```json', JSON.stringify(brief, null, 2).slice(0, 8000), '```'].join('\n'))
console.log(JSON.stringify(brief, null, 2).slice(0, 8000))
if (!r.ok || res.ok !== true) process.exit(1)
