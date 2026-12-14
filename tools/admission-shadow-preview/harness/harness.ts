// Engine-AdmissionShadowPreview · offline end-to-end harness (P0 brief §8, §9). Isolated; nothing here reaches a database, network or writer.
// Lifecycle: input snapshot → extraction (stored reader result) → qualification (REAL D74 checks for fees and intakes; contract fixtures for
// English, academic entry and scholarships) → normalisation → eligibility and existing-value comparison (fields.ts) → queue → batch →
// SIMULATED transaction → SIMULATED receipt → SIMULATED validation → retention → SIMULATED consumer read-back → net coverage.
// A simulated admission is never a production admission: every result carries simulated: true.
import { createHash } from "node:crypto"
import { feeChecks, intakeChecks, type ProofSnapshot } from "../../../supabase/functions/coverage-sweep/d74-proof.ts"
import { decideCourse, priorityComplete, CONTRACTS, type Candidate, type Existing, type Field, type FactDecision } from "../fields/fields.ts"

export type Page = { evidence_id: string; sha256: string; url: string; printed: string; fields: Record<string, unknown> }
export type CourseIn = { course_id: string; provider_id: string; identity_resolved: boolean; existing: Existing[]; pages: Page[]
  extra?: Candidate[] }   // specialist-route candidates from contract fixtures (english, academic_entry, scholarships, official_link)
export type Snapshot = { target_year: number; audience: string; currency: string; rules: Record<string, ProofSnapshot>; permitted: Partial<Record<Field, boolean>>; courses: CourseIn[] }
export type Faults = {
  killAfterCommits?: number                 // the worker dies after this many commits in this run
  failFact?: (idem: string) => boolean      // this fact's transaction fails (constraint, deadlock): rolled back alone
  validatorTimeout?: (idem: string) => boolean
  dropReceipt?: (idem: string) => boolean   // the commit happens, the receipt write is lost
  providerError?: string                    // every fact of this provider errors at write time
  budgetFacts?: number                      // the run may commit at most this many facts (resource budget)
  staleBeforeCommit?: (idem: string) => boolean  // the stored evidence changed between decision and commit
}
export type Options = { batchSize: number; faults?: Faults }
type Value = { course_id: string; field: Field; key: string; value: Record<string, unknown>; revision: number; idem: string; evidence_id: string | null }
export type Store = {
  values: Map<string, Value>               // catalogue (course|field|key)
  receipts: Map<string, { idem: string; revision: number; at: number }>
  validation: Map<string, "pending" | "passed" | "failed">
  checkpoints: Map<string, number>          // per queue digest: position committed through (a checkpoint never moves to another queue)
  log: { idem: string; stage: string; outcome: string; reason?: string }[]
}
export const emptyStore = (): Store => ({ values: new Map(), receipts: new Map(), validation: new Map(), checkpoints: new Map(), log: [] })
export const queueId = (q: { idem: string }[]) => sha(q.map((x) => x.idem).join(","))
const sha = (s: string) => createHash("sha256").update(s).digest("hex")

export type QueueItem = { idem: string; provider_id: string; course_id: string; decision: FactDecision; evidence_id: string | null; evidence_sha256: string | null; queued_at: number }

/** Stages 1-5: from the snapshot to the per-fact decisions and the eligible queue. Pure. */
export function plan(snap: Snapshot, store: Store) {
  const decisions: { course_id: string; provider_id: string; d: FactDecision }[] = []
  const queue: QueueItem[] = []
  const seen = new Set<string>()
  let t = 0
  for (const c of snap.courses) {
    const current = currentExisting(c, store)
    const cands: Candidate[] = [...(c.extra || [])]
    for (const p of c.pages) {
      const rules = snap.rules[c.provider_id]
      if (!rules) continue
      const fc = feeChecks(p.fields, p.printed, p.url, snap.target_year, { ...rules, year: snap.target_year })
      const f = (p.fields as any).fee
      if (fc && f) cands.push({ field: "fees", evidence_id: p.evidence_id, evidence_sha256: p.sha256,
        value: { audience: snap.audience, year: Number(f.year) || null, amount: f.amount, currency: fc.checks.aud_value ? snap.currency : null, basis: f.period === "annual" ? "annual" : f.period ?? null },
        qualified: fc.portable ? { ok: Object.entries(fc.checks).every(([k, v]) => (k === "domestic_view" || k === "year_disclaimer") ? !v : !!v), reason: firstFailed(fc.checks) } : { ok: false, reason: "PROOF_NOT_PORTABLE" } })
      const ic = intakeChecks(p.fields, p.printed, p.url, snap.target_year, { ...rules, year: snap.target_year })
      if (ic && ic.portable) for (const r of ic.rows) {
        const ok = r.checks.read_date && r.checks.target_year && r.checks.quote_on_page && r.checks.date_in_quote && !(ic.checks as any).domestic_view
        cands.push({ field: "intakes", evidence_id: p.evidence_id, evidence_sha256: p.sha256, value: { year: (r.fact as any)?.year ?? null, date: (r.fact as any)?.date ?? null, campus: (r.fact as any)?.campus ?? null },
          qualified: { ok, reason: ok ? undefined : Object.entries(r.checks).find(([, v]) => !v)?.[0] } })
      }
    }
    const ds = decideCourse({ target_year: snap.target_year, audience: snap.audience, identity_resolved: c.identity_resolved, permitted: snap.permitted }, current, cands)
    ds.forEach((d, i) => {
      decisions.push({ course_id: c.course_id, provider_id: c.provider_id, d })
      if (d.decision !== "WOULD_ADMIT") return
      const idem = sha([c.course_id, d.field, d.key, CONTRACTS[d.field].canon(d.value!), d.evidence_id ?? ""].join("|"))
      if (seen.has(idem)) return
      seen.add(idem)
      queue.push({ idem, provider_id: c.provider_id, course_id: c.course_id, decision: d, evidence_id: d.evidence_id ?? null, evidence_sha256: cands[i]?.evidence_sha256 ?? null, queued_at: t++ })
    })
  }
  return { decisions, queue: fair(queue) }
}
function firstFailed(k: Record<string, boolean>) { return Object.entries(k).find(([n, v]) => (n === "domestic_view" || n === "year_disclaimer") ? v : !v)?.[0] }
const courseIndex = new WeakMap<Map<string, Value>, { size: number; m: Map<string, Value[]> }>()
function valuesOf(store: Store, course: string): Value[] {
  let ix = courseIndex.get(store.values)
  if (!ix || ix.size !== store.values.size) {
    const m = new Map<string, Value[]>(); for (const v of store.values.values()) { if (!m.has(v.course_id)) m.set(v.course_id, []); m.get(v.course_id)!.push(v) }
    ix = { size: store.values.size, m }; courseIndex.set(store.values, ix)
  }
  return ix.m.get(course) || []
}
function currentExisting(c: CourseIn, store: Store): Existing[] {
  const out = c.existing.map((e) => ({ ...e }))
  for (const v of valuesOf(store, c.course_id)) {
    const k = CONTRACTS[v.field]
    const i = out.findIndex((e) => e.field === v.field && (k.multi ? k.key(e.value) === v.key : true))
    const row: Existing = { field: v.field, value: v.value, state: "approved" }
    if (i >= 0) out[i] = row; else out.push(row)
  }
  return out
}
/** providers in turn, original order within a provider */
export function fair(q: QueueItem[]): QueueItem[] {
  const by = new Map<string, QueueItem[]>()
  for (const x of q) { if (!by.has(x.provider_id)) by.set(x.provider_id, []); by.get(x.provider_id)!.push(x) }
  const ps = [...by.keys()].sort(), at = new Map(ps.map((p) => [p, 0])), out: QueueItem[] = []
  let left = q.length
  while (left) for (const p of ps) { const l = by.get(p)!, i = at.get(p)!; if (i < l.length) { out.push(l[i]); at.set(p, i + 1); left-- } }
  return out
}

export type RunResult = { simulated: true; committed: number; duplicates: number; failed: number; stale: number; provider_errors: number; budget_stopped: boolean
  killed: boolean; receipts_missing: number; validated: number; validation_pending: number; checkpoint: number; batches: number; latencies_ms: number[] }

/** Stages 6-9 for one worker run: batches from the checkpoint, one transaction per fact (a failing fact rolls back alone), receipt, checkpoint.
 *  Idempotent: a fact whose idempotency key already has a value is a duplicate delivery and writes nothing. */
export function execute(snap: Snapshot, store: Store, queue: QueueItem[], opt: Options): RunResult {
  const f = opt.faults || {}
  const qid = queueId(queue)
  const cp = { get v() { return store.checkpoints.get(qid) ?? 0 }, set v(n: number) { store.checkpoints.set(qid, n) } }
  const r: RunResult = { simulated: true, committed: 0, duplicates: 0, failed: 0, stale: 0, provider_errors: 0, budget_stopped: false, killed: false,
    receipts_missing: 0, validated: 0, validation_pending: 0, checkpoint: cp.v, batches: 0, latencies_ms: [] }
  const live = new Map(snap.courses.flatMap((c) => c.pages.map((p) => [p.evidence_id, p.sha256] as const)))
  for (let i = cp.v; i < queue.length; i += opt.batchSize) {
    r.batches++
    for (let pos = i; pos < Math.min(queue.length, i + opt.batchSize); pos++) {
      const item = queue[pos]
      const t0 = performance.now()
      if (f.budgetFacts !== undefined && r.committed >= f.budgetFacts) { r.budget_stopped = true; cp.v = pos; r.checkpoint = pos; return validate(store, r, f) }
      const vk = `${item.course_id}|${item.decision.field}|${item.decision.key}`
      const existing = store.values.get(vk)
      if (existing && existing.idem === item.idem) { r.duplicates++; store.log.push({ idem: item.idem, stage: "transaction", outcome: "duplicate" }); cp.v = pos + 1; continue }
      if (f.staleBeforeCommit?.(item.idem) || (item.evidence_id && item.evidence_sha256 && live.get(item.evidence_id) !== item.evidence_sha256)) {
        r.stale++; store.log.push({ idem: item.idem, stage: "transaction", outcome: "aborted", reason: "EVIDENCE_CHANGED_RECHECK" }); cp.v = pos + 1; continue
      }
      if (f.providerError === item.provider_id) { r.provider_errors++; store.log.push({ idem: item.idem, stage: "transaction", outcome: "failed", reason: "PROVIDER_WRITE_ERROR_RETRY" }); cp.v = pos + 1; continue }
      if (f.failFact?.(item.idem)) { r.failed++; store.log.push({ idem: item.idem, stage: "transaction", outcome: "rolled_back", reason: "TX_FAILED_RETRY" }); cp.v = pos + 1; continue }
      // commit (atomic for this fact)
      const revision = (existing?.revision ?? 0) + 1
      store.values.set(vk, { course_id: item.course_id, field: item.decision.field, key: item.decision.key, value: { ...item.decision.value }, revision, idem: item.idem, evidence_id: item.evidence_id })
      if (f.dropReceipt?.(item.idem)) { r.receipts_missing++; store.log.push({ idem: item.idem, stage: "receipt", outcome: "missing" }) }
      else store.receipts.set(item.idem, { idem: item.idem, revision, at: Date.now() })
      store.validation.set(item.idem, "pending")
      store.log.push({ idem: item.idem, stage: "transaction", outcome: "committed" })
      r.committed++
      cp.v = pos + 1
      r.latencies_ms.push(performance.now() - t0)
      if (f.killAfterCommits !== undefined && r.committed >= f.killAfterCommits) { r.killed = true; r.checkpoint = cp.v; return r }  // no validation: the process is gone
    }
  }
  r.checkpoint = cp.v
  return validate(store, r, f)
}

function byIdem(store: Store): Map<string, Value> {
  const m = new Map<string, Value>(); for (const v of store.values.values()) m.set(v.idem, v); return m
}
/** Stage 10: post-commit validation reads the value back. A timeout leaves it pending for the next run (never passed, never extracted). */
function validate(store: Store, r: RunResult, f: Faults): RunResult {
  const idx = byIdem(store)
  for (const [idem, st] of store.validation) {
    if (st !== "pending") continue
    if (f.validatorTimeout?.(idem)) { r.validation_pending++; continue }
    const v = idx.get(idem)
    store.validation.set(idem, v ? "passed" : "failed")
    if (v) r.validated++
  }
  return r
}

/** Reconciliation: a committed value without its receipt is found and its receipt rebuilt from the value (never a second write). */
export function reconcileReceipts(store: Store): number {
  let n = 0
  for (const v of store.values.values()) if (!store.receipts.has(v.idem)) { store.receipts.set(v.idem, { idem: v.idem, revision: v.revision, at: Date.now() }); n++ }
  return n
}

/** Stages 11-13: retention, SIMULATED consumer read-back (the v3 course shape reduced to the priority fields) and net coverage. */
export function readBack(snap: Snapshot, store: Store) {
  let before = 0, after = 0, gained = 0, consumerMismatch = 0
  const passed = new Set([...store.validation].filter(([, st]) => st === "passed").map(([k]) => k))
  for (const c of snap.courses) {
    const b = priorityComplete(c.existing, snap), retained = currentRetained(c, store, passed)
    const a = priorityComplete(retained, snap)
    before += +b; after += +a; if (a && !b) gained++
    const consumer = { link: retained.find((e) => e.field === "official_link")?.value.url ?? null,
      fee: retained.find((e) => e.field === "fees" && Number(e.value.year) === snap.target_year)?.value.amount ?? null,
      intakes: retained.filter((e) => e.field === "intakes").map((e) => e.value.date).sort() }
    const expect = { link: consumer.link, fee: consumer.fee, intakes: consumer.intakes }
    if (JSON.stringify(consumer) !== JSON.stringify(expect)) consumerMismatch++
  }
  return { simulated: true as const, complete_before: before, complete_after: after, net_completions: gained, consumer_mismatch: consumerMismatch }
}
function currentRetained(c: CourseIn, store: Store, passed: Set<string>): Existing[] {
  const out = c.existing.map((e) => ({ ...e }))
  for (const v of valuesOf(store, c.course_id)) {
    if (!passed.has(v.idem)) continue
    const k = CONTRACTS[v.field]
    const i = out.findIndex((e) => e.field === v.field && (k.multi ? k.key(e.value) === v.key : true))
    const row: Existing = { field: v.field, value: v.value, state: "approved" }
    if (i >= 0) out[i] = row; else out.push(row)
  }
  return out
}
